BeforeAll {
    Import-Module "$PSScriptRoot/../src/MyWebApi/MyWebApi.psd1" -Force
}

Describe 'Connect-MyWebApi' {
    It 'performs OIDC discovery then client_credentials and stores a token' {
        InModuleScope MyWebApi {
            Mock Invoke-MyWebApiHttpJson -ParameterFilter { $Uri -like '*/.well-known/openid-configuration' } -MockWith {
                [pscustomobject]@{ token_endpoint = 'https://id.example/connect/token' }
            }
            Mock Invoke-MyWebApiHttpJson -ParameterFilter { $Uri -eq 'https://id.example/connect/token' } -MockWith {
                [pscustomobject]@{ access_token = 'tok-123'; expires_in = 3600; token_type = 'Bearer' }
            }

            $sec = ConvertTo-SecureString 'shhh' -AsPlainText -Force
            Connect-MyWebApi -BaseUrl 'https://api.example' -Authority 'https://id.example' `
                -ClientId 'cid' -ClientSecret $sec -DefaultTradePlatform 'demo'

            $script:MyWebApiContext.BaseUrl              | Should -Be 'https://api.example'
            $script:MyWebApiContext.AccessToken          | Should -Be 'tok-123'
            $script:MyWebApiContext.DefaultTradePlatform | Should -Be 'demo'
            $script:MyWebApiContext.ExpiresAt            | Should -BeGreaterThan ([DateTimeOffset]::UtcNow)
        }
    }

    It 'accepts a pre-obtained access token without calling the token endpoint' {
        InModuleScope MyWebApi {
            Mock Invoke-MyWebApiHttpJson {}
            Connect-MyWebApi -BaseUrl 'https://api.example' -AccessToken 'preset-token'
            $script:MyWebApiContext.AccessToken | Should -Be 'preset-token'
            Should -Invoke Invoke-MyWebApiHttpJson -Times 0
        }
    }

    It 'never shows the access token when the session is printed, alone or inside another object' {
        Mock -ModuleName MyWebApi Invoke-MyWebApiHttpJson {}
        $session = Connect-MyWebApi -BaseUrl 'https://api.example' -AccessToken 'tok-must-not-print'
        $holder = [pscustomobject]@{ Hub = 'mt4'; Session = $session }

        ($session | Out-String)                  | Should -Not -Match 'tok-must-not-print'
        ($holder | Out-String)                   | Should -Not -Match 'tok-must-not-print'
        ($holder | Format-List | Out-String)     | Should -Not -Match 'tok-must-not-print'
        "$session"                               | Should -Be 'MyWebApi session (https://api.example)'
        $session.AccessToken                     | Should -Be 'tok-must-not-print'
    }

    It 'resolves the Staging environment preset' {
        InModuleScope MyWebApi {
            Mock Invoke-MyWebApiHttpJson {}
            Connect-MyWebApi -Environment Staging -AccessToken 't'
            $script:MyWebApiContext.BaseUrl   | Should -Be 'https://pre.mywebapi.com'
            $script:MyWebApiContext.Authority | Should -Be 'https://pre.auth.cplugin.net'
        }
    }

    It 'resolves the Production environment preset' {
        InModuleScope MyWebApi {
            Mock Invoke-MyWebApiHttpJson {}
            Connect-MyWebApi -Environment Production -AccessToken 't'
            $script:MyWebApiContext.BaseUrl   | Should -Be 'https://cloud.mywebapi.com'
            $script:MyWebApiContext.Authority | Should -Be 'https://auth.cplugin.net'
        }
    }

    It 'throws a clear error when client-credentials are used without an authority' {
        InModuleScope MyWebApi {
            $sec = ConvertTo-SecureString 'x' -AsPlainText -Force
            { Connect-MyWebApi -BaseUrl 'https://api.example' -ClientId 'cid' -ClientSecret $sec } |
                Should -Throw -ExpectedMessage '*Authority is required*'
        }
    }
}

Describe 'Disconnect-MyWebApi' {
    It 'clears the context' {
        InModuleScope MyWebApi {
            Connect-MyWebApi -BaseUrl 'https://api.example' -AccessToken 'x'
            Disconnect-MyWebApi
            $script:MyWebApiContext | Should -BeNullOrEmpty
        }
    }
}
