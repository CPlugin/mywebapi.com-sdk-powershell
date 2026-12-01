function Receive-MT4Realtime {
    <# .SYNOPSIS Streams real-time payloads from an MT4 connection to the pipeline.
    .DESCRIPTION
        Returns payloads made with Register-MT4Realtime as objects with Method and Payload
        properties; batched ticks arrive as Method OnTicksBatch with a payload of symbol and
        ticks. The connection state arrives as Method OnMT4ConnectionStatus.
        Status items: besides the hub's own events the output carries Reconnecting (payload
        attempt, delayMilliseconds, error), Reconnected (attempt, generation), ResubscribeFailed
        (method, arguments, error: the server refused one repeated subscription), ItemsDropped
        (dropped, totalDropped: items lost because the reader was too slow; a warning is also
        written) and Closed (the connection ended for good). Events that happen while the
        connection is down are not replayed by the server: after Reconnected, reconcile with the
        REST reads (open trades, users, symbols) before trusting the stream. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][pscustomobject] $Connection,
        [ValidateRange(1, 3600)][int] $TimeoutSeconds = 30
    )
    Receive-MyWebApiRealtimeItem -Connection $Connection -TimeoutSeconds $TimeoutSeconds
}
