function Get-MT4TradesRequest {
    <#
    .SYNOPSIS
        Query trades (live)
    .PARAMETER Mt4TextEncoding
        Text encoding of the 8-bit strings this call reads and writes, for example windows-1251 or utf-8, sent as the X-MT4-Text-Encoding header.
        Overrides the session default set with Connect-MyWebApi -Mt4TextEncoding. Omitted everywhere, the trade platform connection's configured encoding is used.
        The choice applies to this call only, in both directions (answer and request strings). The name is not checked by the module: an empty or unsupported name (UTF-16 and UTF-32 included) is refused by the server with the Validation error, and nothing falls back to another encoding.
        The header is part of the Idempotency-Key fingerprint: the same -IdempotencyKey with another encoding is refused as a Conflict.
    .PARAMETER RequestTimeout
        How long the server waits for the trading platform, in seconds (1-300).
        Default for this operation: 10 s (read).
        Overrides the session default set with Connect-MyWebApi -RequestTimeout.
        When the platform does not answer in time the error code is Timeout: nothing was changed and the request is safe to repeat.
    #>
    [CmdletBinding()]
    param(
        [Parameter()][object] $Connection,
        [Parameter()][string] $TradePlatform,
        [Parameter()][int] $Limit,
        [Parameter()][string] $Cursor,
        [Parameter()][string] $Group,
        [Parameter()][switch] $All,
        [Parameter()][Nullable[guid]] $CacheId,
        [Parameter()][int] $CacheTimeout,
        [Parameter()][string] $IdempotencyKey,
        [Parameter()][ValidateRange(1, 300)][double] $RequestTimeout,
        [Parameter()][string] $Mt4TextEncoding
    )
    $q = @{}
    if ($PSBoundParameters.ContainsKey('Limit')) { $q['limit'] = $Limit }
    if ($PSBoundParameters.ContainsKey('Cursor')) { $q['cursor'] = $Cursor }
    if ($PSBoundParameters.ContainsKey('Group')) { $q['group'] = $Group }
    $reqArgs = @{ Method = 'Get'; Path = "/api/v2/MT4/{tradePlatform}/TradesRequest"; TradePlatform = $TradePlatform; Query = $q; DefaultRequestTimeout = 10 }
    if ($All) { $reqArgs.All = $true }
    if ($PSBoundParameters.ContainsKey('CacheId')) { $reqArgs.CacheId = $CacheId }
    if ($PSBoundParameters.ContainsKey('CacheTimeout')) { $reqArgs.CacheTimeout = $CacheTimeout }
    if ($PSBoundParameters.ContainsKey('IdempotencyKey')) { $reqArgs.IdempotencyKey = $IdempotencyKey }
    if ($PSBoundParameters.ContainsKey('RequestTimeout')) { $reqArgs.RequestTimeout = $RequestTimeout }
    $reqArgs.AcceptsMt4TextEncoding = $true
    if ($PSBoundParameters.ContainsKey('Mt4TextEncoding')) { $reqArgs.Mt4TextEncoding = $Mt4TextEncoding }
    Invoke-MyWebApiRequest -Connection $Connection @reqArgs
}
