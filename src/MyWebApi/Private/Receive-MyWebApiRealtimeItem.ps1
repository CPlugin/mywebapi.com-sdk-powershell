function Receive-MyWebApiRealtimeItem {
    # Shared body of Receive-MT4Realtime and Receive-MT5Realtime.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][pscustomobject] $Connection,
        [ValidateRange(1, 3600)][int] $TimeoutSeconds = 30
    )
    $timeoutMs = $TimeoutSeconds * 1000
    while ($true) {
        if ($Connection.Sink.HasFault) {
            throw "Realtime connection fault: $($Connection.Sink.Fault.Message)"
        }
        $item = $null
        $received = $Connection.Sink.TryTake([ref]$item, $timeoutMs)
        if (-not $received) {
            if ($Connection.Sink.HasFault) { throw "Realtime connection fault: $($Connection.Sink.Fault.Message)" }
            break
        }
        if ($item.Error) { throw "Realtime connection fault: $($item.Error.Message)" }
        $payload = ConvertTo-MyWebApiRealtimePayload -Method $item.Method -Json $item.Json
        if ($item.Method -eq 'ItemsDropped') {
            Write-Warning ("{0} real-time item(s) were dropped because they arrived faster than they were read ({1} in total). Read with Receive-*Realtime more often, or reconcile with the REST reads." -f $payload.dropped, $payload.totalDropped)
        }
        [pscustomobject]@{
            Method  = $item.Method
            Payload = $payload
        }
    }
}
