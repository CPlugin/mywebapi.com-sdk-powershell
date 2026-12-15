function Invoke-MT4CfgUpdateHoliday {
    <#
    .SYNOPSIS
        Update holiday entry
    .PARAMETER Body
        Replacement contents for the matched row
        Pass any value that ConvertTo-Json can serialize (a hashtable or [pscustomobject] for an object).
    .PARAMETER RequestTimeout
        How long the server waits for the trading platform, in seconds (1-300).
        Default for this operation: 15 s (change).
        Overrides the session default set with Connect-MyWebApi -RequestTimeout.
        When the platform does not answer in time the error code is OutcomeUnknown for X-Request-Outcome: unknown (the change may still be applied: check the result or repeat with the same -IdempotencyKey instead of repeating blindly) and Timeout for X-Request-Outcome: not-started (the request never reached the platform, nothing was changed and it is safe to repeat).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter()][object] $Connection,
        [Parameter()][string] $TradePlatform,
        [Parameter()][int] $Year,
        [Parameter()][int] $Month,
        [Parameter()][int] $Day,
        [Parameter()][int] $From,
        [Parameter()][string] $Symbol,
        [Parameter()][object] $Body,
        [Parameter()][Nullable[guid]] $CacheId,
        [Parameter()][int] $CacheTimeout,
        [Parameter()][string] $IdempotencyKey,
        [Parameter()][ValidateRange(1, 300)][double] $RequestTimeout
    )
    if (-not $PSCmdlet.ShouldProcess('MT4/CfgUpdateHoliday')) { return }
    $q = @{}
    if ($PSBoundParameters.ContainsKey('Year')) { $q['year'] = $Year }
    if ($PSBoundParameters.ContainsKey('Month')) { $q['month'] = $Month }
    if ($PSBoundParameters.ContainsKey('Day')) { $q['day'] = $Day }
    if ($PSBoundParameters.ContainsKey('From')) { $q['from'] = $From }
    if ($PSBoundParameters.ContainsKey('Symbol')) { $q['symbol'] = $Symbol }
    $reqArgs = @{ Method = 'Post'; Path = "/api/v2/MT4/{tradePlatform}/CfgUpdateHoliday"; TradePlatform = $TradePlatform; Query = $q; Body = $Body; DefaultRequestTimeout = 15 }
    if ($PSBoundParameters.ContainsKey('CacheId')) { $reqArgs.CacheId = $CacheId }
    if ($PSBoundParameters.ContainsKey('CacheTimeout')) { $reqArgs.CacheTimeout = $CacheTimeout }
    if ($PSBoundParameters.ContainsKey('IdempotencyKey')) { $reqArgs.IdempotencyKey = $IdempotencyKey }
    if ($PSBoundParameters.ContainsKey('RequestTimeout')) { $reqArgs.RequestTimeout = $RequestTimeout }
    Invoke-MyWebApiRequest -Connection $Connection @reqArgs
}
