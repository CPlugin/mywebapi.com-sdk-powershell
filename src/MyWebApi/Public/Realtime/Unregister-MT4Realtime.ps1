function Unregister-MT4Realtime {
    <#
    .SYNOPSIS
        Stops tick subscriptions of one or more symbols on an MT4 real-time connection.
    .DESCRIPTION
        Removes per-symbol subscriptions made with Register-MT4Realtime. Category Ticks removes
        the per-tick subscription (UnsubscribeFromTicks), TicksBatch the batched one
        (UnsubscribeFromTicksBatch); the server keeps the two models apart, so both can be
        removed for the same symbol. Events of the removed subscription are no longer pushed;
        payloads already queued are still returned by Receive-MT4Realtime. The removed subscription is
        no longer repeated after a reconnect. The connection itself stays open.
    .PARAMETER Connection
        Connection object returned by Connect-MT4Realtime.
    .PARAMETER Category
        Subscription model to remove: Ticks or TicksBatch. Defaults to Ticks.
    .PARAMETER Symbol
        Symbol or symbols whose subscription is removed.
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
        [ValidateSet('Ticks','TicksBatch')][string[]] $Category = 'Ticks',
        [Parameter(Mandatory)][string[]] $Symbol,
        [ValidateRange(1, 3600)][int] $TimeoutSeconds
    )
    Invoke-MyWebApiRealtimeRegistration -Hub 'mt4' -Connection $Connection -Action Unregister -Category $Category `
        -Symbol $Symbol -TimeoutSeconds $(if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) { $TimeoutSeconds } else { 0 })
}
