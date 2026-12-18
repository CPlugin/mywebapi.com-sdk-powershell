function Update-MT4SymbolConfig {
    <#
    .SYNOPSIS
        Patch symbol config
    .PARAMETER Body
        JSON Merge Patch: an object with only the fields to change.
        Pass a hashtable or [pscustomobject]; it is sent as a JSON object.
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
        [Parameter(Mandatory)][string] $Symbol,
        [Parameter(Mandatory)][ValidateScript({ $_ -is [System.Collections.IDictionary] -or $_.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject] }, ErrorMessage = 'Body must be a hashtable or [pscustomobject] (a JSON object).')][object] $Body,
        [Parameter()][Nullable[guid]] $CacheId,
        [Parameter()][int] $CacheTimeout,
        [Parameter()][string] $IdempotencyKey,
        [Parameter()][ValidateRange(1, 300)][double] $RequestTimeout,
        [Parameter()][string] $Mt4TextEncoding
    )
    if (-not $PSCmdlet.ShouldProcess('MT4/SymbolConfig')) { return }
    $reqArgs = @{ Method = 'Patch'; Path = "/api/v2/MT4/{tradePlatform}/SymbolConfig/$([uri]::EscapeDataString([string]$Symbol))"; TradePlatform = $TradePlatform; Body = $Body; DefaultRequestTimeout = 15 }
    if ($PSBoundParameters.ContainsKey('CacheId')) { $reqArgs.CacheId = $CacheId }
    if ($PSBoundParameters.ContainsKey('CacheTimeout')) { $reqArgs.CacheTimeout = $CacheTimeout }
    if ($PSBoundParameters.ContainsKey('IdempotencyKey')) { $reqArgs.IdempotencyKey = $IdempotencyKey }
    if ($PSBoundParameters.ContainsKey('RequestTimeout')) { $reqArgs.RequestTimeout = $RequestTimeout }
    $reqArgs.AcceptsMt4TextEncoding = $true
    if ($PSBoundParameters.ContainsKey('Mt4TextEncoding')) { $reqArgs.Mt4TextEncoding = $Mt4TextEncoding }
    Invoke-MyWebApiRequest -Connection $Connection @reqArgs
}
