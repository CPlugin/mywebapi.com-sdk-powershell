# Real-time resilience: reconnect, replay of subscriptions, stream continuation, status items,
# dropped-item accounting and the MT5 event wiring. The sink runs against a scripted fake hub
# link; the product C# source is compiled a second time under another namespace together with
# that fake, so the tests exercise the shipped code without a SignalR server.
BeforeAll {
    Import-Module "$PSScriptRoot/../src/MyWebApi/MyWebApi.psd1" -Force
    $libDir = "$PSScriptRoot/../src/MyWebApi/lib"
    $refs = @(Get-ChildItem $libDir -Filter '*.dll' | ForEach-Object FullName)
    $framework = @('System.Collections', 'System.Collections.Concurrent', 'System.Linq', 'System.Text.Json', 'System.Threading',
        'System.Threading.Tasks', 'System.Threading.Channels', 'System.Runtime', 'System.Runtime.InteropServices', 'System.Memory',
        'System.ComponentModel', 'System.Private.CoreLib', 'netstandard', ([psobject].Assembly.Location))
    $product = (Get-Content -Raw "$PSScriptRoot/../src/MyWebApi/Classes/RealtimeSink.cs") -replace 'namespace MyWebApi\b', 'namespace MyWebApiUnderTest'
    $fake = @'

namespace MyWebApiUnderTest
{
    public sealed class FakeLink : IHubLink
    {
        public string Token;
        public volatile bool Connected;
        public readonly System.Collections.Concurrent.ConcurrentQueue<string> Invocations = new System.Collections.Concurrent.ConcurrentQueue<string>();
        public readonly System.Collections.Generic.HashSet<string> RefuseMethods = new System.Collections.Generic.HashSet<string>();
        private readonly System.Collections.Concurrent.ConcurrentDictionary<string, Action<string>> _handlers = new System.Collections.Concurrent.ConcurrentDictionary<string, Action<string>>();
        private readonly System.Collections.Concurrent.ConcurrentDictionary<string, System.Threading.Channels.Channel<string>> _streams = new System.Collections.Concurrent.ConcurrentDictionary<string, System.Threading.Channels.Channel<string>>();
        public bool IsConnected => Connected;
        public event Func<Exception, Task> Closed;
        public string[] HandlerNames => System.Linq.Enumerable.ToArray(_handlers.Keys);
        public void On(string method, Action<string> handler) { _handlers[method] = handler; }
        public Task StartAsync(System.Threading.CancellationToken ct) { Connected = true; return Task.CompletedTask; }
        public Task StopAsync(System.Threading.CancellationToken ct) { Connected = false; return Task.CompletedTask; }
        public Task InvokeAsync(string method, object[] args, System.Threading.CancellationToken ct)
        {
            if (RefuseMethods.Contains(method)) throw new Microsoft.AspNetCore.SignalR.HubException("refused " + method);
            Invocations.Enqueue(method + "(" + string.Join(",", args ?? new object[0]) + ")");
            return Task.CompletedTask;
        }
        public async System.Collections.Generic.IAsyncEnumerable<string> StreamAsync(string method, object[] args, [System.Runtime.CompilerServices.EnumeratorCancellation] System.Threading.CancellationToken ct)
        {
            // Like HubConnection: a stream cannot start on a connection that is gone (a drop can win the race
            // with a stream the sink opens in the background).
            if (!Connected) throw new InvalidOperationException("The connection is not active.");
            Invocations.Enqueue("stream:" + method + "(" + string.Join(",", System.Linq.Enumerable.Select(args ?? new object[0], a => a == null ? "null" : a.ToString())) + ")");
            var channel = _streams.GetOrAdd(method, _ => System.Threading.Channels.Channel.CreateUnbounded<string>());
            // A drop between the check above and this registration did not see the channel: end it here.
            if (!Connected) channel.Writer.TryComplete(new InvalidOperationException("connection lost"));
            await foreach (var item in channel.Reader.ReadAllAsync(ct)) yield return item;
        }
        public void Push(string method, string json) { _handlers[method](json); }
        public void PushStream(string method, string json) { _streams[method].Writer.TryWrite(json); }
        public bool HasStream(string method) => _streams.ContainsKey(method);
        // The connection is lost: its streams fail first, then Closed is raised.
        public void Drop(Exception error)
        {
            Connected = false;
            foreach (var s in _streams.Values) s.Writer.TryComplete(error ?? new InvalidOperationException("connection lost"));
            Closed?.Invoke(error);
        }
        public ValueTask DisposeAsync() { Connected = false; return default; }
    }

    public sealed class FakeServer
    {
        public readonly System.Collections.Generic.List<FakeLink> Links = new System.Collections.Generic.List<FakeLink>();
        public int FailStarts;
        // Methods every link after the first refuses (a subscription the server no longer accepts).
        public readonly System.Collections.Generic.HashSet<string> RefuseOnReplay = new System.Collections.Generic.HashSet<string>();
        public int TokenCalls;
        public Func<string, IHubLink> Factory => token =>
        {
            var link = new FakeLink { Token = token };
            lock (Links) { if (Links.Count > 0) foreach (var m in RefuseOnReplay) link.RefuseMethods.Add(m); Links.Add(link); }
            return link;
        };
        public Func<System.Threading.CancellationToken, Task<string>> Tokens => ct =>
        {
            var n = System.Threading.Interlocked.Increment(ref TokenCalls);
            if (FailStarts > 0) { FailStarts--; throw new InvalidOperationException("token endpoint down"); }
            return Task.FromResult("token-" + (n + 1));
        };
        public FakeLink Link(int index) { lock (Links) return Links[index]; }
        public int LinkCount { get { lock (Links) return Links.Count; } }
    }
}
'@
    if (-not ('MyWebApiUnderTest.RealtimeSink' -as [type])) {
        Add-Type -CompilerOptions '-nowarn:1701,1702' -ReferencedAssemblies ($framework + $refs) -TypeDefinition ($product + $fake)
    }

    function New-TestSink {
        param([switch] $NoReconnect, [string[]] $Handlers = @('OnTick', 'OnTicksBatch', 'OnUser'), [int] $Capacity = 1024, [int] $EnqueueWaitMs = 100)
        $server = [MyWebApiUnderTest.FakeServer]::new()
        $options = [MyWebApiUnderTest.RealtimeOptions]::new()
        $options.Reconnect = -not $NoReconnect
        $options.Backoff = [TimeSpan[]]@([TimeSpan]::Zero, [TimeSpan]::FromMilliseconds(5), [TimeSpan]::FromMilliseconds(10))
        $options.Handlers = [string[]]$Handlers
        $options.QueueCapacity = $Capacity
        $options.EnqueueWaitMs = $EnqueueWaitMs
        $tokens = if ($NoReconnect) { $null } else { $server.Tokens }
        $sink = [MyWebApiUnderTest.RealtimeSink]::new($server.Factory, $tokens, $options)
        $sink.StartAsync('token-1').GetAwaiter().GetResult()
        [pscustomobject]@{ Sink = $sink; Server = $server }
    }

    function Read-Item {
        param($Sink, [int] $TimeoutMs = 5000)
        $item = $null
        if (-not $Sink.TryTake([ref]$item, $TimeoutMs)) { return $null }
        $item
    }

    # Reads items until one with the wanted method arrives; returns every item read, in order.
    function Read-Until {
        param($Sink, [string] $Method, [int] $TimeoutMs = 5000)
        $seen = [System.Collections.Generic.List[object]]::new()
        $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
        while ([DateTime]::UtcNow -lt $deadline) {
            $item = Read-Item -Sink $Sink -TimeoutMs 200
            if ($null -eq $item) { continue }
            $seen.Add($item)
            if ($item.Method -eq $Method) { return , $seen.ToArray() }
        }
        throw "No '$Method' item within $TimeoutMs ms; saw: $(($seen | ForEach-Object Method) -join ', ')"
    }
}

Describe 'Realtime sink reconnect' {
    It 'reconnects with a fresh token and replays subscriptions before Reconnected' {
        $t = New-TestSink
        $t.Sink.SubscribeAsync('SubscribeToTicks|EURUSD', 'SubscribeToTicks', [object[]]@('EURUSD')).GetAwaiter().GetResult()
        $t.Sink.SubscribeAsync('SubscribeToUsers|', 'SubscribeToUsers', [object[]]@()).GetAwaiter().GetResult()
        $t.Server.Link(0).Token | Should -Be 'token-1'
        $t.Server.Link(0).Drop([System.IO.IOException]::new('network down'))

        $items = Read-Until -Sink $t.Sink -Method 'Reconnected'
        ($items | ForEach-Object Method) | Should -Contain 'Reconnecting'
        $t.Server.LinkCount | Should -Be 2
        $t.Server.Link(1).Token | Should -Be 'token-2'
        # The replay had finished when Reconnected was raised.
        @($t.Server.Link(1).Invocations) | Should -Be @('SubscribeToTicks(EURUSD)', 'SubscribeToUsers()')
        $t.Sink.Generation | Should -Be 2
        $t.Sink.IsConnected | Should -BeTrue

        # Handlers are attached to the new connection and feed the same queue.
        $t.Server.Link(1).Push('OnTick', '{"symbol":"EURUSD","bid":1.1}')
        $tick = Read-Item -Sink $t.Sink
        $tick.Method | Should -Be 'OnTick'
        ($tick.Json | ConvertFrom-Json).bid | Should -Be 1.1
        $t.Sink.Dispose()
    }

    It 'reconnects when the server closes the connection without an error' {
        $t = New-TestSink
        $t.Server.Link(0).Drop($null)
        Read-Until -Sink $t.Sink -Method 'Reconnected' | Out-Null
        $t.Server.LinkCount | Should -Be 2
        $t.Sink.Dispose()
    }

    It 'keeps retrying with growing attempt numbers until the token and connection work again' {
        $t = New-TestSink
        $t.Server.FailStarts = 2
        $t.Server.Link(0).Drop([System.IO.IOException]::new('network down'))
        $items = Read-Until -Sink $t.Sink -Method 'Reconnected'
        $attempts = @($items | Where-Object Method -eq 'Reconnecting' | ForEach-Object { ($_.Json | ConvertFrom-Json).attempt })
        $attempts | Should -Be @(1, 2, 3)
        $reconnecting = $items | Where-Object Method -eq 'Reconnecting' | Select-Object -Skip 1 -First 1
        ($reconnecting.Json | ConvertFrom-Json).error | Should -Match 'token endpoint down'
        $t.Sink.Dispose()
    }

    It 'survives a second drop after a reconnect' {
        $t = New-TestSink
        $t.Server.Link(0).Drop($null)
        Read-Until -Sink $t.Sink -Method 'Reconnected' | Out-Null
        $t.Server.Link(1).Drop($null)
        Read-Until -Sink $t.Sink -Method 'Reconnected' | Out-Null
        $t.Server.LinkCount | Should -Be 3
        $t.Sink.Generation | Should -Be 3
        $t.Sink.Dispose()
    }

    It 'reports a subscription the server refuses on replay and still reconnects' {
        $t = New-TestSink
        $t.Sink.SubscribeAsync('SubscribeToTicks|GONE', 'SubscribeToTicks', [object[]]@('GONE')).GetAwaiter().GetResult()
        $t.Sink.SubscribeAsync('SubscribeToUsers|', 'SubscribeToUsers', [object[]]@()).GetAwaiter().GetResult()
        $t.Server.RefuseOnReplay.Add('SubscribeToTicks') | Out-Null
        $t.Server.Link(0).Drop($null)
        $items = Read-Until -Sink $t.Sink -Method 'Reconnected'
        $failed = $items | Where-Object Method -eq 'ResubscribeFailed'
        $failed | Should -HaveCount 1
        ($failed.Json | ConvertFrom-Json).method | Should -Be 'SubscribeToTicks'
        @($t.Server.Link(1).Invocations) | Should -Be @('SubscribeToUsers()')
        $t.Sink.Dispose()
    }

    It 'does not reconnect after the sink is stopped' {
        $t = New-TestSink
        $t.Sink.StopAsync(5000).GetAwaiter().GetResult()
        $t.Server.LinkCount | Should -Be 1
        $item = Read-Item -Sink $t.Sink -TimeoutMs 500
        $item | Should -BeNullOrEmpty
        $t.Sink.IsConnected | Should -BeFalse
        $t.Sink.Dispose()
    }
}

Describe 'Realtime sink subscriptions' {
    It 'forgets an unsubscribed subscription: it is not replayed' {
        $t = New-TestSink
        $t.Sink.SubscribeAsync('SubscribeToTicks|EURUSD', 'SubscribeToTicks', [object[]]@('EURUSD')).GetAwaiter().GetResult()
        $t.Sink.SubscribeAsync('SubscribeToTicks|GBPUSD', 'SubscribeToTicks', [object[]]@('GBPUSD')).GetAwaiter().GetResult()
        $t.Sink.UnsubscribeAsync('SubscribeToTicks|EURUSD', 'UnsubscribeFromTicks', [object[]]@('EURUSD')).GetAwaiter().GetResult()
        @($t.Sink.SubscriptionKeys) | Should -Be @('SubscribeToTicks|GBPUSD')
        $t.Server.Link(0).Drop($null)
        Read-Until -Sink $t.Sink -Method 'Reconnected' | Out-Null
        @($t.Server.Link(1).Invocations) | Should -Be @('SubscribeToTicks(GBPUSD)')
        $t.Sink.Dispose()
    }

    It 'does not remember a subscription the hub rejected' {
        $t = New-TestSink
        $t.Server.Link(0).RefuseMethods.Add('SubscribeToTicks') | Out-Null
        { $t.Sink.SubscribeAsync('SubscribeToTicks|X', 'SubscribeToTicks', [object[]]@('X')).GetAwaiter().GetResult() } | Should -Throw
        @($t.Sink.SubscriptionKeys) | Should -HaveCount 0
        $t.Sink.Dispose()
    }

    It 'replaces a repeated subscription instead of replaying it twice' {
        $t = New-TestSink
        1..2 | ForEach-Object { $t.Sink.SubscribeAsync('SubscribeToTicksBatch|EURUSD', 'SubscribeToTicksBatch', [object[]]@('EURUSD', 200, 200)).GetAwaiter().GetResult() }
        @($t.Sink.SubscriptionKeys) | Should -HaveCount 1
        $t.Sink.Dispose()
    }
}

Describe 'Realtime sink streams' {
    It 'keeps feeding the same queue after a reconnect' {
        $t = New-TestSink
        $t.Sink.StartStream('StreamTrades', [object[]]@())
        $t.Sink.StartStream('StreamTrades', [object[]]@())   # same stream twice is one pump
        $deadline = [DateTime]::UtcNow.AddSeconds(5)
        while (-not $t.Server.Link(0).HasStream('StreamTrades') -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 5 }
        $t.Server.Link(0).PushStream('StreamTrades', '{"ticket":1}')
        (Read-Item -Sink $t.Sink).Method | Should -Be 'StreamTrades'

        $t.Server.Link(0).Drop([System.IO.IOException]::new('network down'))
        Read-Until -Sink $t.Sink -Method 'Reconnected' | Out-Null
        $deadline = [DateTime]::UtcNow.AddSeconds(5)
        while (-not $t.Server.Link(1).HasStream('StreamTrades') -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 5 }
        $t.Server.Link(1).HasStream('StreamTrades') | Should -BeTrue
        @($t.Server.Link(1).Invocations | Where-Object { $_ -eq 'stream:StreamTrades()' }) | Should -HaveCount 1

        $t.Server.Link(1).PushStream('StreamTrades', '{"ticket":2}')
        $item = Read-Item -Sink $t.Sink
        $item.Method | Should -Be 'StreamTrades'
        ($item.Json | ConvertFrom-Json).ticket | Should -Be 2
        $t.Sink.HasFault | Should -BeFalse
        $t.Sink.Dispose()
    }
}

Describe 'Realtime sink without reconnect' {
    It 'records a fault when the connection fails' {
        $t = New-TestSink -NoReconnect
        $t.Server.Link(0).Drop([System.IO.IOException]::new('network down'))
        $t.Sink.HasFault | Should -BeTrue
        $t.Sink.Fault.Message | Should -Match 'network down'
        $t.Server.LinkCount | Should -Be 1
        $t.Sink.Dispose()
    }

    It 'emits Closed and ends when the server closes the connection cleanly' {
        $t = New-TestSink -NoReconnect
        $t.Server.Link(0).Drop($null)
        (Read-Item -Sink $t.Sink).Method | Should -Be 'Closed'
        Read-Item -Sink $t.Sink -TimeoutMs 500 | Should -BeNullOrEmpty
        $t.Sink.Dispose()
    }
}

Describe 'Realtime sink dropped items' {
    It 'counts dropped items and queues one warning item' {
        $t = New-TestSink -Capacity 2 -EnqueueWaitMs 1
        1..5 | ForEach-Object { $t.Server.Link(0).Push('OnTick', "{`"n`":$_}") }
        $t.Sink.DroppedCount | Should -Be 3
        $first = Read-Item -Sink $t.Sink
        $second = Read-Item -Sink $t.Sink
        $notice = Read-Item -Sink $t.Sink
        ($first.Json | ConvertFrom-Json).n | Should -Be 1
        ($second.Json | ConvertFrom-Json).n | Should -Be 2
        $notice.Method | Should -Be 'ItemsDropped'
        $body = $notice.Json | ConvertFrom-Json
        $body.dropped | Should -Be 3
        $body.totalDropped | Should -Be 3
        Read-Item -Sink $t.Sink -TimeoutMs 200 | Should -BeNullOrEmpty
        # Later drops raise a new notice.
        1..4 | ForEach-Object { $t.Server.Link(0).Push('OnTick', '{}') }
        $more = 1..3 | ForEach-Object { Read-Item -Sink $t.Sink }
        ($more | ForEach-Object Method) | Should -Be @('OnTick', 'OnTick', 'ItemsDropped')
        $t.Sink.DroppedCount | Should -Be 5
        $t.Sink.Dispose()
    }

    It 'warns from Receive-MT5Realtime' {
        $t = New-TestSink -Capacity 1 -EnqueueWaitMs 1
        1..3 | ForEach-Object { $t.Server.Link(0).Push('OnTick', '{"symbol":"EURUSD"}') }
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        $out = Receive-MT5Realtime -Connection $rt -TimeoutSeconds 1 -WarningVariable warn -WarningAction SilentlyContinue
        ($out | ForEach-Object Method) | Should -Be @('OnTick', 'ItemsDropped')
        "$warn" | Should -Match '2 real-time item'
        $t.Sink.Dispose()
    }
}

Describe 'Runspace token provider' {
    It 'runs the token request in its own runspace and returns the token' {
        $provider = [MyWebApiUnderTest.RunspaceTokenProvider]::new('module-path', @{ a = 1 })
        try {
            $token = $provider.RunAsync('param($m, $c) "tok-$m-$($c.a)"', [System.Threading.CancellationToken]::None).GetAwaiter().GetResult()
            $token | Should -Be 'tok-module-path-1'
        } finally { $provider.Dispose() }
    }

    It 'fails when the script fails' {
        $provider = [MyWebApiUnderTest.RunspaceTokenProvider]::new('m', $null)
        try {
            { $provider.RunAsync('throw "no secret"', [System.Threading.CancellationToken]::None).GetAwaiter().GetResult() } | Should -Throw '*no secret*'
        } finally { $provider.Dispose() }
    }

    It 'gets the session token through the module in the worker runspace' {
        $session = @{ BaseUrl = 'https://example.invalid'; AccessToken = 'cached-token'; ExpiresAt = [DateTimeOffset]::UtcNow.AddHours(1) }
        $manifest = Resolve-Path "$PSScriptRoot/../src/MyWebApi/MyWebApi.psd1"
        $provider = [MyWebApi.RunspaceTokenProvider]::new([string]$manifest, $session)
        try {
            $provider.GetTokenAsync([System.Threading.CancellationToken]::None).GetAwaiter().GetResult() | Should -Be 'cached-token'
        } finally { $provider.Dispose() }
    }
}

Describe 'MT5 realtime categories' {
    BeforeEach {
        $script:t = New-TestSink
        $script:rt = [pscustomobject]@{ Sink = $script:t.Sink; Session = $null }
    }
    AfterEach { $script:t.Sink.Dispose() }

    It 'subscribes users, deals, orders, positions and symbols' {
        Register-MT5Realtime -Connection $script:rt -Category Users, Deals, Orders, Positions, Symbols
        @($script:t.Server.Link(0).Invocations) | Should -Be @(
            'SubscribeToUsers()', 'SubscribeToDeals()', 'SubscribeToOrders()', 'SubscribeToPositions()', 'SubscribeToSymbols()')
    }

    It 'repeats them after a reconnect and stops repeating a removed one' {
        Register-MT5Realtime -Connection $script:rt -Category Users, Deals, Orders, Positions, Symbols
        Unregister-MT5Realtime -Connection $script:rt -Category Deals, Symbols
        @($script:t.Server.Link(0).Invocations | Select-Object -Skip 5) | Should -Be @('UnsubscribeFromDeals()', 'UnsubscribeFromSymbols()')
        $script:t.Server.Link(0).Drop($null)
        Read-Until -Sink $script:t.Sink -Method 'Reconnected' | Out-Null
        @($script:t.Server.Link(1).Invocations) | Should -Be @('SubscribeToUsers()', 'SubscribeToOrders()', 'SubscribeToPositions()')
    }

    It 'keeps the tick categories and still needs a symbol for them' {
        { Register-MT5Realtime -Connection $script:rt -Category Ticks } | Should -Throw '*-Symbol is required*'
        Register-MT5Realtime -Connection $script:rt -Category Ticks, TicksBatch -Symbol EURUSD -IntervalMs 500 -MaxBatchSize 100
        @($script:t.Server.Link(0).Invocations) | Should -Be @('SubscribeToTicks(EURUSD)', 'SubscribeToTicksBatch(EURUSD,500,100)')
        Unregister-MT5Realtime -Connection $script:rt -Symbol EURUSD
        @($script:t.Sink.SubscriptionKeys) | Should -Be @('SubscribeToTicksBatch|EURUSD')
    }

    It 'subscribes to all ticks without a symbol, repeats it after a reconnect and removes it' {
        Register-MT5Realtime -Connection $script:rt -Category AllTicks
        @($script:t.Server.Link(0).Invocations) | Should -Be @('SubscribeToAllTicks()')
        $script:t.Server.Link(0).Drop($null)
        Read-Until -Sink $script:t.Sink -Method 'Reconnected' | Out-Null
        @($script:t.Server.Link(1).Invocations) | Should -Be @('SubscribeToAllTicks()')
        Unregister-MT5Realtime -Connection $script:rt -Category AllTicks
        @($script:t.Server.Link(1).Invocations | Select-Object -Last 1) | Should -Be @('UnsubscribeFromAllTicks()')
        $script:t.Sink.SubscriptionKeys | Should -HaveCount 0
        $script:t.Server.Link(1).Push('OnTick', '{"symbol":"XAUUSD","bid":1}')
        (Read-Item -Sink $script:t.Sink).Method | Should -Be 'OnTick'
    }

    It 'starts the margin call stream' {
        Register-MT5Realtime -Connection $script:rt -Category MarginCall
        $deadline = [DateTime]::UtcNow.AddSeconds(5)
        while (-not $script:t.Server.Link(0).HasStream('StreamMarginCallUpdates') -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 5 }
        $script:t.Server.Link(0).HasStream('StreamMarginCallUpdates') | Should -BeTrue
    }

    It 'registers a handler for every MT5 hub event' {
        $handlers = InModuleScope MyWebApi { Get-MyWebApiRealtimeHandler -Hub mt5 }
        $handlers | Should -Contain 'OnUser'
        $handlers | Should -Contain 'OnDeal'
        $handlers | Should -Contain 'OnDealClean'
        $handlers | Should -Contain 'OnOrder'
        $handlers | Should -Contain 'OnOrderClean'
        $handlers | Should -Contain 'OnOrderSync'
        $handlers | Should -Contain 'OnPosition'
        $handlers | Should -Contain 'OnPositionClean'
        $handlers | Should -Contain 'OnPositionSync'
        $handlers | Should -Contain 'OnSymbol'
        $handlers | Should -Contain 'OnSymbolSync'
        $handlers | Should -Contain 'OnMT5ConnectionStatus'
    }

    It 'delivers every MT5 event with its own method name and payload' {
        $handlers = InModuleScope MyWebApi { Get-MyWebApiRealtimeHandler -Hub mt5 }
        $t = New-TestSink -Handlers $handlers
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        foreach ($method in $handlers) { $t.Server.Link(0).Push($method, "{`"login`":42,`"event`":`"$method`"}") }
        $received = @(Receive-MT5Realtime -Connection $rt -TimeoutSeconds 1)
        ($received | ForEach-Object Method) | Should -Be $handlers
        $received[3].Payload.login | Should -Be 42
        $t.Sink.Dispose()
    }
}

Describe 'MT4 realtime categories' {
    It 'subscribes ticks and replays them; streams stay streams' {
        $t = New-TestSink
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        Register-MT4Realtime -Connection $rt -Category Ticks, Users -Symbol EURUSD
        $deadline = [DateTime]::UtcNow.AddSeconds(5)
        while (-not $t.Server.Link(0).HasStream('StreamUserUpdates') -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 5 }
        $t.Server.Link(0).HasStream('StreamUserUpdates') | Should -BeTrue
        $t.Server.Link(0).Drop($null)
        Read-Until -Sink $t.Sink -Method 'Reconnected' | Out-Null
        @($t.Server.Link(1).Invocations | Where-Object { $_ -like 'SubscribeTo*' }) | Should -Be @('SubscribeToTicks(EURUSD)')
        { Register-MT4Realtime -Connection $rt -Category Users, Symbols, Trades, MarginCall } | Should -Not -Throw
        Unregister-MT4Realtime -Connection $rt -Symbol EURUSD
        $t.Sink.SubscriptionKeys | Should -HaveCount 0
        $t.Sink.Dispose()
    }
}

Describe 'MT5 record-change kind' {
    BeforeAll {
        $script:kinds = @{
            OnUser     = @('Added', 'Updated', 'Deleted', 'Archived', 'Restored')
            OnDeal     = @('Added', 'Updated', 'Deleted')
            OnOrder    = @('Added', 'Updated', 'Deleted')
            OnPosition = @('Added', 'Updated', 'Deleted')
            OnSymbol   = @('Added', 'Updated', 'Deleted')
        }
    }

    It 'presents the numeric kind of <method> as its name' -ForEach @(
        @{ method = 'OnUser' }, @{ method = 'OnDeal' }, @{ method = 'OnOrder' }, @{ method = 'OnPosition' }, @{ method = 'OnSymbol' }) {
        $t = New-TestSink -Handlers @($method)
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        $names = $script:kinds[$method]
        for ($i = 0; $i -lt $names.Count; $i++) { $t.Server.Link(0).Push($method, "{`"kind`":$i,`"login`":5}") }
        $out = @(Receive-MT5Realtime -Connection $rt -TimeoutSeconds 1)
        @($out | ForEach-Object { $_.Payload.kind }) | Should -Be $names
        $out[0].Payload.login | Should -Be 5
        $t.Sink.Dispose()
    }

    It 'accepts the kind as a name' {
        $t = New-TestSink -Handlers @('OnUser', 'OnDeal')
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        $t.Server.Link(0).Push('OnUser', '{"kind":"Archived"}')
        $t.Server.Link(0).Push('OnDeal', '{"kind":"Deleted"}')
        @(Receive-MT5Realtime -Connection $rt -TimeoutSeconds 1 | ForEach-Object { $_.Payload.kind }) | Should -Be @('Archived', 'Deleted')
        $t.Sink.Dispose()
    }

    It 'leaves an unknown number and other events untouched' {
        $t = New-TestSink -Handlers @('OnDeal', 'OnTick')
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        $t.Server.Link(0).Push('OnDeal', '{"kind":9}')
        $t.Server.Link(0).Push('OnTick', '{"kind":1}')
        @(Receive-MT5Realtime -Connection $rt -TimeoutSeconds 1 | ForEach-Object { $_.Payload.kind }) | Should -Be @(9, 1)
        $t.Sink.Dispose()
    }
}

# method, property, member names in numeric order; built at discovery time because -ForEach reads it there
$enumCases = @(
    @{ method = 'OnUser';                  field = 'kind';            names = @('Added', 'Updated', 'Deleted', 'Archived', 'Restored') }
    @{ method = 'OnDeal';                  field = 'kind';            names = @('Added', 'Updated', 'Deleted') }
    @{ method = 'OnOrder';                 field = 'kind';            names = @('Added', 'Updated', 'Deleted') }
    @{ method = 'OnPosition';              field = 'kind';            names = @('Added', 'Updated', 'Deleted') }
    @{ method = 'OnSymbol';                field = 'kind';            names = @('Added', 'Updated', 'Deleted') }
    @{ method = 'StreamTrades';            field = 'kind';            names = @('Added', 'Updated', 'Deleted') }
    @{ method = 'StreamTrades';            field = 'cmd';             names = @('Buy', 'Sell', 'BuyLimit', 'SellLimit', 'BuyStop', 'SellStop', 'Balance', 'Credit') }
    @{ method = 'StreamUserUpdates';       field = 'kind';            names = @('Added', 'Updated', 'Deleted') }
    @{ method = 'StreamSymbolUpdates';     field = 'kind';            names = @('Added', 'Updated', 'Deleted') }
    @{ method = 'StreamSymbolUpdates';     field = 'tradeMode';       names = @('No', 'Close', 'Full') }
    @{ method = 'StreamMarginCallUpdates'; field = 'controllingType'; names = @('Percent', 'Currency') }
    @{ method = 'StreamMarginCallUpdates'; field = 'levelType';       names = @('Ok', 'MarginCall', 'StopOut') }
)

Describe 'v2 hub enums by name' {

    It 'converts <method>.<field> from a number, a name, a lower-case name, and passes an unknown value through' -ForEach $enumCases {
        $convert = { param($m, $f, $v) InModuleScope MyWebApi -Parameters @{ m = $m; f = $f; v = $v } { (ConvertTo-MyWebApiRealtimePayload -Method $m -Json ('{"login":1,"' + $f + '":' + $v + '}')).$f } }
        for ($i = 0; $i -lt $names.Count; $i++) {
            & $convert $method $field "$i" | Should -Be $names[$i]
            & $convert $method $field ('"' + $names[$i] + '"') | Should -Be $names[$i]
            & $convert $method $field ('"' + $names[$i].ToLowerInvariant() + '"') | Should -Be $names[$i]
            & $convert $method $field ('"' + $names[$i].ToUpperInvariant() + '"') | Should -Be $names[$i]
        }
        & $convert $method $field "$($names.Count + 40)" | Should -Be ($names.Count + 40)
        & $convert $method $field '"Surprise"' | Should -Be 'Surprise'
        & $convert $method $field '-1' | Should -Be -1
        & $convert $method $field 'null' | Should -BeNullOrEmpty
        & $convert $method $field '"3"' | Should -Be $(if ($names.Count -gt 3) { $names[3] } else { '3' })
    }

    It 'leaves other fields, other events and non-object payloads alone' {
        InModuleScope MyWebApi {
            (ConvertTo-MyWebApiRealtimePayload -Method 'OnTick' -Json '{"kind":1,"cmd":2}').cmd | Should -Be 2
            (ConvertTo-MyWebApiRealtimePayload -Method 'StreamTrades' -Json '{"ticket":7,"volume":1}').ticket | Should -Be 7
            ConvertTo-MyWebApiRealtimePayload -Method 'StreamTrades' -Json '[1,2]' | Should -HaveCount 2
            (ConvertTo-MyWebApiRealtimePayload -Method 'StreamMarginCallUpdates' -Json '{"type":"MarginCall","direction":"Add"}').type | Should -Be 'MarginCall'
        }
    }

    It 'presents the fields of an MT4 stream item by name through Receive-MT4Realtime' {
        $t = New-TestSink
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        Register-MT4Realtime -Connection $rt -Category Trades, Symbols, MarginCall
        foreach ($stream in 'StreamTrades', 'StreamSymbolUpdates', 'StreamMarginCallUpdates') {
            $deadline = [DateTime]::UtcNow.AddSeconds(5)
            while (-not $t.Server.Link(0).HasStream($stream) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 5 }
        }
        $t.Server.Link(0).PushStream('StreamTrades', '{"kind":2,"cmd":"sell","order":9}')
        $t.Server.Link(0).PushStream('StreamSymbolUpdates', '{"kind":"updated","tradeMode":1}')
        $t.Server.Link(0).PushStream('StreamMarginCallUpdates', '{"login":5,"levelType":1,"controllingType":"Currency"}')
        $out = @(Receive-MT4Realtime -Connection $rt -TimeoutSeconds 1)
        ($out | Where-Object Method -eq 'StreamTrades').Payload.kind | Should -Be 'Deleted'
        ($out | Where-Object Method -eq 'StreamTrades').Payload.cmd | Should -Be 'Sell'
        ($out | Where-Object Method -eq 'StreamSymbolUpdates').Payload.kind | Should -Be 'Updated'
        ($out | Where-Object Method -eq 'StreamSymbolUpdates').Payload.tradeMode | Should -Be 'Close'
        ($out | Where-Object Method -eq 'StreamMarginCallUpdates').Payload.levelType | Should -Be 'MarginCall'
        ($out | Where-Object Method -eq 'StreamMarginCallUpdates').Payload.controllingType | Should -Be 'Currency'
        $t.Sink.Dispose()
    }
}

Describe 'MT4 push categories' {
    BeforeEach {
        $script:t = New-TestSink
        $script:rt = [pscustomobject]@{ Sink = $script:t.Sink; Session = $null }
    }
    AfterEach { $script:t.Sink.Dispose() }

    It 'subscribes the push categories, repeats them after a reconnect and stops repeating a removed one' {
        Register-MT4Realtime -Connection $script:rt -Category AllTicks, MarginUpdates, OnlineUpdates, SymbolsPush
        Register-MT4Realtime -Connection $script:rt -Category TicksOHLC -PeriodSeconds 10
        @($script:t.Server.Link(0).Invocations) | Should -Be @(
            'SubscribeToAllTicks()', 'SubscribeToMarginUpdates()', 'SubscribeToOnlineUpdates()', 'SubscribeToSymbols()', 'SubscribeToTicksOHLC(10)')
        Unregister-MT4Realtime -Connection $script:rt -Category MarginUpdates, SymbolsPush
        @($script:t.Server.Link(0).Invocations | Select-Object -Skip 5) | Should -Be @('UnsubscribeFromMarginUpdates()', 'UnsubscribeFromSymbols()')
        $script:t.Server.Link(0).Drop($null)
        Read-Until -Sink $script:t.Sink -Method 'Reconnected' | Out-Null
        @($script:t.Server.Link(1).Invocations) | Should -Be @('SubscribeToAllTicks()', 'SubscribeToOnlineUpdates()', 'SubscribeToTicksOHLC(10)')
    }

    It 'defaults the candle period to 60 seconds, replaces it when registered again and rejects values the server rejects' {
        Register-MT4Realtime -Connection $script:rt -Category TicksOHLC
        Register-MT4Realtime -Connection $script:rt -Category TicksOHLC -PeriodSeconds 5
        @($script:t.Server.Link(0).Invocations) | Should -Be @('SubscribeToTicksOHLC(60)', 'SubscribeToTicksOHLC(5)')
        @($script:t.Sink.SubscriptionKeys) | Should -Be @('SubscribeToTicksOHLC|')
        { Register-MT4Realtime -Connection $script:rt -Category TicksOHLC -PeriodSeconds 61 } | Should -Throw
        { Register-MT4Realtime -Connection $script:rt -Category TicksOHLC -PeriodSeconds 0 } | Should -Throw
    }

    It 'keeps Symbols a stream and needs no symbol to remove a connection-wide subscription' {
        Register-MT4Realtime -Connection $script:rt -Category Symbols
        $deadline = [DateTime]::UtcNow.AddSeconds(5)
        while (-not $script:t.Server.Link(0).HasStream('StreamSymbolUpdates') -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 5 }
        $script:t.Server.Link(0).HasStream('StreamSymbolUpdates') | Should -BeTrue
        $script:t.Sink.SubscriptionKeys | Should -HaveCount 0
        { Unregister-MT4Realtime -Connection $script:rt } | Should -Throw '*-Symbol is required*'
    }

    It 'starts the all-ticks stream' {
        Register-MT4Realtime -Connection $script:rt -Category AllTicksStream
        $deadline = [DateTime]::UtcNow.AddSeconds(5)
        while (-not $script:t.Server.Link(0).HasStream('StreamAllTicks') -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 5 }
        $script:t.Server.Link(0).HasStream('StreamAllTicks') | Should -BeTrue
    }

    It 'registers a handler for every MT4 push event and delivers it under its own name' {
        $handlers = InModuleScope MyWebApi { Get-MyWebApiRealtimeHandler -Hub mt4 }
        foreach ($name in 'OnTicks', 'OnTicksOHLC', 'OnMarginUpdate', 'OnOnlineUpdate', 'OnSymbolUpdate') { $handlers | Should -Contain $name }
        $t = New-TestSink -Handlers $handlers
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        foreach ($method in $handlers) { $t.Server.Link(0).Push($method, '{"login":42}') }
        @(Receive-MT4Realtime -Connection $rt -TimeoutSeconds 1 | ForEach-Object Method) | Should -Be $handlers
        $t.Sink.Dispose()
    }

    It 'presents the enum fields of the new events by name' {
        InModuleScope MyWebApi {
            (ConvertTo-MyWebApiRealtimePayload -Method 'OnOnlineUpdate' -Json '{"type":1,"login":5}').type | Should -Be 'Delete'
            $symbol = ConvertTo-MyWebApiRealtimePayload -Method 'OnSymbolUpdate' -Json '{"kind":2,"symbol":"EURUSD","tradeMode":2}'
            $symbol.kind | Should -Be 'Deleted'
            $symbol.tradeMode | Should -Be 'Full'
            $margin = ConvertTo-MyWebApiRealtimePayload -Method 'OnMarginUpdate' -Json '{"margins":[{"login":1,"levelType":2,"controllingType":1},{"login":2,"levelType":"ok","controllingType":0}]}'
            $margin.margins[0].levelType | Should -Be 'StopOut'
            $margin.margins[0].controllingType | Should -Be 'Currency'
            $margin.margins[1].levelType | Should -Be 'Ok'
            (ConvertTo-MyWebApiRealtimePayload -Method 'OnMarginUpdate' -Json '{"margins":[]}').margins | Should -HaveCount 0
        }
    }
}

Describe 'hub arguments are always passed in full' {
    # ASP.NET Core SignalR does not apply C# default values: every parameter of a hub method must be sent.
    BeforeEach { $script:t = New-TestSink; $script:rt = [pscustomobject]@{ Sink = $script:t.Sink; Session = $null } }
    AfterEach { $script:t.Sink.Dispose() }

    It 'sends one null argument to StreamTicks for every symbol, and the symbol otherwise, on both hubs' {
        foreach ($hub in 'MT4', 'MT5') {
            $t = New-TestSink
            $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
            & "Register-${hub}Realtime" -Connection $rt -Category TicksStream -Symbol EURUSD, XAUUSD
            & "Register-${hub}Realtime" -Connection $rt -Category TicksStream
            $deadline = [DateTime]::UtcNow.AddSeconds(5)
            while (@($t.Server.Link(0).Invocations | Where-Object { $_ -like 'stream:StreamTicks*' }).Count -lt 3 -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 5 }
            @($t.Server.Link(0).Invocations | Where-Object { $_ -like 'stream:StreamTicks*' } | Sort-Object) | Should -Be @('stream:StreamTicks(EURUSD)', 'stream:StreamTicks(null)', 'stream:StreamTicks(XAUUSD)')
            $t.Sink.Dispose()
        }
    }

    It 'sends no argument to the parameterless streams' {
        Register-MT4Realtime -Connection $script:rt -Category AllTicksStream, Trades, Users, Symbols, MarginCall
        $deadline = [DateTime]::UtcNow.AddSeconds(5)
        while (@($script:t.Server.Link(0).Invocations | Where-Object { $_ -like 'stream:*' }).Count -lt 5 -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 5 }
        @($script:t.Server.Link(0).Invocations | Where-Object { $_ -like 'stream:*' } | Sort-Object) | Should -Be @(
            'stream:StreamAllTicks()', 'stream:StreamMarginCallUpdates()', 'stream:StreamSymbolUpdates()', 'stream:StreamTrades()', 'stream:StreamUserUpdates()')
    }

    It 'sends the server defaults explicitly when a numeric option is not given' {
        Register-MT4Realtime -Connection $script:rt -Category TicksBatch, TicksOHLC -Symbol EURUSD
        Register-MT5Realtime -Connection $script:rt -Category TicksBatch -Symbol XAUUSD
        @($script:t.Server.Link(0).Invocations) | Should -Be @('SubscribeToTicksBatch(EURUSD,200,200)', 'SubscribeToTicksOHLC(60)', 'SubscribeToTicksBatch(XAUUSD,200,200)')
    }

    It 'replays the full argument lists after a reconnect and reopens the streams with them' {
        Register-MT4Realtime -Connection $script:rt -Category TicksBatch, TicksOHLC, TicksStream -Symbol EURUSD
        $script:t.Server.Link(0).Drop($null)
        Read-Until -Sink $script:t.Sink -Method 'Reconnected' | Out-Null
        $deadline = [DateTime]::UtcNow.AddSeconds(5)
        while (@($script:t.Server.Link(1).Invocations | Where-Object { $_ -like 'stream:*' }).Count -lt 1 -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 5 }
        @($script:t.Server.Link(1).Invocations) | Should -Contain 'SubscribeToTicksBatch(EURUSD,200,200)'
        @($script:t.Server.Link(1).Invocations) | Should -Contain 'SubscribeToTicksOHLC(60)'
        @($script:t.Server.Link(1).Invocations) | Should -Contain 'stream:StreamTicks(EURUSD)'
    }
}

# The v2 records publish the platform record in full: credentials included, byte fields as Base64
# text, and the symbol session calendar as a nested list of weekdays and windows. These tests feed
# the messages the hubs send and check that every field reaches the caller unchanged, so a field
# the server added cannot silently disappear or come back with another value or type.
Describe 'expanded v2 records reach the caller whole' {

    It 'keeps every field of an MT4 trade record and names its enums' {
        $json = @'
{"kind":2,"order":555001,"login":900100,"symbol":"EURUSD","cmd":1,"volumeLots":0.25,"openPrice":1.12345,
"openTime":"2026-12-14T10:00:00","sl":1.11,"tp":1.14,"closePrice":1.13,"closeTime":"2026-12-14T12:00:00",
"commission":-2.5,"storage":-0.75,"profit":12.5,"taxes":0,"comment":"synthetic","state":3,"reason":7,
"activationType":-1,"magic":777,"marginRate":1,"digits":5,"expiration":null,"timeStamp":"2026-12-14T12:00:05",
"commissionAgent":0.1,"gatewayVolume":250,"gatewayVolumeLots":0.25,"gatewayOrder":88,"gatewayOpenPrice":11234,
"gatewayClosePrice":11300,"convRates":[1.1,1.2,1.3,1.4,1.5,1.6,1.7,1.8],"convReserv":"AAECAwQFBgcICQ==",
"apiData":[1,2,3,4,5,6,7,8]}
'@
        $p = InModuleScope MyWebApi -Parameters @{ json = $json } {
            ConvertTo-MyWebApiRealtimePayload -Method 'StreamTrades' -Json $json
        }
        $p.PSObject.Properties.Name | Should -Be @('kind', 'order', 'login', 'symbol', 'cmd', 'volumeLots', 'openPrice',
            'openTime', 'sl', 'tp', 'closePrice', 'closeTime', 'commission', 'storage', 'profit', 'taxes', 'comment',
            'state', 'reason', 'activationType', 'magic', 'marginRate', 'digits', 'expiration', 'timeStamp',
            'commissionAgent', 'gatewayVolume', 'gatewayVolumeLots', 'gatewayOrder', 'gatewayOpenPrice',
            'gatewayClosePrice', 'convRates', 'convReserv', 'apiData')
        $p.kind | Should -Be 'Deleted'
        $p.cmd | Should -Be 'Sell'
        $p.state | Should -Be 'ClosedNormal'
        $p.reason | Should -Be 'API'
        $p.activationType | Should -Be 'SLRollback'
        $p.convReserv | Should -BeExactly 'AAECAwQFBgcICQ=='
        $p.convRates | Should -Be @(1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 1.8)
        $p.apiData | Should -Be @(1, 2, 3, 4, 5, 6, 7, 8)
        $p.gatewayVolumeLots | Should -Be 0.25
    }

    It 'delivers an MT4 account record with its credentials and leaves the free-text fields alone' {
        $json = @'
{"kind":1,"login":900100,"group":"demo\\standard","name":"Synthetic Holder","country":"ES","leverage":100,
"balance":10000.5,"credit":0,"enabled":true,"readOnly":false,"regDate":"2026-01-02T03:04:05",
"lastDate":"2026-12-14T09:00:00","email":"synthetic@example.invalid","phone":"+34900000000",
"comment":"synthetic record","enableFlags":3,"enableChangePassword":3,"enableOtp":-1,
"enableReserved":[7,8],"timeStamp":"2026-12-14T09:00:01","city":"Malaga","state":"Andalucia",
"zipCode":"29001","address":"Calle Synthetic 1","leadSource":"api","id":"A-000123","status":"active",
"agentAccount":0,"lastIp":16909060,"prevMonthBalance":9000,"prevBalance":9500,"interestRate":0,
"taxes":0,"prevMonthEquity":9000,"prevEquity":9500,"reserved2":"AAECAwQFBgcICQoLDA0ODw==","sendReports":0,
"userColor":255,"unused":"AAAA","password":"cGFzc3dvcmQ=","passwordInvestor":"aW52ZXN0b3I=",
"passwordPhone":"1234","otpSecret":"b3RwLXNlY3JldA==","apiData":"AQID","secureReserved":"c2VjcmV0",
"mqid":4294967295}
'@
        $p = InModuleScope MyWebApi -Parameters @{ json = $json } {
            ConvertTo-MyWebApiRealtimePayload -Method 'StreamUserUpdates' -Json $json
        }
        $p.PSObject.Properties.Name | Should -Be @('kind', 'login', 'group', 'name', 'country', 'leverage', 'balance',
            'credit', 'enabled', 'readOnly', 'regDate', 'lastDate', 'email', 'phone', 'comment', 'enableFlags',
            'enableChangePassword', 'enableOtp', 'enableReserved', 'timeStamp', 'city', 'state', 'zipCode', 'address',
            'leadSource', 'id', 'status', 'agentAccount', 'lastIp', 'prevMonthBalance', 'prevBalance', 'interestRate',
            'taxes', 'prevMonthEquity', 'prevEquity', 'reserved2', 'sendReports', 'userColor', 'unused', 'password',
            'passwordInvestor', 'passwordPhone', 'otpSecret', 'apiData', 'secureReserved', 'mqid')
        $p.kind | Should -Be 'Updated'
        # credentials are delivered as the server sent them, in their Base64 form, never masked
        $p.password | Should -BeExactly 'cGFzc3dvcmQ='
        $p.passwordInvestor | Should -BeExactly 'aW52ZXN0b3I='
        $p.passwordPhone | Should -BeExactly '1234'
        $p.otpSecret | Should -BeExactly 'b3RwLXNlY3JldA=='
        $p.apiData | Should -BeExactly 'AQID'
        $p.unused | Should -BeExactly 'AAAA'
        $p.secureReserved | Should -BeExactly 'c2VjcmV0'
        $p.enableReserved | Should -Be @(7, 8)
        # the three flag fields are raw integers on the wire (0/other, the server also reports values
        # above 1 and negative ones), not booleans
        $p.enableChangePassword | Should -Be 3
        $p.enableOtp | Should -Be -1
        $p.sendReports | Should -Be 0
        ($p.enableChangePassword -is [bool]) | Should -BeFalse
        ($p.enableOtp -is [bool]) | Should -BeFalse
        ($p.sendReports -is [bool]) | Should -BeFalse
        # reserved2 is the platform's sixteen raw bytes, Base64 on the wire
        $p.reserved2 | Should -BeExactly 'AAECAwQFBgcICQoLDA0ODw=='
        ([Convert]::FromBase64String($p.reserved2)).Length | Should -Be 16
        $p.lastIp | Should -Be 16909060
        $p.mqid | Should -Be 4294967295
        # a free-text field that names a region must not be read as an enum or a date
        $p.state | Should -BeExactly 'Andalucia'
        $p.id | Should -BeExactly 'A-000123'
    }

    It 'keeps the MT4 symbol session calendar and names the config enums' {
        $sessions = @()
        for ($day = 0; $day -lt 7; $day++) {
            $sessions += @{
                dayOfWeek      = $day
                quoteOvernight = 0
                tradeOvernight = 1
                reserved       = @(0, 0)
                quote          = @(@{ openHour = 0; openMinute = 0; closeHour = 23; closeMinute = 59 },
                                   @{ openHour = 0; openMinute = 0; closeHour = 0; closeMinute = 0 })
                trade          = @(@{ openHour = 1; openMinute = 5; closeHour = 22; closeMinute = 55 })
            }
        }
        $record = [ordered]@{
            kind = 2; symbol = 'EURUSD'; description = 'Euro vs US Dollar'; currency = 'USD'; digits = 5
            tradeMode = 2; spread = 12; stopsLevel = 30; freezeLevel = 10; contractSize = 100000
            tickValue = 1; tickSize = 0.00001; marginInitial = 0.5; marginMaintenance = 0.25; source = 'synthetic'
            type = 1; backgroundColor = 16777215; count = 4711; countOriginal = 4700; realtime = 1
            starting = '2026-01-01T00:00:00'; expiration = '2027-01-01T00:00:00'
            profitCalculationMode = 1; profitReserved = 0; filter = 0; filterCounter = 0; filterLimit = 0
            filterSmoothing = 0; filterReserved = 0.5; logging = 0; spreadBalance = 0; symbolExecMode = 2
            swapEnable = 1; swapType = 3; swapLong = -1.5; swapShort = 0.75; swapRollover3Days = 3
            gtcMode = 1; marginCalculationMode = 4; marginHedged = 0.5; marginDivider = 1; percentage = 0
            point = 0.00001; multiply = 1; bidTickValue = 1; askTickValue = 1; longOnly = 0; instantMaxVolume = 0
            marginCurrency = 'USD'; marginHedgedStrong = 0; valueDate = '2026-12-14T00:00:00'; quotesDelay = 0
            swapOpenPrice = 0; swapVariationMargin = 0; sessions = $sessions; unused = @(0, 0); externalUnused = @(0)
        }
        $p = InModuleScope MyWebApi -Parameters @{ json = ($record | ConvertTo-Json -Depth 10 -Compress) } {
            ConvertTo-MyWebApiRealtimePayload -Method 'StreamSymbolUpdates' -Json $json
        }
        $p.tradeMode | Should -Be 'Full'
        $p.profitCalculationMode | Should -Be 'CFD'
        $p.symbolExecMode | Should -Be 'Market'
        $p.swapType | Should -Be 'MarginCurrency'
        $p.gtcMode | Should -Be 'GTC'
        $p.marginCalculationMode | Should -Be 'CFDLeverage'
        $p.sessions.Count | Should -Be 7
        $p.sessions[0].quoteOvernight | Should -Be 0
        $p.sessions[0].tradeOvernight | Should -Be 1
        $p.sessions[0].quote[1].closeHour | Should -Be 0
        $p.sessions[6].trade[0].openHour | Should -Be 1
        $p.sessions[6].trade[0].openMinute | Should -Be 5
        $p.sessions[6].trade[0].closeMinute | Should -Be 55
        $p.sessions[3].reserved | Should -Be @(0, 0)
        $p.count | Should -Be 4711
    }

    It 'keeps the MT5 symbol session calendar nested two levels deep' {
        $days = @(
            @{ open = 0; openHours = 0; openMinutes = 0; close = 0; closeHours = 0; closeMinutes = 0 },
            @{ open = 60; openHours = 1; openMinutes = 0; close = 1439; closeHours = 23; closeMinutes = 59 }
        )
        # Two windows per open day: a one-element list would serialize as a bare object, and the
        # server always keeps the positional layout of its own session slots.
        $calendar = @($days, @(), @(), @(), @(), @(), $days)
        $json = @{
            kind = 'Updated'; symbol = 'EURUSD'; path = 'Forex\\EURUSD'; digits = 5; tradeMode = 'Full'
            volumeMinExt = 100000; volumeStepExt = 100000; marginRateInitial = @{ forex = 0.5; cfd = 1.25 }
            marginRateMaintenance = @{ forex = 0.25 }
            sessionQuote = $calendar
            sessionTrade = @($days, @(), @(), @(), @(), @(), $days)
            swapRateSunday = 0; swapRateSaturday = 0
        } | ConvertTo-Json -Depth 10 -Compress
        $p = InModuleScope MyWebApi -Parameters @{ json = $json } {
            ConvertTo-MyWebApiRealtimePayload -Method 'OnSymbol' -Json $json
        }
        $p.sessionQuote.Count | Should -Be 7
        $p.sessionQuote[0][1].openMinutes | Should -Be 0
        $p.sessionQuote[0][1].closeMinutes | Should -Be 59
        $p.sessionQuote[0][1].close | Should -Be 1439
        $p.sessionQuote[1].Count | Should -Be 0
        $p.sessionTrade[6][1].openHours | Should -Be 1
        $p.marginRateInitial.forex | Should -Be 0.5
        $p.marginRateInitial.cfd | Should -Be 1.25
        $p.marginRateMaintenance.forex | Should -Be 0.25
        $p.volumeMinExt | Should -Be 100000
        $p.kind | Should -Be 'Updated'
    }

    It 'keeps MT5 identifiers above 2^53 and the account credentials' {
        $t = New-TestSink -Handlers @('OnUser', 'OnDeal')
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        $t.Server.Link(0).Push('OnUser', '{"kind":"Added","login":9007199254740993,"group":"demo","name":"Synthetic",' +
            '"rights":"Trader, Manager","phonePassword":"4321","otpSecret":"c3ludGhldGljLW90cA==",' +
            '"account":"EXT-0001","id":"A-1","mqid":"SyntheticMQ","balance":1000.25}')
        $t.Server.Link(0).Push('OnDeal', '{"kind":"Updated","deal":18446744073709551615,"order":9007199254740995,' +
            '"login":9007199254740993,"volumeExt":18014398509481984,"price":1.12345,"comment":"synthetic"}')
        $out = @(Receive-MT5Realtime -Connection $rt -TimeoutSeconds 1)
        $user = $out | Where-Object Method -eq 'OnUser'
        $deal = $out | Where-Object Method -eq 'OnDeal'
        $user.Payload.login | Should -Be ([bigint]9007199254740993)
        $user.Payload.phonePassword | Should -BeExactly '4321'
        $user.Payload.otpSecret | Should -BeExactly 'c3ludGhldGljLW90cA=='
        $user.Payload.rights | Should -BeExactly 'Trader, Manager'
        $user.Payload.account | Should -BeExactly 'EXT-0001'
        $user.Payload.mqid | Should -BeExactly 'SyntheticMQ'
        $deal.Payload.deal | Should -Be ([bigint]18446744073709551615)
        $deal.Payload.order | Should -Be ([bigint]9007199254740995)
        $deal.Payload.volumeExt | Should -Be ([bigint]18014398509481984)
        $deal.Payload.kind | Should -Be 'Updated'
        $t.Sink.Dispose()
    }

    It 'passes the MT5 apiData records through as sent, bits included' {
        $t = New-TestSink -Handlers @('OnUser', 'OnOrder', 'OnDeal', 'OnPosition')
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        # The native record limits id to 1..15 and appId to 1..4095; the whole 64-bit range lives in bits.
        $api = '[{"appId":7,"id":1,"bits":"0123456789abcdef"},{"appId":4095,"id":15,"bits":"ffffffffffffffff"}]'
        foreach ($method in 'OnUser', 'OnOrder', 'OnDeal', 'OnPosition') {
            $t.Server.Link(0).Push($method, '{"kind":"Updated","login":900100,"apiData":' + $api + '}')
        }
        $t.Server.Link(0).Push('OnDeal', '{"kind":"Deleted","deal":1,"apiData":null}')
        $out = @(Receive-MT5Realtime -Connection $rt -TimeoutSeconds 1)
        foreach ($method in 'OnUser', 'OnOrder', 'OnDeal', 'OnPosition') {
            $api = ($out | Where-Object Method -eq $method | Select-Object -First 1).Payload.apiData
            $api.Count | Should -Be 2
            $api[0].appId | Should -Be 7
            $api[0].id | Should -Be 1
            # the bits are a 64-bit value written as 16 lowercase hex digits and must stay that exact text
            $api[0].bits | Should -BeExactly '0123456789abcdef'
            ($api[0].bits -is [string]) | Should -BeTrue
            $api[1].appId | Should -Be 4095
            $api[1].id | Should -Be 15
            $api[1].bits | Should -BeExactly 'ffffffffffffffff'
            $api[1].bits.Length | Should -Be 16
        }
        @($out | Where-Object { $_.Method -eq 'OnDeal' -and $null -eq $_.Payload.apiData }).Count | Should -Be 1
        $t.Sink.Dispose()
    }

    It 'passes the MT5 tick reserved block through unchanged' {
        $t = New-TestSink -Handlers @('OnTick')
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        $reserved = @(1) + @(2..25) + @(4294967295)
        $t.Server.Link(0).Push('OnTick', '{"symbol":"EURUSD","bid":1.1,"ask":1.2,"last":1.15,' +
            '"lastTime":"2026-12-15T10:00:00","volumeExt":18014398509481984,"flags":"Bid, Ask","reserved":' +
            ($reserved | ConvertTo-Json -Compress) + '}')
        $payload = (@(Receive-MT5Realtime -Connection $rt -TimeoutSeconds 1) | Where-Object Method -eq 'OnTick').Payload
        $payload.reserved.Count | Should -Be 26
        $payload.reserved[0] | Should -Be 1
        $payload.reserved[3] | Should -Be 4
        $payload.reserved[25] | Should -Be 4294967295
        $payload.reserved | Should -Be $reserved
        $payload.volumeExt | Should -Be ([bigint]18014398509481984)
        $t.Sink.Dispose()
    }

    It 'keeps the alignment block of every MT4 session window' {
        $align = @(1, -1, 32767, -32768, 7, 42, 300)
        $other = @(11, 12, 13, 14, 15, 16, 17)
        $windows = @(
            @{ openHour = 0; openMinute = 0; closeHour = 23; closeMinute = 59; align = $align },
            @{ openHour = 1; openMinute = 5; closeHour = 22; closeMinute = 55; align = $other }
        )
        $record = [ordered]@{
            kind = 'Updated'; symbol = 'EURUSD'; digits = 5; tradeMode = 'Full'
            sessions = @(
                @{ dayOfWeek = 0; quoteOvernight = 0; tradeOvernight = 0; reserved = @(0, 0); quote = $windows; trade = $windows },
                @{ dayOfWeek = 1; quoteOvernight = 0; tradeOvernight = 0; reserved = @(0, 0); quote = $windows; trade = $windows }
            )
        }
        $p = InModuleScope MyWebApi -Parameters @{ json = ($record | ConvertTo-Json -Depth 10 -Compress) } {
            ConvertTo-MyWebApiRealtimePayload -Method 'StreamSymbolUpdates' -Json $json
        }
        $p.sessions[0].quote[0].align.Count | Should -Be 7
        $p.sessions[0].quote[0].align | Should -Be $align
        $p.sessions[0].quote[0].align[1] | Should -Be -1
        $p.sessions[0].quote[0].align[2] | Should -Be 32767
        $p.sessions[0].quote[0].align[3] | Should -Be -32768
        $p.sessions[0].trade[1].align | Should -Be $other
        $p.sessions[1].quote[0].closeMinute | Should -Be 59
        $p.sessions[1].trade[1].align[6] | Should -Be 17
    }

    It 'passes the MT5 user external accounts and per-account limits through unchanged' {
        $t = New-TestSink -Handlers @('OnUser')
        $rt = [pscustomobject]@{ Sink = $t.Sink; Session = $null }
        $t.Server.Link(0).Push('OnUser', '{"kind":"Updated","login":900100,"group":"demo",' +
            '"externalAccounts":[{"gatewayId":"18446744073709551615","account":"EXT-0000000000000001"},' +
            '{"gatewayId":"7","account":" Opaque Account 2 "}],"visitorID":"18446744073709551615",' +
            '"limitOrders":25,"limitPositionsValue":100000.5,"apiData":null}')
        $t.Server.Link(0).Push('OnUser', '{"kind":"Updated","login":900101,"group":"demo","externalAccounts":null,' +
            '"visitorID":"0","limitOrders":0,"limitPositionsValue":0}')
        $out = @(Receive-MT5Realtime -Connection $rt -TimeoutSeconds 1 | Where-Object Method -eq 'OnUser')
        $linked = $out[0].Payload
        $linked.externalAccounts.Count | Should -Be 2
        # gatewayId is a decimal string: the whole 64-bit range must survive as that exact text
        $linked.externalAccounts[0].gatewayId | Should -BeExactly '18446744073709551615'
        ($linked.externalAccounts[0].gatewayId -is [string]) | Should -BeTrue
        $linked.externalAccounts[0].account | Should -BeExactly 'EXT-0000000000000001'
        $linked.externalAccounts[1].gatewayId | Should -BeExactly '7'
        # the account string is opaque: not trimmed, validated or parsed
        $linked.externalAccounts[1].account | Should -BeExactly ' Opaque Account 2 '
        # visitorID is a decimal string too: the whole unsigned 64-bit range without the precision
        # a JSON number loses in JavaScript
        $linked.visitorID | Should -BeExactly '18446744073709551615'
        ($linked.visitorID -is [string]) | Should -BeTrue
        $linked.limitOrders | Should -Be 25
        $linked.limitPositionsValue | Should -Be 100000.5
        $out[1].Payload.visitorID | Should -BeExactly '0'
        $null -eq $out[1].Payload.externalAccounts | Should -BeTrue
        $t.Sink.Dispose()
    }

    It 'returns a record nested deeper than twenty levels instead of ending the stream' {
        $json = '{"symbol":"EURUSD","sessions":' + ('[' * 25) + '{"open":15,"close":1439}' + (']' * 25) + '}'
        $p = InModuleScope MyWebApi -Parameters @{ json = $json } {
            ConvertTo-MyWebApiRealtimePayload -Method 'OnSymbol' -Json $json
        }
        $node = $p.sessions
        while ($node -is [System.Array]) { $node = $node[0] }
        $node.open | Should -Be 15
        $node.close | Should -Be 1439
    }
}
