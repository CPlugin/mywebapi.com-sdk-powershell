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
        public bool Connected;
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
        Write-Host "DIAG ps=$($PSVersionTable.PSVersion) rt=$([Environment]::Version) links=$($script:t.Server.LinkCount) l0=[$(@($script:t.Server.Link(0).Invocations) -join ';')] l1=[$(@($script:t.Server.Link(1).Invocations) -join ';')] fault=[$($script:t.Sink.Fault)]"
        $diag = @(); for ($i = 0; $i -lt 20; $i++) { $x = Read-Item -Sink $script:t.Sink -TimeoutMs 200; if ($null -eq $x) { break }; $diag += "$($x.Method):$($x.Json)" }; Write-Host "DIAG items=$($diag -join ' | ')"
        @($script:t.Server.Link(1).Invocations) | Should -Contain 'SubscribeToTicksBatch(EURUSD,200,200)'
        @($script:t.Server.Link(1).Invocations) | Should -Contain 'SubscribeToTicksOHLC(60)'
        @($script:t.Server.Link(1).Invocations) | Should -Contain 'stream:StreamTicks(EURUSD)'
    }
}
