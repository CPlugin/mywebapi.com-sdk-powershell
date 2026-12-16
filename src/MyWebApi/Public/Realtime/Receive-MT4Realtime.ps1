function Receive-MT4Realtime {
    <# .SYNOPSIS Streams real-time payloads from an MT4 connection to the pipeline.
    .DESCRIPTION
        Returns payloads made with Register-MT4Realtime as objects with Method and Payload
        properties; batched ticks arrive as Method OnTicksBatch with a payload of symbol and
        ticks. The connection state arrives as Method OnMT4ConnectionStatus. A payload is the trade
        server's record in full, in its own casing and JSON form: the account record of
        StreamUserUpdates carries its credentials, byte fields are Base64 text (convReserv of
        StreamTrades, unused and apiData of the account record) and the symbol record carries its
        session calendar as a list of weekdays, each holding a list of open/close windows.
        Enum fields are returned by name (the server may send numbers; both are accepted): kind of
        StreamTrades, StreamUserUpdates and StreamSymbolUpdates, cmd, state, reason and
        activationType of StreamTrades, tradeMode, profitCalculationMode, symbolExecMode, swapType,
        gtcMode and marginCalculationMode of the symbol records, and controllingType and levelType
        of StreamMarginCallUpdates and of each record of OnMarginUpdate, kind and tradeMode of
        OnSymbolUpdate, and type of OnOnlineUpdate. An unknown value is returned as it arrived.
        Status items: besides the hub's own events the output carries Reconnecting (payload
        attempt, delayMilliseconds, error), Reconnected (attempt, generation), ResubscribeFailed
        (method, arguments, error: the server refused one repeated subscription), ItemsDropped
        (dropped, totalDropped: items lost because the reader was too slow; a warning is also
        written) and Closed (the connection ended for good). Events that happen while the
        connection is down are not replayed by the server: after Reconnected, reconcile with the
        REST reads (open trades, users, symbols) before trusting the stream.
        The cmdlet returns when the connection stops or no payload arrives within TimeoutSeconds;
        while payloads keep arriving it keeps returning them. Stop earlier with Select-Object -First
        or Ctrl+C.
    .PARAMETER Connection
        Connection object returned by Connect-MT4Realtime.
    .PARAMETER TimeoutSeconds
        How long to wait for the next payload before the cmdlet returns, in seconds (1-3600).
        It is not a total duration.
    .EXAMPLE
        Receive-MT4Realtime -Connection $rt -TimeoutSeconds 10 |
            Where-Object Method -eq 'OnTick' |
            Select-Object -First 20 |
            ForEach-Object { '{0}  bid={1} ask={2}' -f $_.Payload.symbol, $_.Payload.bid, $_.Payload.ask } #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][pscustomobject] $Connection,
        [ValidateRange(1, 3600)][int] $TimeoutSeconds = 30
    )
    Receive-MyWebApiRealtimeItem -Connection $Connection -TimeoutSeconds $TimeoutSeconds
}
