function Connect-MT4Realtime {
    <#
    .SYNOPSIS
        Opens a real-time streaming connection to the MT4 hub.
    .DESCRIPTION
        Opens a SignalR connection to /hubs/mt4/v2 for one trade platform and registers the
        handlers of every event the hub pushes, so subscriptions made with Register-MT4Realtime
        are delivered by Receive-MT4Realtime (-Category Ticks as OnTick, TicksBatch as
        OnTicksBatch). The hub pushes its current
        connection state right after the handshake as OnMT4ConnectionStatus and repeats it on
        every later change. The trade platform is bound at connect time; call this cmdlet again
        after a disconnect to obtain a fresh token.
    .PARAMETER TradePlatform
        Trade platform id (GUID). Defaults to -DefaultTradePlatform of the session.
    .PARAMETER NoReconnect
        Turns the automatic reconnect off. By default a lost connection is re-opened with a fresh
        token (after 0 s, 2 s, 10 s, 30 s, then every 30 s until Disconnect-MT4Realtime), the
        subscriptions made with Register-MT4Realtime are repeated and the streams are re-opened.
        With -NoReconnect a lost connection ends Receive-MT4Realtime (with an error when the
        connection failed) and must be opened again. Events that happen while the connection is
        down are not replayed by the server: reconcile with the REST reads after a Reconnected item.
    .PARAMETER Session
        Session returned by Connect-MyWebApi. Omit only when using the default session.
    .EXAMPLE
        $rt = Connect-MT4Realtime -Session $session -TradePlatform $tp
    #>
    [CmdletBinding()]
    param(
        [Parameter()][string] $TradePlatform,
        [Parameter()][object] $Session,
        [Parameter()][switch] $NoReconnect
    )
    Open-MyWebApiRealtimeConnection -Hub 'mt4' -TradePlatform $TradePlatform -Connection $Session -NoReconnect:$NoReconnect
}
