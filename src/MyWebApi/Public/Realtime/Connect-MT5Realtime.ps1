function Connect-MT5Realtime {
    <#
    .SYNOPSIS
        Opens a real-time streaming connection to the MT5 hub.
    .DESCRIPTION
        Opens a SignalR connection to /hubs/mt5/v2 for one trade platform and registers the
        handlers of every event the hub pushes, so subscriptions made with Register-MT5Realtime
        are delivered by Receive-MT5Realtime (-Category Ticks as OnTick, TicksBatch as
        OnTicksBatch, Users as OnUser, Deals as OnDeal and OnDealClean, Orders as OnOrder,
        OnOrderClean and OnOrderSync, Positions as OnPosition, OnPositionClean and
        OnPositionSync, Symbols as OnSymbol and OnSymbolSync). The hub pushes its current connection state right after
        the handshake as OnMT5ConnectionStatus and repeats it on every later change. The trade
        platform is bound at connect time; call this cmdlet again after a disconnect to obtain
        a fresh token.
    .PARAMETER TradePlatform
        Trade platform id (GUID). Defaults to -DefaultTradePlatform of the session.
    .PARAMETER NoReconnect
        Turns the automatic reconnect off. By default a lost connection is re-opened with a fresh
        token (after 0 s, 2 s, 10 s, 30 s, then every 30 s until Disconnect-MT5Realtime), the
        subscriptions made with Register-MT5Realtime are repeated and the streams are re-opened.
        With -NoReconnect a lost connection ends Receive-MT5Realtime (with an error when the
        connection failed) and must be opened again. Events that happen while the connection is
        down are not replayed by the server: reconcile with the REST reads after a Reconnected item.
    .PARAMETER Session
        Session returned by Connect-MyWebApi. Omit only when using the default session.
    .EXAMPLE
        $rt = Connect-MT5Realtime -Session $session -TradePlatform $tp
    #>
    [CmdletBinding()]
    param(
        [Parameter()][string] $TradePlatform,
        [Parameter()][object] $Session,
        [Parameter()][switch] $NoReconnect
    )
    Open-MyWebApiRealtimeConnection -Hub 'mt5' -TradePlatform $TradePlatform -Connection $Session -NoReconnect:$NoReconnect
}
