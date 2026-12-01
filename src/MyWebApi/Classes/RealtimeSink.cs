using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.AspNetCore.SignalR;
using Microsoft.AspNetCore.SignalR.Client;

namespace MyWebApi
{
    // One physical hub connection. The sink only talks to this interface, so the reconnect logic
    // runs against a scripted fake in the tests and against SignalR in production.
    public interface IHubLink : IAsyncDisposable
    {
        bool IsConnected { get; }
        event Func<Exception, Task> Closed;
        void On(string method, Action<string> handler);
        Task StartAsync(CancellationToken cancellationToken);
        Task StopAsync(CancellationToken cancellationToken);
        Task InvokeAsync(string method, object[] args, CancellationToken cancellationToken);
        IAsyncEnumerable<string> StreamAsync(string method, object[] args, CancellationToken cancellationToken);
    }

    public sealed class SignalRHubLink : IHubLink
    {
        private readonly HubConnection _connection;

        public SignalRHubLink(HubConnection connection)
        {
            _connection = connection ?? throw new ArgumentNullException(nameof(connection));
        }

        public bool IsConnected => _connection.State == HubConnectionState.Connected;

        public event Func<Exception, Task> Closed
        {
            add { _connection.Closed += value; }
            remove { _connection.Closed -= value; }
        }

        public void On(string method, Action<string> handler)
        {
            _connection.On<JsonElement>(method, element => handler(element.GetRawText()));
        }

        public Task StartAsync(CancellationToken cancellationToken) => _connection.StartAsync(cancellationToken);

        public Task StopAsync(CancellationToken cancellationToken) => _connection.StopAsync(cancellationToken);

        public Task InvokeAsync(string method, object[] args, CancellationToken cancellationToken) =>
            _connection.InvokeCoreAsync(method, typeof(object), args ?? Array.Empty<object>(), cancellationToken);

        public async IAsyncEnumerable<string> StreamAsync(string method, object[] args, [EnumeratorCancellation] CancellationToken cancellationToken)
        {
            await foreach (var item in _connection.StreamAsyncCore<JsonElement>(method, args ?? Array.Empty<object>(), cancellationToken))
            {
                yield return item.GetRawText();
            }
        }

        public ValueTask DisposeAsync() => _connection.DisposeAsync();
    }

    // Builds a hub connection for one hub URL. The v2 hubs read the token from the signalr_token
    // query parameter of the handshake, so every new connection needs a URL with a fresh token;
    // SignalR's built-in automatic reconnect would reuse the stale one.
    public sealed class SignalRHubLinkFactory
    {
        private readonly string _baseUrl;
        private readonly string _tradePlatform;

        public SignalRHubLinkFactory(string baseUrl, string hub, string tradePlatform)
        {
            _baseUrl = baseUrl.TrimEnd('/') + "/hubs/" + hub + "/v2";
            _tradePlatform = tradePlatform;
        }

        public IHubLink Create(string token)
        {
            var url = _baseUrl + "?tradePlatform=" + Uri.EscapeDataString(_tradePlatform)
                + "&signalr_token=" + Uri.EscapeDataString(token ?? "");
            var connection = new HubConnectionBuilder().WithUrl(url).Build();
            return new SignalRHubLink(connection);
        }
    }

    // The access token comes from the module's own token code (OAuth refresh with its endpoint
    // checks), which is PowerShell. A reconnect runs on a thread with no runspace, so the call is
    // made in a private worker runspace that imports the module once and is reused afterwards.
    public sealed class RunspaceTokenProvider : IDisposable
    {
        private readonly string _modulePath;
        private readonly object _context;
        private readonly SemaphoreSlim _gate = new SemaphoreSlim(1, 1);
        private Runspace _runspace;

        public RunspaceTokenProvider(string modulePath, object context)
        {
            _modulePath = modulePath ?? throw new ArgumentNullException(nameof(modulePath));
            _context = context;
        }

        public Task<string> GetTokenAsync(CancellationToken cancellationToken) =>
            RunAsync(
                "param($modulePath, $context) " +
                "$module = Get-Module MyWebApi; " +
                "if (-not $module) { $module = Import-Module -Name $modulePath -PassThru } " +
                "& $module { param($c) Get-MyWebApiToken -Connection $c } $context",
                cancellationToken);

        // Separate entry point so a test can prove the worker runspace without the module.
        public Task<string> RunAsync(string script, CancellationToken cancellationToken)
        {
            return Task.Run(async () =>
            {
                await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
                try
                {
                    if (_runspace == null)
                    {
                        _runspace = RunspaceFactory.CreateRunspace(InitialSessionState.CreateDefault2());
                        _runspace.Open();
                    }
                    using (var ps = PowerShell.Create())
                    {
                        ps.Runspace = _runspace;
                        ps.AddScript(script).AddArgument(_modulePath).AddArgument(_context);
                        using (cancellationToken.Register(() => { try { ps.Stop(); } catch (Exception) { } }))
                        {
                            var result = ps.Invoke();
                            if (ps.HadErrors)
                            {
                                var error = ps.Streams.Error.Count > 0 ? ps.Streams.Error[0].Exception : null;
                                throw new InvalidOperationException("Token request failed: " + (error?.Message ?? "unknown error"), error);
                            }
                            cancellationToken.ThrowIfCancellationRequested();
                            var token = result.Count > 0 ? result[result.Count - 1]?.BaseObject as string : null;
                            if (string.IsNullOrEmpty(token)) throw new InvalidOperationException("The token request returned no access token.");
                            return token;
                        }
                    }
                }
                finally { _gate.Release(); }
            });
        }

        public void Dispose()
        {
            var runspace = Interlocked.Exchange(ref _runspace, null);
            try { runspace?.Dispose(); } catch (Exception) { }
        }
    }

    public sealed class RealtimeOptions
    {
        // Delay before attempt 1, 2, 3, ...; the last value repeats until the sink is stopped.
        public TimeSpan[] Backoff { get; set; } = new[]
        {
            TimeSpan.Zero, TimeSpan.FromSeconds(2), TimeSpan.FromSeconds(10), TimeSpan.FromSeconds(30)
        };
        public bool Reconnect { get; set; } = true;
        public int QueueCapacity { get; set; } = 1024;
        // How long a full queue holds a SignalR callback before the item is dropped.
        public int EnqueueWaitMs { get; set; } = 100;
        public string[] Handlers { get; set; } = Array.Empty<string>();
    }

    public sealed class RealtimeSink : IDisposable
    {
        private static readonly JsonSerializerOptions ControlJson = new JsonSerializerOptions { PropertyNamingPolicy = JsonNamingPolicy.CamelCase };

        private readonly Func<string, IHubLink> _linkFactory;
        private readonly Func<CancellationToken, Task<string>> _tokenProvider;
        private readonly RealtimeOptions _options;
        private readonly CancellationTokenSource _cts = new CancellationTokenSource();
        private readonly object _gate = new object();

        // Queue: data items are bounded by _space (a full queue drops them after a short wait);
        // control items always pass, so a status notice is never lost behind a burst of ticks.
        private readonly ConcurrentQueue<PayloadEnvelope> _queue = new ConcurrentQueue<PayloadEnvelope>();
        private readonly SemaphoreSlim _items = new SemaphoreSlim(0);
        private readonly SemaphoreSlim _space;
        private long _droppedTotal;
        private long _droppedPending;
        private int _dropNoticeQueued;
        private int _completed;

        private readonly List<string> _handlers = new List<string>();
        private readonly List<SubscriptionRecord> _subscriptions = new List<SubscriptionRecord>();
        private readonly ConcurrentBag<Task> _streamTasks = new ConcurrentBag<Task>();
        private IHubLink _link;
        private int _generation;
        private TaskCompletionSource<bool> _generationChanged = NewSignal();
        private Task _reconnectTask = Task.CompletedTask;
        private readonly HashSet<string> _streamKeys = new HashSet<string>();
        private int _reconnecting;
        private Exception _fault;
        private int _stopped;
        private int _disposed;

        public Exception Fault => Volatile.Read(ref _fault);
        public bool HasFault => Fault != null;
        public long DroppedCount => Interlocked.Read(ref _droppedTotal);
        public int Generation { get { lock (_gate) return _generation; } }
        public bool IsConnected { get { lock (_gate) return _link != null && _link.IsConnected; } }
        public bool ReconnectEnabled => _options.Reconnect;
        // Released with the sink (the worker runspace behind the token provider).
        public IDisposable Owned { get; set; }

        public RealtimeSink(Func<string, IHubLink> linkFactory, Func<CancellationToken, Task<string>> tokenProvider, RealtimeOptions options)
        {
            _linkFactory = linkFactory ?? throw new ArgumentNullException(nameof(linkFactory));
            _tokenProvider = tokenProvider;
            _options = options ?? new RealtimeOptions();
            if (_options.Reconnect && tokenProvider == null) throw new ArgumentNullException(nameof(tokenProvider), "Reconnect needs a token provider.");
            if (_options.Backoff == null || _options.Backoff.Length == 0) throw new ArgumentException("Backoff needs at least one delay.", nameof(options));
            _space = new SemaphoreSlim(_options.QueueCapacity, _options.QueueCapacity);
            _handlers.AddRange(_options.Handlers ?? Array.Empty<string>());
        }

        private static TaskCompletionSource<bool> NewSignal() =>
            new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);

        // ---- queue ---------------------------------------------------------------------------

        private void Enqueue(PayloadEnvelope payload)
        {
            if (_cts.IsCancellationRequested || Volatile.Read(ref _completed) == 1) return;
            bool taken;
            try { taken = _space.Wait(_options.EnqueueWaitMs, _cts.Token); }
            catch (OperationCanceledException) { return; }
            if (!taken)
            {
                Interlocked.Increment(ref _droppedTotal);
                Interlocked.Increment(ref _droppedPending);
                // One notice covers every drop until the consumer reads it.
                if (Interlocked.CompareExchange(ref _dropNoticeQueued, 1, 0) == 0)
                    EnqueueControl(new PayloadEnvelope { Method = "ItemsDropped", IsDropNotice = true });
                return;
            }
            _queue.Enqueue(payload);
            _items.Release();
        }

        private void EnqueueControl(string method, object payload)
        {
            EnqueueControl(new PayloadEnvelope { Method = method, Json = JsonSerializer.Serialize(payload, ControlJson) });
        }

        private void EnqueueControl(PayloadEnvelope envelope)
        {
            if (Volatile.Read(ref _completed) == 1) return;
            envelope.IsControl = true;
            _queue.Enqueue(envelope);
            _items.Release();
        }

        public bool TryTake(out object item, int timeoutMs)
        {
            item = null;
            try
            {
                while (true)
                {
                    if (!_items.Wait(timeoutMs, _cts.Token)) return false;
                    if (!_queue.TryDequeue(out var envelope))
                    {
                        // Wake-up from Complete(): nothing is left.
                        if (Volatile.Read(ref _completed) == 1) return false;
                        continue;
                    }
                    if (!envelope.IsControl) _space.Release();
                    if (envelope.IsDropNotice)
                    {
                        Volatile.Write(ref _dropNoticeQueued, 0);
                        var dropped = Interlocked.Exchange(ref _droppedPending, 0);
                        if (dropped == 0) continue;
                        envelope.Json = JsonSerializer.Serialize(new { dropped, totalDropped = DroppedCount }, ControlJson);
                    }
                    item = envelope;
                    return true;
                }
            }
            catch (OperationCanceledException) { return false; }
            catch (ObjectDisposedException) { return false; }
        }

        private void Complete()
        {
            if (Interlocked.Exchange(ref _completed, 1) == 1) return;
            _items.Release();
        }

        // ---- connection ----------------------------------------------------------------------

        public void On(string method)
        {
            lock (_gate)
            {
                if (_handlers.Contains(method)) return;
                _handlers.Add(method);
                _link?.On(method, json => Enqueue(new PayloadEnvelope { Method = method, Json = json }));
            }
        }

        private void AttachHandlers(IHubLink link)
        {
            string[] handlers;
            lock (_gate) handlers = _handlers.ToArray();
            foreach (var method in handlers)
            {
                var name = method;
                link.On(name, json => Enqueue(new PayloadEnvelope { Method = name, Json = json }));
            }
            link.Closed += error => OnClosed(link, error);
        }

        public async Task StartAsync(string initialToken)
        {
            var link = _linkFactory(initialToken);
            AttachHandlers(link);
            try { await link.StartAsync(_cts.Token).ConfigureAwait(false); }
            catch (Exception)
            {
                try { await link.DisposeAsync().ConfigureAwait(false); } catch (Exception) { }
                throw;
            }
            Publish(link);
        }

        // Makes a started link the current one and wakes the streams waiting for it.
        private void Publish(IHubLink link)
        {
            TaskCompletionSource<bool> signal;
            lock (_gate)
            {
                _link = link;
                _generation++;
                signal = _generationChanged;
                _generationChanged = NewSignal();
                Volatile.Write(ref _reconnecting, 0);
            }
            signal.TrySetResult(true);
            // The link may have dropped between its start and this publication.
            if (!link.IsConnected) _ = OnClosed(link, null);
        }

        private Task OnClosed(IHubLink link, Exception error)
        {
            if (_cts.IsCancellationRequested) return Task.CompletedTask;
            lock (_gate)
            {
                if (!ReferenceEquals(_link, link)) return Task.CompletedTask;
                _link = null;
            }
            if (!_options.Reconnect)
            {
                if (error != null) RecordFault(error, "connection closed");
                else EnqueueControl("Closed", new { reason = "The server closed the connection.", reconnect = false });
                Complete();
                WakeWaiters();
                return Task.CompletedTask;
            }
            if (Interlocked.CompareExchange(ref _reconnecting, 1, 0) == 0)
                _reconnectTask = Task.Run(() => ReconnectLoopAsync(link, error));
            return Task.CompletedTask;
        }

        private void WakeWaiters()
        {
            TaskCompletionSource<bool> signal;
            lock (_gate) { signal = _generationChanged; _generationChanged = NewSignal(); }
            signal.TrySetResult(true);
        }

        private async Task ReconnectLoopAsync(IHubLink dead, Exception lastError)
        {
            try { await dead.DisposeAsync().ConfigureAwait(false); } catch (Exception) { }
            var ct = _cts.Token;
            for (var attempt = 1; !ct.IsCancellationRequested; attempt++)
            {
                var delay = _options.Backoff[Math.Min(attempt - 1, _options.Backoff.Length - 1)];
                EnqueueControl("Reconnecting", new { attempt, delayMilliseconds = (long)delay.TotalMilliseconds, error = lastError?.Message });
                IHubLink link = null;
                try
                {
                    if (delay > TimeSpan.Zero) await Task.Delay(delay, ct).ConfigureAwait(false);
                    var token = await _tokenProvider(ct).ConfigureAwait(false);
                    link = _linkFactory(token);
                    AttachHandlers(link);
                    await link.StartAsync(ct).ConfigureAwait(false);
                    await ReplaySubscriptionsAsync(link, ct).ConfigureAwait(false);
                    Publish(link);
                    EnqueueControl("Reconnected", new { attempt, generation = Generation });
                    return;
                }
                catch (OperationCanceledException) when (ct.IsCancellationRequested) { return; }
                catch (Exception error)
                {
                    lastError = error;
                    if (link != null) { try { await link.DisposeAsync().ConfigureAwait(false); } catch (Exception) { } }
                }
            }
        }

        private async Task ReplaySubscriptionsAsync(IHubLink link, CancellationToken ct)
        {
            SubscriptionRecord[] records;
            lock (_gate) records = _subscriptions.ToArray();
            foreach (var record in records)
            {
                try { await link.InvokeAsync(record.Method, record.Args, ct).ConfigureAwait(false); }
                catch (HubException error)
                {
                    // The server refused this one (for example a symbol that no longer exists); the
                    // connection is fine, so the rest is replayed and the caller is told.
                    EnqueueControl("ResubscribeFailed", new { method = record.Method, arguments = record.Args, error = error.Message });
                }
            }
        }

        // ---- subscriptions -------------------------------------------------------------------

        private IHubLink RequireLink()
        {
            lock (_gate)
            {
                if (_link == null) throw new InvalidOperationException(_options.Reconnect && _stopped == 0
                    ? "The connection is reconnecting; try again after the Reconnected item."
                    : "The connection is closed.");
                return _link;
            }
        }

        public Task InvokeAsync(string method, params object[] args) => RequireLink().InvokeAsync(method, args, _cts.Token);

        // Invokes a subscribe method and remembers it, so every reconnect repeats it.
        public async Task SubscribeAsync(string key, string method, params object[] args)
        {
            var link = RequireLink();
            await link.InvokeAsync(method, args, _cts.Token).ConfigureAwait(false);
            lock (_gate)
            {
                _subscriptions.RemoveAll(s => s.Key == key);
                _subscriptions.Add(new SubscriptionRecord { Key = key, Method = method, Args = args });
            }
        }

        // Invokes the matching unsubscribe method and forgets the record. The record is dropped
        // first: a reconnect during the call must not bring the subscription back.
        public async Task UnsubscribeAsync(string key, string method, params object[] args)
        {
            lock (_gate) _subscriptions.RemoveAll(s => s.Key == key);
            await RequireLink().InvokeAsync(method, args, _cts.Token).ConfigureAwait(false);
        }

        public string[] SubscriptionKeys { get { lock (_gate) return _subscriptions.ConvertAll(s => s.Key).ToArray(); } }

        // ---- streams -------------------------------------------------------------------------

        public void StartStream(string method, params object[] args)
        {
            lock (_gate)
            {
                // One pump per stream method and arguments; a second request for the same stream is a no-op.
                var key = method + "|" + JsonSerializer.Serialize(args);
                if (!_streamKeys.Add(key)) return;
            }
            _streamTasks.Add(Task.Run(() => RunStreamAsync(method, args)));
        }

        private async Task<(IHubLink link, int generation)> WaitForLinkAsync(int minGeneration, TimeSpan? timeout)
        {
            var deadline = timeout.HasValue ? DateTime.UtcNow + timeout.Value : DateTime.MaxValue;
            while (true)
            {
                Task signal;
                lock (_gate)
                {
                    if (_link != null && _generation >= minGeneration) return (_link, _generation);
                    signal = _generationChanged.Task;
                }
                _cts.Token.ThrowIfCancellationRequested();
                if (Volatile.Read(ref _completed) == 1) throw new OperationCanceledException();
                if (timeout.HasValue)
                {
                    var left = deadline - DateTime.UtcNow;
                    if (left <= TimeSpan.Zero || await Task.WhenAny(signal, Task.Delay(left, _cts.Token)).ConfigureAwait(false) != signal)
                        return (null, 0);
                }
                else
                {
                    await signal.WaitAsync(_cts.Token).ConfigureAwait(false);
                }
            }
        }

        private async Task RunStreamAsync(string method, object[] args)
        {
            var minGeneration = 1;
            try
            {
                while (!_cts.IsCancellationRequested)
                {
                    var (link, generation) = await WaitForLinkAsync(minGeneration, null).ConfigureAwait(false);
                    try
                    {
                        await foreach (var json in link.StreamAsync(method, args, _cts.Token).ConfigureAwait(false))
                            Enqueue(new PayloadEnvelope { Method = method, Json = json });
                        // The server completed the stream. If the link is gone, that was the drop.
                        if (_options.Reconnect && !link.IsConnected && !_cts.IsCancellationRequested) { minGeneration = generation + 1; continue; }
                        return;
                    }
                    catch (OperationCanceledException) when (_cts.IsCancellationRequested) { return; }
                    catch (HubException error) { RecordFault(error, "stream " + method); return; }
                    catch (Exception error)
                    {
                        if (!_options.Reconnect) { RecordFault(error, "stream " + method); return; }
                        // A dropped connection ends its streams with an error before Closed is raised;
                        // wait for the next generation, and fail only if this link is still the live one.
                        var next = await WaitForLinkAsync(generation + 1, TimeSpan.FromSeconds(10)).ConfigureAwait(false);
                        if (next.link == null && link.IsConnected) { RecordFault(error, "stream " + method); return; }
                        minGeneration = generation + 1;
                    }
                }
            }
            catch (OperationCanceledException) { }
            catch (Exception error) { RecordFault(error, "stream " + method); }
        }

        // ---- faults and shutdown -------------------------------------------------------------

        private void RecordFault(Exception error, string source)
        {
            if (error == null || _cts.IsCancellationRequested) return;
            Interlocked.CompareExchange(ref _fault, new InvalidOperationException(source + ": " + error.Message, error), null);
            EnqueueControl(new PayloadEnvelope { Method = "__connectionFault", Json = "{}", Error = Fault });
        }

        public Task StopAsync() => StopAsync(30000);

        public async Task StopAsync(int timeoutMilliseconds)
        {
            if (Interlocked.Exchange(ref _stopped, 1) == 1) return;
            _cts.Cancel();
            Exception failure = null;
            IHubLink link;
            lock (_gate) { link = _link; _link = null; }
            var timeout = TimeSpan.FromMilliseconds(timeoutMilliseconds);
            if (link != null)
            {
                try { await link.StopAsync(CancellationToken.None).WaitAsync(timeout).ConfigureAwait(false); }
                catch (Exception error) { failure = error; RecordFault(error, "connection stop"); }
            }
            try { await Task.WhenAll(_streamTasks).WaitAsync(timeout).ConfigureAwait(false); }
            catch (Exception error) { failure ??= error; }
            try { await _reconnectTask.WaitAsync(timeout).ConfigureAwait(false); }
            catch (Exception error) { failure ??= error; }
            if (link != null)
            {
                try { await link.DisposeAsync().AsTask().WaitAsync(timeout).ConfigureAwait(false); }
                catch (Exception error) { failure ??= error; }
            }
            WakeWaiters();
            Complete();
            if (failure != null) throw failure;
        }

        public void Dispose()
        {
            if (Interlocked.Exchange(ref _disposed, 1) == 1) return;
            _cts.Cancel();
            Complete();
            try { Owned?.Dispose(); } catch (Exception) { }
        }

        private sealed class SubscriptionRecord
        {
            public string Key;
            public string Method;
            public object[] Args;
        }
    }

    public sealed class PayloadEnvelope
    {
        public string Method { get; set; } = "";
        public string Json { get; set; } = "{}";
        public Exception Error { get; set; }
        internal bool IsControl;
        internal bool IsDropNotice;
    }
}
