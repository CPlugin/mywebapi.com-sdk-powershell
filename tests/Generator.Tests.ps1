Describe 'Generated cmdlets' {
    BeforeAll {
        $pub = "$PSScriptRoot/../src/MyWebApi/Public"
    }
    It 'emits one cmdlet for every mappable operation in the specification' {
        $spec = Get-Content "$PSScriptRoot/../spec/v2.json" -Raw | ConvertFrom-Json -AsHashtable
        $mappedMethods = 'get', 'post', 'put', 'patch', 'delete'
        $operations = 0
        foreach ($pathItem in $spec.paths.Values) {
            foreach ($method in $pathItem.Keys) {
                if ($method -in $mappedMethods) { $operations++ }
            }
        }
        $operations | Should -BeGreaterThan 0
        @(Get-ChildItem "$pub/MT4","$pub/MT5" -Filter *.ps1 -Recurse).Count | Should -Be $operations
    }
    It 'exposes -Currency on the four MT5 exposure and summary reads and sends it as the currency query value' {
        foreach ($name in 'Get-MT5ExposureGet', 'Get-MT5ExposureGetAll', 'Get-MT5SummaryGet', 'Get-MT5SummaryGetAll') {
            $text = Get-Content "$pub/MT5/$name.ps1" -Raw
            $text | Should -Match '\[string\] \$Currency'
            $text | Should -Match "\`$q\['currency'\] = \`$Currency"
        }
    }
    It 'maps 64-bit unsigned identifiers (uint64) to [long] like int64, so public parameter types do not change' {
        $text = Get-Content "$pub/MT5/Get-MT5DealRequestByLogins.ps1" -Raw
        $text | Should -Match '\[long\[\]\] \$Logins'
    }
    It 'follows the timeout outcomes the operation description publishes' {
        $pub = "$PSScriptRoot/../src/MyWebApi/Public"
        # These two reads drain a session on the server, so a timeout can be unknown or
        # not-started; the generator must take both from the description instead of the label.
        foreach ($file in 'MT4/Get-MT4UsersSyncRead.ps1', 'MT4/Get-MT4TradesSyncRead.ps1') {
            $text = Get-Content "$pub/$file" -Raw
            $text | Should -Match 'OutcomeUnknown for X-Request-Outcome: unknown'
            $text | Should -Match 'Timeout for X-Request-Outcome: not-started'
            $text | Should -Match 'may have consumed what it read'
        }
        # A write documents the same two outcomes, with the change wording.
        $trade = Get-Content "$pub/MT4/Invoke-MT4TradeTransaction.ps1" -Raw
        $trade | Should -Match 'OutcomeUnknown for X-Request-Outcome: unknown'
        $trade | Should -Match 'the change may still be applied'
        $trade | Should -Match 'Timeout for X-Request-Outcome: not-started'
        $trade | Should -Match 'nothing was changed and it is safe to repeat'
        # An ordinary read documents only the safe outcome.
        $read = Get-Content "$pub/MT4/Get-MT4UserRecordGet.ps1" -Raw
        $read | Should -Match 'error code is Timeout'
        $read | Should -Not -Match 'OutcomeUnknown'
    }

    It 'emits the MT5 history cmdlets' {
        Test-Path "$pub/MT5/Get-MT5ChartRequest.ps1" | Should -BeTrue
        Test-Path "$pub/MT5/Get-MT5TicksHistory.ps1" | Should -BeTrue
    }
    It 'names the MT5 common, group and per-group reads as in v1' {
        Test-Path "$pub/MT5/Get-MT5TimeServer.ps1" | Should -BeTrue
        Test-Path "$pub/MT5/Get-MT5GroupRequest.ps1" | Should -BeTrue
        Test-Path "$pub/MT5/Get-MT5GroupGet.ps1" | Should -BeTrue
        Test-Path "$pub/MT5/Get-MT5OrderGetByGroup.ps1" | Should -BeTrue
        Test-Path "$pub/MT5/Get-MT5DealRequestByGroup.ps1" | Should -BeTrue
        Test-Path "$pub/MT5/Get-MT5PositionRequestByGroup.ps1" | Should -BeTrue
    }
    It 'emits the restored and new MT4 cmdlets' {
        Test-Path "$pub/MT4/Get-MT4ManagerCommonEx.ps1" | Should -BeTrue
        Test-Path "$pub/MT4/Get-MT4CfgRequestCommon.ps1" | Should -BeTrue
        Test-Path "$pub/MT4/Invoke-MT4CfgUpdateGroup.ps1" | Should -BeTrue
        Test-Path "$pub/MT4/Invoke-MT4UserRecordUpdate.ps1" | Should -BeTrue
    }
    It 'names the cached user lookup Get-MT4UserRecordGet' {
        Test-Path "$pub/MT4/Get-MT4UserRecordGet.ps1" | Should -BeTrue
    }
    It 'names the live user lookup Get-MT4UserRecordRequest' {
        Test-Path "$pub/MT4/Get-MT4UserRecordRequest.ps1" | Should -BeTrue
    }
    It 'marks a destructive op with ConfirmImpact High' {
        Get-Content "$pub/MT4/Invoke-MT4SrvRestart.ps1" -Raw | Should -Match "ConfirmImpact = 'High'"
    }
    It 'emits Limit/Cursor/All on a cursor-paged endpoint' {
        $content = Get-Content "$pub/MT4/Get-MT4UsersRequest.ps1" -Raw
        $content | Should -Match '\$Limit\b'
        $content | Should -Match '\$Cursor\b'
        $content | Should -Match '\[switch\] \$All\b'
    }
    It 'emits a Shift parameter on a shift op' {
        Get-Content "$pub/MT4/Invoke-MT4CfgShiftAccess.ps1" -Raw | Should -Match '\[int\] \$Shift\b'
    }
    It 'emits an int[] parameter for an array query param (logins)' {
        Get-Content "$pub/MT4/Get-MT4UserRecordsRequest.ps1" -Raw | Should -Match '\[int\[\]\] \$Logins\b'
    }
    It 'suffixes a reserved-name query param (confirm) with Query to avoid colliding with -Confirm' {
        Get-Content "$pub/MT4/Invoke-MT4SrvRestart.ps1" -Raw | Should -Match '\[switch\] \$ConfirmQuery\b'
    }
    It 'gives every generated cmdlet a validated -RequestTimeout' {
        $missing = Get-ChildItem "$pub/MT4","$pub/MT5" -Filter *.ps1 -Recurse | Where-Object {
            (Get-Content $_.FullName -Raw) -notmatch '\[ValidateRange\(1, 300\)\]\[double\] \$RequestTimeout\b'
        }
        $missing | Should -BeNullOrEmpty
    }
    It 'passes the documented server default of a trade operation' {
        Get-Content "$pub/MT4/Invoke-MT4TradeTransaction.ps1" -Raw | Should -Match 'DefaultRequestTimeout = 5\b'
    }
    It 'passes the documented server default of a history operation' {
        Get-Content "$pub/MT4/Get-MT4TradesUserHistory.ps1" -Raw | Should -Match 'DefaultRequestTimeout = 30\b'
    }
    It 'documents the timeout outcome of a report sent with POST as safe to repeat' {
        $reportPost = Get-ChildItem "$pub/MT4","$pub/MT5" -Filter 'Invoke-*.ps1' -Recurse |
            Where-Object { (Get-Content $_.FullName -Raw) -match '\(history or report\)' } | Select-Object -First 1
        $reportPost | Should -Not -BeNullOrEmpty
        Get-Content $reportPost.FullName -Raw | Should -Match 'error code is Timeout'
    }
    It 'removes the selected-record shift cmdlet and its export' {
        Test-Path "$pub/MT5/Invoke-MT5SelectedShift.ps1" | Should -BeFalse
        Get-Content "$PSScriptRoot/../src/MyWebApi/generated-exports.psd1" -Raw |
            Should -Not -Match 'Invoke-MT5SelectedShift'
        Get-Content "$PSScriptRoot/../src/MyWebApi/MyWebApi.psd1" -Raw |
            Should -Not -Match "'Invoke-MT5SelectedShift'"
    }
    It 'identifies a configuration row by its fields instead of a position' {
        $delete = Get-Content "$pub/MT4/Invoke-MT4CfgDeleteSymbol.ps1" -Raw
        $delete | Should -Match '\[string\] \$Symbol\b'
        $delete | Should -Not -Match '\$Pos\b'
        $shift = Get-Content "$pub/MT4/Invoke-MT4CfgShiftAccess.ps1" -Raw
        $shift | Should -Match '\[long\] \$IpFrom\b'
        $shift | Should -Match '\[int\] \$Shift\b'
        $shift | Should -Not -Match '/\{pos\}|\$Pos\b'
    }
    It 'requires confirm=true on every selected-symbol delete' {
        foreach ($name in 'Invoke-MT5SelectedDelete', 'Invoke-MT5SelectedDeleteAll', 'Invoke-MT5SelectedDeleteBatch') {
            $content = Get-Content "$pub/MT5/$name.ps1" -Raw
            $content | Should -Match '\[switch\] \$ConfirmQuery\b'
            $content | Should -Match '\$q\[''confirm''] = ''true'''
        }
    }
    It 'passes the documented 30 s default of an MT5 order read' {
        Get-Content "$pub/MT5/Get-MT5OrderGetByLogins.ps1" -Raw | Should -Match 'DefaultRequestTimeout = 30\b'
    }
    It 'makes a query parameter the specification marks required a Mandatory parameter' {
        Get-Content "$pub/MT4/Get-MT4TradesGetBySymbol.ps1" -Raw |
            Should -Match '\[Parameter\(Mandatory\)\]\[string\] \$Symbol\b'
        Get-Content "$pub/MT4/Invoke-MT4CfgDeleteSymbol.ps1" -Raw |
            Should -Match '\[Parameter\(Mandatory\)\]\[string\] \$Symbol\b'
        Get-Content "$pub/MT4/Get-MT4DailyReportsRequest.ps1" -Raw |
            Should -Match '\[Parameter\(Mandatory\)\]\[int\[\]\] \$Logins\b'
        Get-Content "$pub/MT5/Get-MT5TicksHistory.ps1" -Raw |
            Should -Match '\[Parameter\(Mandatory\)\]\[string\] \$From\b'
        # A query parameter the specification leaves optional stays optional.
        Get-Content "$pub/MT5/Get-MT5TicksHistory.ps1" -Raw |
            Should -Match '\[Parameter\(\)\]\[string\] \$To\b'
    }
    It 'emits exactly the Mandatory parameters the specification requires' {
        # * A generated Mandatory parameter is one of: a path parameter other than the optional
        #   -TradePlatform, a query parameter the operation marks required, or a required body.
        #   The totals must match exactly, so a required query parameter cannot silently stay
        #   optional and an optional one cannot become Mandatory.
        $spec = Get-Content "$PSScriptRoot/../spec/v2.json" -Raw | ConvertFrom-Json -AsHashtable
        $mappedMethods = 'get', 'post', 'put', 'patch', 'delete'
        $expected = 0
        $queryRequired = 0
        foreach ($entry in $spec.paths.GetEnumerator()) {
            $methods = @($entry.Value.Keys | Where-Object { $_ -in $mappedMethods })
            if ($methods.Count -eq 0) { continue }
            $pathParams = @([regex]::Matches($entry.Key, '\{([^}]*)\}') |
                ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -ne 'tradePlatform' }).Count
            $expected += $pathParams * $methods.Count
            foreach ($method in $methods) {
                $operation = $entry.Value[$method]
                foreach ($parameter in @($operation.parameters)) {
                    if ($parameter -and $parameter.in -eq 'query' -and $parameter.required -eq $true) {
                        $queryRequired++
                        $expected++
                    }
                }
                if ($operation.requestBody.required -eq $true) { $expected++ }
            }
        }
        $queryRequired | Should -BeGreaterThan 0
        $emitted = (Get-ChildItem "$pub/MT4","$pub/MT5" -Filter *.ps1 -Recurse |
            ForEach-Object { (Get-Content $_.FullName -Raw) } |
            Select-String -Pattern '\[Parameter\(Mandatory\)\]' -AllMatches |
            ForEach-Object { $_.Matches.Count } |
            Measure-Object -Sum).Sum
        $emitted | Should -Be $expected
    }
    It 'keeps the MT5 color fields as 64-bit integers' {
        $spec = Get-Content "$PSScriptRoot/../spec/v2.json" -Raw | ConvertFrom-Json -AsHashtable
        foreach ($schema in 'MT5Symbol', 'MT5User', 'MT5UserAddRequest', 'MT5UserUpdate') {
            $spec.components.schemas[$schema].properties.color.format | Should -Be 'int64'
        }
        $spec.components.schemas.MT5Symbol.properties.colorBackground.format | Should -Be 'int64'
    }
}
