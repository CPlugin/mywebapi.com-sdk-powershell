Import-Module ./src/MyWebApi/MyWebApi.psd1 -Force
. "$PSScriptRoot/_shared.ps1"

Connect-FromEnv
$tp = Resolve-TradePlatform

$rt = Connect-MT4Realtime -TradePlatform $tp
Register-MT4Realtime -Connection $rt -Category Ticks -Symbol 'EURUSD'

# Print the next 20 ticks. -TimeoutSeconds is how long to wait for the NEXT item, not a total
# duration: without Select-Object the loop runs while ticks keep arriving (Ctrl+C to stop).
Receive-MT4Realtime -Connection $rt -TimeoutSeconds 10 |
    Where-Object Method -eq 'OnTick' |
    Select-Object -First 20 |
    ForEach-Object { "{0} bid={1}" -f $_.Payload.symbol, $_.Payload.bid }

Disconnect-MT4Realtime -Connection $rt
Disconnect-MyWebApi
