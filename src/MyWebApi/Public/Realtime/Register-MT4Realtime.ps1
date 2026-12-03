function Register-MT4Realtime {
    <#
    .SYNOPSIS
        Subscribes an MT4 real-time connection to one or more event categories.
    .DESCRIPTION
        Ticks use a per-symbol callback subscription: every symbol is subscribed on the hub and
        arrives as an OnTick event from Receive-MT4Realtime. TicksBatch subscribes the same way
        but the server accumulates ticks and pushes them as one OnTicksBatch payload per symbol;
        a batched symbol receives no per-tick OnTick. Trades, Users, Symbols and MarginCall are
        single server streams started once for the connection. There are two ways to receive the same kind of data. A push subscription (Ticks, TicksBatch,
        AllTicks, TicksOHLC, MarginUpdates, OnlineUpdates, SymbolsPush) asks the hub to send events,
        and they arrive from Receive-MT4Realtime as OnTick, OnTicksBatch, OnTicks, OnTicksOHLC,
        OnMarginUpdate, OnOnlineUpdate and OnSymbolUpdate; Unregister-MT4Realtime stops it. A stream
        (TicksStream, AllTicksStream, Trades, Users, Symbols, MarginCall) opens one long-lived
        server stream whose items arrive under the stream's own name (StreamTicks, StreamAllTicks,
        StreamTrades, StreamUserUpdates, StreamSymbolUpdates, StreamMarginCallUpdates) and which
        lasts until the connection is closed. Symbols (stream) and SymbolsPush (push) carry the
        same symbol changes; use either. AllTicks needs no symbol. TicksOHLC delivers candles of
        the chosen period for every symbol that ticked. TicksStream takes the given symbols, or
        every symbol when -Symbol is omitted. Every subscription is remembered and repeated after an automatic reconnect;
        streams are re-opened.
    .PARAMETER Connection
        Connection object returned by Connect-MT4Realtime.
    .PARAMETER Category
        Event categories to subscribe to: Ticks, TicksBatch, AllTicks, TicksOHLC, MarginUpdates,
        OnlineUpdates, SymbolsPush (callback subscriptions) or TicksStream, AllTicksStream, Trades,
        Users, Symbols, MarginCall (server streams).
    .PARAMETER Symbol
        Symbol or symbols to receive ticks for. Required when Category includes Ticks or TicksBatch;
        optional for TicksStream.
    .PARAMETER PeriodSeconds
        Candle length in seconds (1-60). Defaults to 60; applies to TicksOHLC only. Registering
        TicksOHLC again with another period replaces the previous one.
    .PARAMETER IntervalMs
        Longest wait of a tick for its batch, in milliseconds (20-60000). Defaults to 200;
        applies to TicksBatch only.
    .PARAMETER MaxBatchSize
        Maximum ticks in one OnTicksBatch payload (1-10000). Defaults to 200; applies to
        TicksBatch only.
    .PARAMETER TimeoutSeconds
        How long to wait for the hub to confirm a tick subscription, in seconds (1-3600).
        Defaults to the session's RealtimeTimeoutSeconds, or 30.
    .EXAMPLE
        Register-MT4Realtime -Connection $rt -Category Ticks -Symbol EURUSD
    .EXAMPLE
        Register-MT4Realtime -Connection $rt -Category Trades, Users, Symbols, MarginCall
    .EXAMPLE
        Register-MT4Realtime -Connection $rt -Category AllTicks, MarginUpdates, OnlineUpdates
    .EXAMPLE
        Register-MT4Realtime -Connection $rt -Category TicksOHLC -PeriodSeconds 10
    .EXAMPLE
        Register-MT4Realtime -Connection $rt -Category TicksBatch -Symbol EURUSD -IntervalMs 500 -MaxBatchSize 100
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][pscustomobject] $Connection,
        [Parameter(Mandatory)][ValidateSet('Ticks','TicksBatch','AllTicks','TicksOHLC','MarginUpdates','OnlineUpdates','SymbolsPush','TicksStream','AllTicksStream','Trades','Users','Symbols','MarginCall')][string[]] $Category,
        [string[]] $Symbol,
        [ValidateRange(20, 60000)][int] $IntervalMs = 200,
        [ValidateRange(1, 10000)][int] $MaxBatchSize = 200,
        [ValidateRange(1, 60)][int] $PeriodSeconds = 60,
        [ValidateRange(1, 3600)][int] $TimeoutSeconds
    )
    Invoke-MyWebApiRealtimeRegistration -Hub 'mt4' -Connection $Connection -Action Register -Category $Category `
        -Symbol $Symbol -IntervalMs $IntervalMs -MaxBatchSize $MaxBatchSize -PeriodSeconds $PeriodSeconds `
        -TimeoutSeconds $(if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) { $TimeoutSeconds } else { 0 })
}
