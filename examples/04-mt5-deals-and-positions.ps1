# Prints every MT5 deal and position change as it happens, one line per event, until Ctrl-C.
# No polling: the trade server pushes each event over the real-time hub.
#
# Env: CPLUGIN_WEBAPI_CLIENT_ID, CPLUGIN_WEBAPI_CLIENT_SECRET (see .env.example),
#      WEBAPI_TRADE_PLATFORM (only when the account has several platforms).
Import-Module ./src/MyWebApi/MyWebApi.psd1 -Force
. "$PSScriptRoot/_shared.ps1"

Connect-FromEnv
$tp = Resolve-TradePlatform

$rt = Connect-MT5Realtime -TradePlatform $tp
try {
    Register-MT5Realtime -Connection $rt -Category Deals, Positions
    Write-Host 'Waiting for deals and positions. Press Ctrl-C to stop.'
    while ($true) {
        Receive-MT5Realtime -Connection $rt -TimeoutSeconds 30 | ForEach-Object {
            $p = $_.Payload
            switch ($_.Method) {
                'OnDeal'      { 'deal      {0,-8} #{1} login={2} {3} volume={4}' -f $p.kind, $p.deal, $p.login, $p.symbol, $p.volume }
                'OnPosition'  { 'position  {0,-8} #{1} login={2} {3} volume={4}' -f $p.kind, $p.position, $p.login, $p.symbol, $p.volume }
                'Reconnected' { 'reconnected: events during the outage are not replayed - re-read open positions over REST' }
            }
        }
    }
} finally {
    # Also runs on Ctrl-C: close the connection cleanly.
    Disconnect-MT5Realtime -Connection $rt
    Disconnect-MyWebApi
}
