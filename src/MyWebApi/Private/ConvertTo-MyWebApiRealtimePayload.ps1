function ConvertTo-MyWebApiRealtimePayload {
    # Parses one payload and presents the enum fields of the v2 hub payloads by name. Production
    # servers send them as numbers, a newer release sends names; both are accepted. A name is
    # returned in its canonical spelling (any letter case is accepted). A value that is not known
    # (a number out of range, an unknown name, an unexpected type) is passed through unchanged
    # so a newer server never breaks the stream.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Method,
        [Parameter(Mandatory)][string] $Json
    )
    $payload = $Json | ConvertFrom-Json -Depth 20
    # OnMarginUpdate carries the records of StreamMarginCallUpdates in its margins list.
    $fields = Get-MyWebApiRealtimeEnumField -Method $(if ($Method -eq 'OnMarginUpdate') { 'StreamMarginCallUpdates' } else { $Method })
    if ($fields -and $payload -is [pscustomobject]) {
        $records = if ($Method -ne 'OnMarginUpdate') { @($payload) } elseif ($payload.PSObject.Properties['margins']) { @($payload.margins) } else { @() }
        foreach ($record in $records) {
            if ($record -isnot [pscustomobject]) { continue }
            foreach ($field in $fields.Keys) {
                $property = $record.PSObject.Properties[$field]
                if ($property) { $property.Value = ConvertTo-MyWebApiEnumName -Value $property.Value -Names $fields[$field] }
            }
        }
    }
    $payload
}

function ConvertTo-MyWebApiEnumName {
    [CmdletBinding()]
    param([AllowNull()][object] $Value, [Parameter(Mandatory)][string[]] $Names)
    if ($Value -is [string]) {
        $text = $Value.Trim()
        if ($text -match '^\d+$') { $Value = [int64]$text }
        else {
            foreach ($name in $Names) { if ([string]::Equals($name, $text, [StringComparison]::OrdinalIgnoreCase)) { return $name } }
            return $Value
        }
    }
    if ($Value -is [ValueType] -and $Value -isnot [bool] -and $Value -isnot [double] -and $Value -isnot [single] -and $Value -isnot [decimal]) {
        $index = [int64]$Value
        if ($index -ge 0 -and $index -lt $Names.Count) { return $Names[$index] }
    } elseif ($Value -is [double] -and $Value -eq [Math]::Floor($Value) -and $Value -ge 0 -and $Value -lt $Names.Count) {
        return $Names[[int]$Value]
    }
    $Value
}

function Get-MyWebApiRealtimeEnumField {
    # Enum fields of the v2 hub payloads, by event or stream name: property -> member names in
    # the order of their numeric values on the server.
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $Method)
    $change = @('Added', 'Updated', 'Deleted')
    switch ($Method) {
        'OnUser'     { @{ kind = @('Added', 'Updated', 'Deleted', 'Archived', 'Restored') } }
        'OnDeal'     { @{ kind = $change } }
        'OnOrder'    { @{ kind = $change } }
        'OnPosition' { @{ kind = $change } }
        'OnSymbol'   { @{ kind = $change } }
        'OnSymbolUpdate' { @{ kind = $change; tradeMode = @('No', 'Close', 'Full') } }
        'OnOnlineUpdate' { @{ type = @('Add', 'Delete', 'Update', 'ChangeGrp') } }
        'StreamTrades' {
            @{
                kind = $change
                cmd  = @('Buy', 'Sell', 'BuyLimit', 'SellLimit', 'BuyStop', 'SellStop', 'Balance', 'Credit')
            }
        }
        'StreamUserUpdates' { @{ kind = $change } }
        'StreamSymbolUpdates' {
            @{
                kind      = $change
                tradeMode = @('No', 'Close', 'Full')
            }
        }
        'StreamMarginCallUpdates' {
            @{
                controllingType = @('Percent', 'Currency')
                levelType       = @('Ok', 'MarginCall', 'StopOut')
            }
        }
        default { $null }
    }
}
