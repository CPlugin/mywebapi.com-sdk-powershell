function Register-MT5Realtime {
    <#
    .SYNOPSIS
        Subscribes an MT5 real-time connection to one or more event categories.
    .DESCRIPTION
        Ticks use a per-symbol callback subscription: every symbol is subscribed on the hub and
        arrives as an OnTick event from Receive-MT5Realtime. TicksBatch subscribes the same way
        but the server accumulates ticks and pushes them as one OnTicksBatch payload per symbol;
        a batched symbol receives no per-tick OnTick. Margin calls are a single server stream,
        started once for the connection. AllTicks needs no symbol: the ticks of every symbol of the
        platform arrive as OnTick. TicksStream is not a push subscription but one long-lived server stream of
        ticks (for the given symbols, or for every symbol when -Symbol is omitted); its items arrive
        as StreamTicks and it lasts until the connection is closed, whereas AllTicks, Deals and the
        other push categories send OnTick, OnDeal and so on until Unregister-MT5Realtime stops them. Users, Deals, Orders, Positions and Symbols subscribe to the
        hub's push events (OnUser, OnDeal, OnOrder, OnPosition, OnSymbol and their Clean and Sync
        companions). Every subscription is remembered and repeated after an automatic reconnect;
        streams are re-opened.
    .PARAMETER Connection
        Connection object returned by Connect-MT5Realtime.
    .PARAMETER Category
        Event categories to subscribe to: Ticks, TicksBatch, AllTicks, TicksStream, MarginCall,
        Users, Deals, Orders, Positions or Symbols.
    .PARAMETER Symbol
        Symbol or symbols to receive ticks for. Required when Category includes Ticks or TicksBatch;
        optional for TicksStream.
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
        Register-MT5Realtime -Connection $rt -Category Ticks -Symbol EURUSD
    .EXAMPLE
        Register-MT5Realtime -Connection $rt -Category Ticks, MarginCall -Symbol EURUSD, XAUUSD
    .EXAMPLE
        Register-MT5Realtime -Connection $rt -Category Users, Deals, Orders, Positions, Symbols
    .EXAMPLE
        Register-MT5Realtime -Connection $rt -Category TicksBatch -Symbol EURUSD -IntervalMs 500 -MaxBatchSize 100
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][pscustomobject] $Connection,
        [Parameter(Mandatory)][ValidateSet('Ticks','TicksBatch','MarginCall','AllTicks','TicksStream','Users','Deals','Orders','Positions','Symbols')][string[]] $Category,
        [string[]] $Symbol,
        [ValidateRange(20, 60000)][int] $IntervalMs = 200,
        [ValidateRange(1, 10000)][int] $MaxBatchSize = 200,
        [ValidateRange(1, 3600)][int] $TimeoutSeconds
    )
    Invoke-MyWebApiRealtimeRegistration -Hub 'mt5' -Connection $Connection -Action Register -Category $Category `
        -Symbol $Symbol -IntervalMs $IntervalMs -MaxBatchSize $MaxBatchSize `
        -TimeoutSeconds $(if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) { $TimeoutSeconds } else { 0 })
}
