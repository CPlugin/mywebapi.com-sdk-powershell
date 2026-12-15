function Receive-MT5Realtime {
    <#
    .SYNOPSIS
        Streams real-time payloads from an MT5 connection to the pipeline.
    .DESCRIPTION
        Returns payloads as objects with Method and Payload properties until the connection
        stops or no payload arrives within TimeoutSeconds. Tick subscriptions made with
        Register-MT5Realtime -Category Ticks arrive as Method OnTick with a payload of symbol,
        bid, ask, last, lastTime, volumeExt and flags; batched subscriptions (-Category
        TicksBatch) arrive as Method OnTicksBatch with a payload of symbol and ticks, each tick
        carrying the same fields. The connection state arrives as Method OnMT5ConnectionStatus;
        margin-call updates keep their own method name. The ticks of Register-MT5Realtime
        -Category AllTicks arrive as OnTick. The MT5 events Register-MT5Realtime
        -Category Users, Deals, Orders, Positions and Symbols subscribe to arrive as OnUser, OnDeal,
        OnDealClean, OnOrder, OnOrderClean, OnOrderSync, OnPosition, OnPositionClean,
        OnPositionSync, OnSymbol and OnSymbolSync; the Clean events say a login's cached records
        were dropped, the Sync events say the server finished pushing a full snapshot. A payload is
        the trade server's record in full, in its own casing and JSON form: the account record of
        OnUser carries its credentials (phonePassword, otpSecret), and the symbol record of OnSymbol
        carries its session calendar as sessionQuote and sessionTrade, each a list of weekdays and
        each weekday a list of open/close windows. The kind of OnUser, OnDeal, OnOrder, OnPosition and
        OnSymbol is returned by name (the server may send numbers; both are accepted); an unknown
        value is returned as it arrived.
        Status items: besides the hub's own events the output carries Reconnecting (payload
        attempt, delayMilliseconds, error), Reconnected (attempt, generation), ResubscribeFailed
        (method, arguments, error: the server refused one repeated subscription), ItemsDropped
        (dropped, totalDropped: items lost because the reader was too slow; a warning is also
        written) and Closed (the connection ended for good). Events that happen while the
        connection is down are not replayed by the server: after Reconnected, reconcile with the
        REST reads (open trades, users, symbols) before trusting the stream.
    .PARAMETER Connection
        Connection object returned by Connect-MT5Realtime.
    .PARAMETER TimeoutSeconds
        How long to wait for the next payload before the cmdlet returns, in seconds (1-3600).
        It is not a total duration: while payloads keep arriving the cmdlet keeps returning them.
    .EXAMPLE
        Receive-MT5Realtime -Connection $rt -TimeoutSeconds 10 |
            Where-Object Method -eq 'OnTick' |
            ForEach-Object { '{0}  bid={1} ask={2}' -f $_.Payload.symbol, $_.Payload.bid, $_.Payload.ask }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][pscustomobject] $Connection,
        [ValidateRange(1, 3600)][int] $TimeoutSeconds = 30
    )
    Receive-MyWebApiRealtimeItem -Connection $Connection -TimeoutSeconds $TimeoutSeconds
}
