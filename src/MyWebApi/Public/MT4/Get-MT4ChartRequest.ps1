function Get-MT4ChartRequest {
    <#
    .SYNOPSIS
        Get chart bars
    .PARAMETER Mt4TextEncoding
        Text encoding of the 8-bit strings this call reads and writes, for example windows-1251 or utf-8, sent as the X-MT4-Text-Encoding header.
        Overrides the session default set with Connect-MyWebApi -Mt4TextEncoding. Omitted everywhere, the trade platform connection's configured encoding is used.
        The choice applies to this call only, in both directions (answer and request strings). The name is not checked by the module: an empty or unsupported name (UTF-16 and UTF-32 included) is refused by the server with the Validation error, and nothing falls back to another encoding.
        The header is part of the Idempotency-Key fingerprint: the same -IdempotencyKey with another encoding is refused as a Conflict.
    .PARAMETER RequestTimeout
        How long the server waits for the trading platform, in seconds (1-300).
        Default for this operation: 30 s (history or report).
        Overrides the session default set with Connect-MyWebApi -RequestTimeout.
        When the platform does not answer in time the error code is Timeout: nothing was changed and the request is safe to repeat.
    #>
    [CmdletBinding()]
    param(
        [Parameter()][object] $Connection,
        [Parameter()][string] $TradePlatform,
        [Parameter(Mandatory)][string] $Symbol,
        [Parameter()][string] $Period,
        [Parameter()][string] $Start,
        [Parameter()][string] $End,
        [Parameter()][string] $Mode,
        [Parameter()][Nullable[guid]] $CacheId,
        [Parameter()][int] $CacheTimeout,
        [Parameter()][string] $IdempotencyKey,
        [Parameter()][ValidateRange(1, 300)][double] $RequestTimeout,
        [Parameter()][string] $Mt4TextEncoding
    )
    $q = @{}
    if ($PSBoundParameters.ContainsKey('Period')) { $q['period'] = $Period }
    if ($PSBoundParameters.ContainsKey('Start')) { $q['start'] = $Start }
    if ($PSBoundParameters.ContainsKey('End')) { $q['end'] = $End }
    if ($PSBoundParameters.ContainsKey('Mode')) { $q['mode'] = $Mode }
    $reqArgs = @{ Method = 'Get'; Path = "/api/v2/MT4/{tradePlatform}/ChartRequest/$([uri]::EscapeDataString([string]$Symbol))"; TradePlatform = $TradePlatform; Query = $q; DefaultRequestTimeout = 30 }
    if ($PSBoundParameters.ContainsKey('CacheId')) { $reqArgs.CacheId = $CacheId }
    if ($PSBoundParameters.ContainsKey('CacheTimeout')) { $reqArgs.CacheTimeout = $CacheTimeout }
    if ($PSBoundParameters.ContainsKey('IdempotencyKey')) { $reqArgs.IdempotencyKey = $IdempotencyKey }
    if ($PSBoundParameters.ContainsKey('RequestTimeout')) { $reqArgs.RequestTimeout = $RequestTimeout }
    $reqArgs.AcceptsMt4TextEncoding = $true
    if ($PSBoundParameters.ContainsKey('Mt4TextEncoding')) { $reqArgs.Mt4TextEncoding = $Mt4TextEncoding }
    Invoke-MyWebApiRequest -Connection $Connection @reqArgs
}
