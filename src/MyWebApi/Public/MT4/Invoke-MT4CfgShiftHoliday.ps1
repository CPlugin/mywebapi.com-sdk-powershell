function Invoke-MT4CfgShiftHoliday {
    <#
    .SYNOPSIS
        Reorder holiday entry
    .PARAMETER Body
        Request body, sent as JSON.
        Pass any value that ConvertTo-Json can serialize (a hashtable or [pscustomobject] for an object).
    .PARAMETER Mt4TextEncoding
        Text encoding of the 8-bit strings this call reads and writes, for example windows-1251 or utf-8, sent as the X-MT4-Text-Encoding header.
        Overrides the session default set with Connect-MyWebApi -Mt4TextEncoding. Omitted everywhere, the trade platform connection's configured encoding is used.
        The choice applies to this call only, in both directions (answer and request strings). The name is not checked by the module: an empty or unsupported name (UTF-16 and UTF-32 included) is refused by the server with the Validation error, and nothing falls back to another encoding.
        The header is part of the Idempotency-Key fingerprint: the same -IdempotencyKey with another encoding is refused as a Conflict.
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
        [Parameter()][int] $Shift,
        [Parameter()][object] $Body,
        [Parameter()][Nullable[guid]] $CacheId,
        [Parameter()][int] $CacheTimeout,
        [Parameter()][string] $IdempotencyKey,
        [Parameter()][ValidateRange(1, 300)][double] $RequestTimeout,
        [Parameter()][string] $Mt4TextEncoding
    )
    if (-not $PSCmdlet.ShouldProcess('MT4/CfgShiftHoliday')) { return }
    $q = @{}
    if ($PSBoundParameters.ContainsKey('Year')) { $q['year'] = $Year }
    if ($PSBoundParameters.ContainsKey('Month')) { $q['month'] = $Month }
    if ($PSBoundParameters.ContainsKey('Day')) { $q['day'] = $Day }
    if ($PSBoundParameters.ContainsKey('From')) { $q['from'] = $From }
    if ($PSBoundParameters.ContainsKey('Symbol')) { $q['symbol'] = $Symbol }
    if ($PSBoundParameters.ContainsKey('Shift')) { $q['shift'] = $Shift }
    $reqArgs = @{ Method = 'Post'; Path = "/api/v2/MT4/{tradePlatform}/CfgShiftHoliday"; TradePlatform = $TradePlatform; Query = $q; Body = $Body; DefaultRequestTimeout = 15 }
    if ($PSBoundParameters.ContainsKey('CacheId')) { $reqArgs.CacheId = $CacheId }
    if ($PSBoundParameters.ContainsKey('CacheTimeout')) { $reqArgs.CacheTimeout = $CacheTimeout }
    if ($PSBoundParameters.ContainsKey('IdempotencyKey')) { $reqArgs.IdempotencyKey = $IdempotencyKey }
    if ($PSBoundParameters.ContainsKey('RequestTimeout')) { $reqArgs.RequestTimeout = $RequestTimeout }
    $reqArgs.AcceptsMt4TextEncoding = $true
    if ($PSBoundParameters.ContainsKey('Mt4TextEncoding')) { $reqArgs.Mt4TextEncoding = $Mt4TextEncoding }
    Invoke-MyWebApiRequest -Connection $Connection @reqArgs
}
