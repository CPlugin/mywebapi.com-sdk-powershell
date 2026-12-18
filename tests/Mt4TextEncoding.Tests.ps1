BeforeAll {
    Import-Module "$PSScriptRoot/../src/MyWebApi/MyWebApi.psd1" -Force
}

Describe 'MT4 text encoding (X-MT4-Text-Encoding)' {
    BeforeEach {
        InModuleScope MyWebApi {
            $script:MyWebApiContext = @{
                BaseUrl = 'https://api.example'; AccessToken = 'tok'; ExpiresAt = [DateTimeOffset]::UtcNow.AddHours(1)
                ClientId = $null; DefaultTradePlatform = 'demo'; MaxGetRetries = 2; HttpTimeoutSeconds = 30
            }
        }
    }

    Context 'per-call parameter' {
        It 'sends -Mt4TextEncoding on an MT4 v2 call' {
            InModuleScope MyWebApi {
                Mock Invoke-MyWebApiHttpJson -MockWith { [pscustomobject]@{ data = 1 } }
                Get-MT4UserRecordGet -Login 42 -Mt4TextEncoding 'windows-1251' | Out-Null
                Should -Invoke Invoke-MyWebApiHttpJson -Times 1 -ParameterFilter { $Headers['X-MT4-Text-Encoding'] -eq 'windows-1251' }
            }
        }

        It 'sends no header when neither the cmdlet nor the session sets an encoding' {
            InModuleScope MyWebApi {
                Mock Invoke-MyWebApiHttpJson -MockWith { [pscustomobject]@{ data = 1 } }
                Get-MT4UserRecordGet -Login 42 | Out-Null
                Should -Invoke Invoke-MyWebApiHttpJson -Times 1 -ParameterFilter { -not $Headers.ContainsKey('X-MT4-Text-Encoding') }
            }
        }

        It 'does not check the name: the server decides' {
            InModuleScope MyWebApi {
                Mock Invoke-MyWebApiHttpJson -MockWith { [pscustomobject]@{ data = 1 } }
                Get-MT4UserRecordGet -Login 42 -Mt4TextEncoding 'no-such-codec' | Out-Null
                Should -Invoke Invoke-MyWebApiHttpJson -Times 1 -ParameterFilter { $Headers['X-MT4-Text-Encoding'] -eq 'no-such-codec' }
            }
        }
    }

    Context 'session default' {
        It 'stores the default from Connect-MyWebApi, and nothing when it is not set' {
            InModuleScope MyWebApi {
                (Connect-MyWebApi -BaseUrl 'https://api.example' -AccessToken 't' -Mt4TextEncoding 'utf-8').Mt4TextEncoding | Should -Be 'utf-8'
                (Connect-MyWebApi -BaseUrl 'https://api.example' -AccessToken 't').Mt4TextEncoding | Should -BeNullOrEmpty
            }
        }

        It 'is applied to an MT4 v2 call' {
            InModuleScope MyWebApi {
                $script:MyWebApiContext.Mt4TextEncoding = 'windows-1251'
                Mock Invoke-MyWebApiHttpJson -MockWith { [pscustomobject]@{ data = 1 } }
                Get-MT4UserRecordGet -Login 42 | Out-Null
                Should -Invoke Invoke-MyWebApiHttpJson -Times 1 -ParameterFilter { $Headers['X-MT4-Text-Encoding'] -eq 'windows-1251' }
            }
        }

        It 'is applied from an explicit -Connection too' {
            InModuleScope MyWebApi {
                $connection = Connect-MyWebApi -BaseUrl 'https://api.example' -AccessToken 't' -Mt4TextEncoding 'utf-8'
                $script:MyWebApiContext = $null
                Mock Invoke-MyWebApiHttpJson -MockWith { [pscustomobject]@{ data = 1 } }
                Get-MT4UserRecordGet -Connection $connection -TradePlatform demo -Login 42 | Out-Null
                Should -Invoke Invoke-MyWebApiHttpJson -Times 1 -ParameterFilter { $Headers['X-MT4-Text-Encoding'] -eq 'utf-8' }
            }
        }

        It 'is never sent on an MT5 call' {
            InModuleScope MyWebApi {
                $script:MyWebApiContext.Mt4TextEncoding = 'windows-1251'
                Mock Invoke-MyWebApiHttpJson -MockWith { [pscustomobject]@{ data = 1 } }
                (Get-Command Get-MT5GroupSymbols).Parameters.ContainsKey('Mt4TextEncoding') | Should -BeFalse
                Get-MT5GroupSymbols -Group 'demo\forex' | Out-Null
                Should -Invoke Invoke-MyWebApiHttpJson -Times 1 -ParameterFilter { $Uri -like '*/api/v2/MT5/*' -and -not $Headers.ContainsKey('X-MT4-Text-Encoding') }
            }
        }

        It 'is never sent by a call whose operation does not document the header' {
            InModuleScope MyWebApi {
                $script:MyWebApiContext.Mt4TextEncoding = 'windows-1251'
                Mock Invoke-MyWebApiHttpJson -MockWith { [pscustomobject]@{ data = 1 } }
                Invoke-MyWebApiRequest -Method Get -Path '/api/v1/Anything' | Out-Null
                Should -Invoke Invoke-MyWebApiHttpJson -Times 1 -ParameterFilter { -not $Headers.ContainsKey('X-MT4-Text-Encoding') }
            }
        }

        It 'loses to the per-call parameter' {
            InModuleScope MyWebApi {
                $script:MyWebApiContext.Mt4TextEncoding = 'windows-1251'
                Mock Invoke-MyWebApiHttpJson -MockWith { [pscustomobject]@{ data = 1 } }
                Get-MT4UserRecordGet -Login 42 -Mt4TextEncoding 'utf-8' | Out-Null
                Should -Invoke Invoke-MyWebApiHttpJson -Times 1 -ParameterFilter { $Headers['X-MT4-Text-Encoding'] -eq 'utf-8' }
                Get-MT4UserRecordGet -Login 42 | Out-Null
                Should -Invoke Invoke-MyWebApiHttpJson -Times 1 -ParameterFilter { $Headers['X-MT4-Text-Encoding'] -eq 'windows-1251' }
            }
        }

        It 'travels with a write and with the other per-request headers' {
            InModuleScope MyWebApi {
                $script:MyWebApiContext.Mt4TextEncoding = 'windows-1251'
                Mock Invoke-MyWebApiHttpJson -MockWith { [pscustomobject]@{ data = 1 } }
                Get-MT4UserRecordGet -Login 42 -RequestTimeout 5 -IdempotencyKey 'k1' | Out-Null
                Should -Invoke Invoke-MyWebApiHttpJson -Times 1 -ParameterFilter {
                    $Headers['X-MT4-Text-Encoding'] -eq 'windows-1251' -and $Headers['X-Request-Timeout'] -eq '5' -and $Headers['Idempotency-Key'] -eq 'k1'
                }
            }
        }
    }

    Context 'surface follows the specification' {
        It 'gives -Mt4TextEncoding to exactly the operations that document the header' {
            $spec = Get-Content "$PSScriptRoot/../spec/v2.json" -Raw | ConvertFrom-Json -AsHashtable
            $documenting = 0
            foreach ($pathItem in $spec.paths.Values) {
                foreach ($method in 'get', 'post', 'put', 'patch', 'delete') {
                    if ($pathItem.ContainsKey($method) -and @($pathItem[$method].parameters | Where-Object { $_.in -eq 'header' -and $_.name -eq 'X-MT4-Text-Encoding' }).Count -gt 0) { $documenting++ }
                }
            }
            $documenting | Should -BeGreaterThan 0
            $with = @(Get-ChildItem "$PSScriptRoot/../src/MyWebApi/Public" -Recurse -Filter *.ps1 | Where-Object { (Get-Content $_.FullName -Raw) -match '\[string\] \$Mt4TextEncoding' })
            $with.Count | Should -Be ($documenting + 1)   # + Connect-MyWebApi
            @($with | Where-Object { $_.FullName -like '*/Public/MT5/*' }).Count | Should -Be 0
        }
    }

    Context 'default addresses' {
        It 'keeps the module base URLs, whatever servers the specification lists' {
            InModuleScope MyWebApi {
                (Resolve-MyWebApiEnvironment -Environment Production).BaseUrl | Should -Be 'https://cloud.mywebapi.com'
                (Resolve-MyWebApiEnvironment -Environment Staging).BaseUrl | Should -Be 'https://pre.mywebapi.com'
            }
        }
    }
}
