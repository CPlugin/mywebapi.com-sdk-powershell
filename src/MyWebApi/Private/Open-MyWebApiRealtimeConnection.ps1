function Open-MyWebApiRealtimeConnection {
    # Opens one SignalR connection for the supplied REST session and hands it to the compiled
    # sink, which owns reconnecting. The protocol's required signalr_token is embedded in the
    # handshake URL, so SignalR's own automatic reconnect (same URL, stale token) is not used:
    # the sink rebuilds the connection with a fresh token from the session's token code instead.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('mt4','mt5')][string] $Hub,
        [string] $TradePlatform,
        [object] $Connection,
        [switch] $NoReconnect
    )
    if (-not ('MyWebApi.RealtimeSink' -as [type])) {
        throw 'Real-time support requires compatible SignalR client assemblies. Reinstall the packaged module or run scripts/restore-lib.sh with the supported PowerShell runtime.'
    }

    $ctx = Resolve-MyWebApiContext -Connection $Connection
    $baseUri = Assert-MyWebApiEndpoint -Value ([string](Get-MyWebApiContextProperty -Context $ctx -Name 'BaseUrl')) -Name 'BaseUrl' -Context $ctx
    $tpDefault = Get-MyWebApiContextProperty -Context $ctx -Name 'DefaultTradePlatform'
    $tp = if ($TradePlatform) { $TradePlatform } else { $tpDefault }
    if (-not $tp) { throw 'No trade platform: pass -TradePlatform or set -DefaultTradePlatform on Connect-MyWebApi.' }

    $token = Get-MyWebApiToken -Connection $ctx
    $safeUrl = "{0}/hubs/{1}/v2?tradePlatform={2}&signalr_token=<REDACTED>" -f $baseUri.AbsoluteUri.TrimEnd('/'), $Hub, [uri]::EscapeDataString($tp)

    # * Every event the hub can push is registered up front, so a Register-* call only has to
    #   subscribe. The status event carries the hub name: the v2 hubs push OnMT4ConnectionStatus
    #   and OnMT5ConnectionStatus, with no shared OnConnectionStatus event.
    $handlers = Get-MyWebApiRealtimeHandler -Hub $Hub

    $options = [MyWebApi.RealtimeOptions]::new()
    $options.Reconnect = -not $NoReconnect
    $options.Handlers = [string[]]$handlers

    $factory = [MyWebApi.SignalRHubLinkFactory]::new($baseUri.AbsoluteUri, $Hub, $tp)
    $linkFactory = [Func[string, MyWebApi.IHubLink]]$factory.Create
    $tokenProvider = $null
    $tokenDelegate = $null
    if (-not $NoReconnect) {
        # Reconnects run on a thread with no runspace; the provider calls Get-MyWebApiToken in
        # its own worker runspace, so the refresh logic and its endpoint checks stay in one place.
        $manifest = Join-Path $MyInvocation.MyCommand.Module.ModuleBase 'MyWebApi.psd1'
        $tokenProvider = [MyWebApi.RunspaceTokenProvider]::new($manifest, $ctx)
        $tokenDelegate = [Func[System.Threading.CancellationToken, System.Threading.Tasks.Task[string]]]$tokenProvider.GetTokenAsync
    }

    $sink = $null
    try {
        $sink = [MyWebApi.RealtimeSink]::new($linkFactory, $tokenDelegate, $options)
        $sink.Owned = $tokenProvider
        $startTask = $sink.StartAsync($token)
        $timeout = Get-MyWebApiContextProperty -Context $ctx -Name 'RealtimeTimeoutSeconds'
        if ($null -eq $timeout -or [int]$timeout -lt 1) { $timeout = 30 }
        if (-not $startTask.Wait([Math]::Min([int]$timeout, 3600) * 1000)) {
            try { $sink.Dispose() } catch { Write-Verbose "Realtime cleanup failed after timeout: $($_.Exception.Message)" }
            throw "Timed out opening SignalR connection after $timeout second(s) ($safeUrl)."
        }
        [void]$startTask.GetAwaiter().GetResult()

        [pscustomobject]@{
            PSTypeName    = 'MyWebApi.RealtimeConnection'
            Hub           = $Hub
            TradePlatform = $tp
            Session       = $ctx
            Sink          = $sink
            UrlForDiagnostics = $safeUrl
        }
    } catch {
        if ($null -ne $sink) { try { $sink.Dispose() } catch { Write-Verbose "Realtime cleanup failed: $($_.Exception.Message)" } }
        elseif ($null -ne $tokenProvider) { $tokenProvider.Dispose() }
        $message = $_.Exception.Message -replace '(?i)(signalr_token=)[^&\s]*', '$1<REDACTED>'
        throw "Failed to open SignalR connection at ${safeUrl}: $message"
    }
}
