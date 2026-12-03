function Invoke-MyWebApiRealtimeRegistration {
    # Shared body of Register-MT4Realtime / Register-MT5Realtime and of the Unregister-* cmdlets.
    # Every subscription goes through the sink, which remembers it and repeats it after a reconnect.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('mt4','mt5')][string] $Hub,
        [Parameter(Mandatory)][pscustomobject] $Connection,
        [Parameter(Mandatory)][ValidateSet('Register','Unregister')][string] $Action,
        [Parameter(Mandatory)][string[]] $Category,
        [string[]] $Symbol,
        [int] $IntervalMs = 200,
        [int] $MaxBatchSize = 200,
        [int] $PeriodSeconds = 60,
        [int] $TimeoutSeconds
    )
    if ($Connection.Sink.HasFault) { throw "Realtime connection fault: $($Connection.Sink.Fault.Message)" }
    if (-not $TimeoutSeconds) {
        $TimeoutSeconds = if ($Connection.Session -and $Connection.Session.RealtimeTimeoutSeconds) { [int]$Connection.Session.RealtimeTimeoutSeconds } else { 30 }
    }
    $table = Get-MyWebApiRealtimeCategory -Hub $Hub
    $sink = $Connection.Sink

    foreach ($c in $Category) {
        $entry = $table[$c]
        if ($entry.Kind -eq 'Stream') {
            if ($entry['Symbolic'] -and $Symbol) {
                foreach ($s in $Symbol) { $sink.StartStream($entry.Stream, [object[]]@($s)) }
            } elseif ($entry['Symbolic']) {
                $sink.StartStream($entry.Stream, [object[]]@($null))
            } else {
                $sink.StartStream($entry.Stream, [object[]]@())
            }
            continue
        }
        if ($entry.Kind -eq 'Symbol') {
            if (-not $Symbol) {
                $verb = if ($Action -eq 'Register') { 'subscribing to' } else { 'removing the subscription of' }
                throw "-Symbol is required when $verb $c."
            }
            $targets = $Symbol
        } else {
            $targets = @($null)
        }
        foreach ($s in $targets) {
            $label = if ($null -ne $s) { " of '$s'" } else { '' }
            if ($Action -eq 'Register') {
                $callArgs = if ($c -eq 'TicksBatch') { [object[]]@($s, $IntervalMs, $MaxBatchSize) } elseif ($c -eq 'TicksOHLC') { [object[]]@($PeriodSeconds) } elseif ($null -ne $s) { [object[]]@($s) } else { [object[]]@() }
                $key = '{0}|{1}' -f $entry.Subscribe, $s
                $task = $sink.SubscribeAsync($key, $entry.Subscribe, $callArgs)
                $failure = "Timed out registering $($entry.What)$label after $TimeoutSeconds second(s)."
            } else {
                $callArgs = if ($null -ne $s) { [object[]]@($s) } else { [object[]]@() }
                $key = '{0}|{1}' -f $entry.Subscribe, $s
                $task = $sink.UnsubscribeAsync($key, $entry.Unsubscribe, $callArgs)
                $failure = "Timed out removing $($entry.What)$label after $TimeoutSeconds second(s)."
            }
            if (-not $task.Wait($TimeoutSeconds * 1000)) { throw $failure }
            [void]$task.GetAwaiter().GetResult()
        }
    }
}
