function ConvertTo-MyWebApiRealtimePayload {
    # Parses one payload and presents the enum fields of the v2 hub payloads by name. Production
    # servers send them as numbers, a newer release sends names; both are accepted. A name is
    # returned in its canonical spelling (any letter case is accepted). A value that is not known
    # (a number out of range, an unknown name, an unexpected type) is passed through unchanged
    # so a newer server never breaks the stream. Every other field is returned exactly as the
    # server sent it — the whole record, credentials and session calendars included.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Method,
        [Parameter(Mandatory)][string] $Json
    )
    # A symbol record nests its session calendars two levels deep (weekday -> window); the limit
    # is high enough that no record of the hubs can reach it, and a record that did would throw
    # instead of being silently truncated.
    $payload = $Json | ConvertFrom-Json -Depth 100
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
    # Presents one enum value by name. -Names is either the member names in the order of their
    # numeric values, or a name -> numeric value map for an enum whose numbering has gaps or
    # negative members (ActivationType). A number is matched to its member; a name is returned in
    # its canonical spelling (any letter case is accepted). Anything else — a number that is not
    # a member, an unknown name, a value of another type — is returned unchanged.
    [CmdletBinding()]
    param([AllowNull()][object] $Value, [Parameter(Mandatory)][object] $Names)
    $map = if ($Names -is [System.Collections.IDictionary]) { $Names } else { $null }
    $names = if ($map) { [string[]]@($map.Keys) } else { [string[]]$Names }
    if ($Value -is [string]) {
        $text = $Value.Trim()
        if ($text -match '^-?\d+$') { $Value = [int64]$text }
        else {
            foreach ($name in $names) { if ([string]::Equals($name, $text, [StringComparison]::OrdinalIgnoreCase)) { return $name } }
            return $Value
        }
    }
    if ($Value -is [bool] -or $Value -is [decimal] -or $Value -is [single]) { return $Value }
    if ($Value -is [double]) {
        if ($Value -ne [Math]::Floor($Value)) { return $Value }
        $index = [int64]$Value
    } elseif ($Value -is [ValueType] -and $Value -isnot [datetime] -and $Value -isnot [datetimeoffset] -and
        $Value -isnot [timespan] -and $Value -isnot [guid]) {
        $index = [int64]$Value
    } else {
        return $Value
    }
    if ($map) {
        foreach ($name in $names) { if ([int64]$map[$name] -eq $index) { return $name } }
        return $Value
    }
    if ($index -ge 0 -and $index -lt $names.Count) { return $names[$index] }
    $Value
}

function Get-MyWebApiRealtimeEnumField {
    # Enum fields of the v2 hub payloads, by event or stream name: property -> member names in
    # the order of their numeric values, or a name -> value map when the numbering has gaps or
    # negative members. Every enum the hubs put on the wire is listed here: a server that still
    # sends numbers must not leave a field as a number the caller has to decode.
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $Method)
    $change = @('Added', 'Updated', 'Deleted')
    # MT4 wrapper enums (CPlugin.PlatformWrapper.MetaTrader4.Enums), in their numeric order.
    $state = @('OpenNormal', 'OpenRemand', 'OpenRestored', 'ClosedNormal', 'ClosedPart', 'ClosedBy', 'Deleted')
    $reason = @('Client', 'Expert', 'Dealer', 'Signal', 'Gateway', 'Mobile', 'Web', 'API')
    $activation = [ordered]@{
        None = 0; SL = 1; TP = 2; Pending = 3; Stopout = 4
        SLRollback = -1; TPRollback = -2; PendingRollback = -3; StopOutRollback = -4
    }
    $calcMode = @('Forex', 'CFD', 'Futures')
    $execMode = @('Request', 'Instant', 'Market')
    $swapType = @('Points', 'Dollars', 'Interest', 'MarginCurrency')
    $gtcMode = @('Daily', 'GTC', 'DailyNoStops')
    $marginMode = @('Forex', 'CFD', 'Futures', 'CFDIndex', 'CFDLeverage')
    $symbol = @{
        kind = $change
        tradeMode = @('No', 'Close', 'Full')
        profitCalculationMode = $calcMode
        symbolExecMode = $execMode
        swapType = $swapType
        gtcMode = $gtcMode
        marginCalculationMode = $marginMode
    }
    switch ($Method) {
        'OnUser' { @{ kind = @('Added', 'Updated', 'Deleted', 'Archived', 'Restored') } }
        'OnDeal' { @{ kind = $change } }
        'OnOrder' { @{ kind = $change } }
        'OnPosition' { @{ kind = $change } }
        'OnSymbol' { @{ kind = $change } }
        'OnSymbolUpdate' { $symbol }
        'OnOnlineUpdate' { @{ type = @('Add', 'Delete', 'Update', 'ChangeGrp') } }
        'StreamTrades' {
            @{
                kind = $change
                cmd = @('Buy', 'Sell', 'BuyLimit', 'SellLimit', 'BuyStop', 'SellStop', 'Balance', 'Credit')
                state = $state
                reason = $reason
                activationType = $activation
            }
        }
        'StreamUserUpdates' { @{ kind = $change } }
        'StreamSymbolUpdates' { $symbol }
        'StreamMarginCallUpdates' {
            @{
                controllingType = @('Percent', 'Currency')
                levelType = @('Ok', 'MarginCall', 'StopOut')
            }
        }
        default { $null }
    }
}
