BeforeAll {
    Import-Module "$PSScriptRoot/../src/MyWebApi/MyWebApi.psd1" -Force
}

Describe 'Invoke-MyWebApiRequest' {
    BeforeEach {
        InModuleScope MyWebApi {
            $script:MyWebApiContext = @{
                BaseUrl = 'https://api.example'; AccessToken = 'tok'; ExpiresAt = [DateTimeOffset]::UtcNow.AddHours(1)
                ClientId = $null; DefaultTradePlatform = 'demo'
            }
        }
    }

    It 'unwraps .data on success and sends the bearer token' {
        InModuleScope MyWebApi {
            Mock Invoke-MyWebApiHttpJson -MockWith {
                [pscustomobject]@{ data = [pscustomobject]@{ login = 42 }; error = $null; meta = $null }
            }
            $r = Invoke-MyWebApiRequest -Method Get -Path '/api/v2/MT4/{tradePlatform}/UserRecordGet/42'
            $r.login | Should -Be 42
            Should -Invoke Invoke-MyWebApiHttpJson -ParameterFilter {
                $Headers.Authorization -eq 'Bearer tok' -and $Uri -like 'https://api.example/*'
            }
        }
    }

    It 'returns data when the server OMITS the null error field (StrictMode-safe)' {
        # * Regression: the real server drops null envelope fields, so a success
        #   response has NO 'error' key at all. Under Set-StrictMode a direct
        #   $resp.error would throw PropertyNotFoundException. The success payload
        #   here intentionally has only 'data' + 'meta' (no 'error').
        InModuleScope MyWebApi {
            Mock Invoke-MyWebApiHttpJson -MockWith {
                [pscustomobject]@{ data = [pscustomobject]@{ login = 7 }; meta = [pscustomobject]@{ activityId = 'a1' } }
            }
            $r = Invoke-MyWebApiRequest -Method Get -Path '/x'
            $r.login | Should -Be 7
        }
    }

    # * The generic v2 envelope allows data:null even for value-type payloads. A null payload must
    #   stay null and a successful false must stay false; neither may collapse into the other.
    It 'returns a successful false payload as false, not null' {
        InModuleScope MyWebApi {
            Mock Invoke-MyWebApiHttpJson -MockWith {
                '{"data":false,"error":null,"meta":null}' | ConvertFrom-Json
            }
            $result = Invoke-MyWebApiRequest -Method Get -Path '/x'
            ($null -ne $result) | Should -BeTrue
            $result | Should -BeFalse
        }
    }

    It 'returns a null payload as null, not false' {
        InModuleScope MyWebApi {
            Mock Invoke-MyWebApiHttpJson -MockWith {
                '{"data":null,"error":null,"meta":null}' | ConvertFrom-Json
            }
            $result = Invoke-MyWebApiRequest -Method Get -Path '/x'
            ($null -eq $result) | Should -BeTrue
        }
    }

    It 'throws when server reports an error even with data field omitted' {
        # * Error response with no 'data' key (omitted), only 'error' + 'meta'.
        InModuleScope MyWebApi {
            Mock Invoke-MyWebApiHttpJson -MockWith {
                [pscustomobject]@{ error = [pscustomobject]@{ code = 'NotFound'; message = 'nope' }; meta = [pscustomobject]@{ activityId = 'a2' } }
            }
            $e = { Invoke-MyWebApiRequest -Method Get -Path '/x' } | Should -Throw -ExpectedMessage '*nope*' -PassThru
            $e.FullyQualifiedErrorId | Should -BeLike '*MyWebApiError,NotFound*'
        }
    }

    It 'throws a terminating error carrying the envelope message' {
        InModuleScope MyWebApi {
            Mock Invoke-MyWebApiHttpJson -MockWith {
                [pscustomobject]@{
                    data = $null
                    error = [pscustomobject]@{ code = 'NotFound'; message = 'no such user'; managerCode = $null }
                    meta = [pscustomobject]@{ activityId = 'abc-123' }
                }
            }
            $e = { Invoke-MyWebApiRequest -Method Get -Path '/x' } | Should -Throw -ExpectedMessage '*no such user*' -PassThru
            $e.FullyQualifiedErrorId | Should -BeLike '*MyWebApiError,NotFound*'
        }
    }

    It 'encodes an array query value as repeated keys' {
        InModuleScope MyWebApi {
            Mock Invoke-MyWebApiHttpJson -MockWith {
                [pscustomobject]@{ data = @(); error = $null; meta = $null }
            }
            Invoke-MyWebApiRequest -Method Get -Path '/list' -Query @{ logins = @(1, 2) } | Out-Null
            Should -Invoke Invoke-MyWebApiHttpJson -ParameterFilter {
                $Uri -like '*logins=1&logins=2*'
            }
        }
    }

    It 'follows cursor paging when -All is set' {
        InModuleScope MyWebApi {
            $script:calls = 0
            Mock Invoke-MyWebApiHttpJson -MockWith {
                $script:calls++
                if ($script:calls -eq 1) {
                    [pscustomobject]@{ data = @(1,2); error = $null; meta = [pscustomobject]@{ paging = [pscustomobject]@{ nextCursor = 'c2'; hasMore = $true } } }
                } else {
                    [pscustomobject]@{ data = @(3);   error = $null; meta = [pscustomobject]@{ paging = [pscustomobject]@{ nextCursor = $null; hasMore = $false } } }
                }
            }
            $items = Invoke-MyWebApiRequest -Method Get -Path '/list' -All
            $items | Should -Be @(1,2,3)
            Should -Invoke Invoke-MyWebApiHttpJson -Times 2
        }
    }
}

Describe 'HTTP error contract (consumer)' {
    # * The API host may answer a non-2xx status: ASP.NET ProblemDetails for a request the
    #   framework refused before routing (400/422), and the usual 401/403/404/5xx. Every SDK
    #   maps them to the same error taxonomy, so a consumer handles one shape.
    BeforeAll {
        function Invoke-LoopbackConsumerError {
            param(
                [Parameter(Mandatory)][int] $Status,
                [string] $Body = '',
                [hashtable] $Headers = @{}
            )
            $listener = [System.Net.HttpListener]::new()
            $port = Get-Random -Minimum 20000 -Maximum 60000
            $prefix = "http://127.0.0.1:$port/"
            $listener.Prefixes.Add($prefix)
            $listener.Start()
            $job = Start-ThreadJob -ArgumentList $listener, $Status, $Body, $Headers -ScriptBlock {
                param($l, $s, $b, $h)
                $ctx = $l.GetContext()
                foreach ($k in $h.Keys) { $ctx.Response.Headers.Add([string]$k, [string]$h[$k]) }
                $ctx.Response.StatusCode = $s
                $bytes = [System.Text.Encoding]::UTF8.GetBytes([string]$b)
                $ctx.Response.ContentType = 'application/problem+json'
                $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
                $ctx.Response.Close()
            }
            try {
                $connection = Connect-MyWebApi -BaseUrl $prefix -AccessToken 'test-token' `
                    -AllowInsecureLoopback -DefaultTradePlatform 'tp' -MaxGetRetries 0
                return ({ Get-MT4UserRecordGet -Connection $connection -TradePlatform 'tp' -Login 42 } |
                    Should -Throw -PassThru)
            } finally {
                $listener.Stop()
                $listener.Close()
                $job | Wait-Job -Timeout 10 | Out-Null
                $job | Remove-Job -Force
            }
        }
    }

    It 'maps a 400 ProblemDetails to Validation with the trace id and field errors' {
        $body = '{"type":"https://tools.ietf.org/html/rfc9110#section-15.5.1","title":"One or more validation errors occurred.","status":400,"traceId":"trace-400","errors":{"login":["The login field is required."]}}'
        $e = Invoke-LoopbackConsumerError -Status 400 -Body $body -Headers @{ 'X-Request-Outcome' = 'not-started' }

        $e.FullyQualifiedErrorId | Should -BeLike '*MyWebApiError,Validation*'
        $e.CategoryInfo.Category | Should -Be ([System.Management.Automation.ErrorCategory]::InvalidArgument)
        $e.TargetObject.Code | Should -Be 'Validation'
        $e.TargetObject.HttpStatus | Should -Be 400
        $e.TargetObject.ActivityId | Should -Be 'trace-400'
        $e.TargetObject.Outcome | Should -Be 'not-started'
        $e.TargetObject.ProblemDetails.title | Should -Be 'One or more validation errors occurred.'
        $e.Exception.Message | Should -Match 'activityId=trace-400'
        $e.Exception.Message | Should -Match 'login: The login field is required'
        $e.ErrorDetails.RecommendedAction | Should -Match 'rejected the request'
    }

    It 'maps a 422 to Validation and keeps the detail text' {
        $e = Invoke-LoopbackConsumerError -Status 422 -Body '{"title":"Unprocessable","status":422,"detail":"cursor is not usable","traceId":"trace-422"}'
        $e.FullyQualifiedErrorId | Should -BeLike '*MyWebApiError,Validation*'
        $e.TargetObject.ActivityId | Should -Be 'trace-422'
        $e.Exception.Message | Should -Match 'cursor is not usable'
    }

    It 'maps 401 and 403 to Forbidden' {
        foreach ($status in 401, 403) {
            $e = Invoke-LoopbackConsumerError -Status $status -Body '{"title":"Forbidden","status":403}'
            $e.FullyQualifiedErrorId | Should -BeLike '*MyWebApiError,Forbidden*'
            $e.CategoryInfo.Category | Should -Be ([System.Management.Automation.ErrorCategory]::PermissionDenied)
            $e.TargetObject.HttpStatus | Should -Be $status
        }
    }

    It 'maps 404 to NotFound and keeps a v2 envelope and its activityId' {
        $body = '{"data":null,"error":{"code":"NotFound","message":"no such user"},"meta":{"activityId":"a-404"}}'
        $e = Invoke-LoopbackConsumerError -Status 404 -Body $body

        $e.FullyQualifiedErrorId | Should -BeLike '*MyWebApiError,NotFound*'
        $e.TargetObject.ServerCode | Should -Be 'NotFound'
        $e.TargetObject.ActivityId | Should -Be 'a-404'
        $e.TargetObject.ServerEnvelope.error.code | Should -Be 'NotFound'
        $e.Exception.Message | Should -Match 'no such user'
        $e.Exception.Message | Should -Match 'activityId=a-404'
    }

    It 'maps any other status to Internal and keeps the body of an unparsed answer' {
        $e = Invoke-LoopbackConsumerError -Status 502 -Body 'Bad Gateway'
        $e.FullyQualifiedErrorId | Should -BeLike '*MyWebApiError,Internal*'
        $e.TargetObject.HttpStatus | Should -Be 502
        $e.TargetObject.ResponseBodyText | Should -Be 'Bad Gateway'
        $e.ErrorDetails.RecommendedAction | Should -Match 'server failed'
    }
}
