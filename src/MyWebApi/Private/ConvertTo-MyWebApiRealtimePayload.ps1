function ConvertTo-MyWebApiRealtimePayload {
    # Parses one payload. The MT5 v2 hub serializes the record-change `kind` of OnUser, OnDeal,
    # OnOrder, OnPosition and OnSymbol as a number (enums without a string converter), so it is
    # presented as its name. A name already on the wire (a later server release) passes through
    # unchanged, as does a number outside the known range.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Method,
        [Parameter(Mandatory)][string] $Json
    )
    $payload = $Json | ConvertFrom-Json -Depth 20
    $changeKinds = @('Added', 'Updated', 'Deleted')
    $names = switch ($Method) {
        'OnUser'     { @('Added', 'Updated', 'Deleted', 'Archived', 'Restored') }
        'OnDeal'     { $changeKinds }
        'OnOrder'    { $changeKinds }
        'OnPosition' { $changeKinds }
        'OnSymbol'   { $changeKinds }
        default      { $null }
    }
    if ($names -and $payload -is [pscustomobject]) {
        $property = $payload.PSObject.Properties['kind']
        if ($property -and ($property.Value -is [ValueType]) -and ($property.Value -isnot [bool])) {
            $index = [int64]$property.Value
            if ($index -ge 0 -and $index -lt $names.Count) { $property.Value = $names[$index] }
        }
    }
    $payload
}
