function Unregister-MT5Realtime {
    <#
    .SYNOPSIS
        Stops tick subscriptions of one or more symbols on an MT5 real-time connection.
    .DESCRIPTION
        Removes per-symbol subscriptions made with Register-MT5Realtime. Category Ticks removes
        the per-tick subscription (UnsubscribeFromTicks), TicksBatch the batched one
        (UnsubscribeFromTicksBatch); the server keeps the two models apart, so both can be
        removed for the same symbol. Events of the removed subscription are no longer pushed;
        payloads already queued are still returned by Receive-MT5Realtime. The removed subscription is
        no longer repeated after a reconnect. The connection itself stays open.
    .PARAMETER Connection
        Connection object returned by Connect-MT5Realtime.
    .PARAMETER Category
        Subscription to remove: Ticks or TicksBatch (per symbol), or AllTicks, Users, Deals, Orders,
        Positions or Symbols (for the whole connection). Defaults to Ticks.
    .PARAMETER Symbol
        Symbol or symbols whose tick subscription is removed. Required for Ticks and TicksBatch.
    .PARAMETER TimeoutSeconds
        How long to wait for the hub to confirm the removal, in seconds (1-3600).
        Defaults to the session's RealtimeTimeoutSeconds, or 30.
    .EXAMPLE
        Unregister-MT5Realtime -Connection $rt -Symbol EURUSD
    .EXAMPLE
        Unregister-MT5Realtime -Connection $rt -Category Orders, Positions
    .EXAMPLE
        Unregister-MT5Realtime -Connection $rt -Category TicksBatch -Symbol EURUSD
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][pscustomobject] $Connection,
        [ValidateSet('Ticks','TicksBatch','AllTicks','Users','Deals','Orders','Positions','Symbols')][string[]] $Category = 'Ticks',
        [string[]] $Symbol,
        [ValidateRange(1, 3600)][int] $TimeoutSeconds
    )
    Invoke-MyWebApiRealtimeRegistration -Hub 'mt5' -Connection $Connection -Action Unregister -Category $Category `
        -Symbol $Symbol -TimeoutSeconds $(if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) { $TimeoutSeconds } else { 0 })
}
