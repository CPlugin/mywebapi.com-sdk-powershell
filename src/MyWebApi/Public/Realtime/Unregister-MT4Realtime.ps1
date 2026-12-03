function Unregister-MT4Realtime {
    <#
    .SYNOPSIS
        Stops tick subscriptions of one or more symbols on an MT4 real-time connection.
    .DESCRIPTION
        Removes subscriptions made with Register-MT4Realtime. AllTicks, TicksOHLC, MarginUpdates,
        OnlineUpdates and SymbolsPush apply to the whole connection and take no symbol.
        Per-symbol subscriptions: Category Ticks removes
        the per-tick subscription (UnsubscribeFromTicks), TicksBatch the batched one
        (UnsubscribeFromTicksBatch); the server keeps the two models apart, so both can be
        removed for the same symbol. Events of the removed subscription are no longer pushed;
        payloads already queued are still returned by Receive-MT4Realtime. The removed subscription is
        no longer repeated after a reconnect. The connection itself stays open.
    .PARAMETER Connection
        Connection object returned by Connect-MT4Realtime.
    .PARAMETER Category
        Subscription to remove: Ticks or TicksBatch (per symbol), or AllTicks, TicksOHLC,
        MarginUpdates, OnlineUpdates or SymbolsPush (for the whole connection). Defaults to Ticks.
    .PARAMETER Symbol
        Symbol or symbols whose subscription is removed. Required for Ticks and TicksBatch.
    .PARAMETER TimeoutSeconds
        How long to wait for the hub to confirm the removal, in seconds (1-3600).
        Defaults to the session's RealtimeTimeoutSeconds, or 30.
    .EXAMPLE
        Unregister-MT4Realtime -Connection $rt -Symbol EURUSD
    .EXAMPLE
        Unregister-MT4Realtime -Connection $rt -Category TicksBatch -Symbol EURUSD
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][pscustomobject] $Connection,
        [ValidateSet('Ticks','TicksBatch','AllTicks','TicksOHLC','MarginUpdates','OnlineUpdates','SymbolsPush')][string[]] $Category = 'Ticks',
        [string[]] $Symbol,
        [ValidateRange(1, 3600)][int] $TimeoutSeconds
    )
    Invoke-MyWebApiRealtimeRegistration -Hub 'mt4' -Connection $Connection -Action Unregister -Category $Category `
        -Symbol $Symbol -TimeoutSeconds $(if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) { $TimeoutSeconds } else { 0 })
}
