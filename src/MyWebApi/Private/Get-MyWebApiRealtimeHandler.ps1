function Get-MyWebApiRealtimeHandler {
    # Every event the hub pushes to the client, by hub. Registered once per connection (and again
    # on every reconnect), so a Register-* call only has to subscribe.
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateSet('mt4','mt5')][string] $Hub)
    if ($Hub -eq 'mt4') {
        return @('OnMT4ConnectionStatus', 'OnTick', 'OnTicksBatch', 'OnTicks', 'OnTicksOHLC',
                'OnMarginUpdate', 'OnOnlineUpdate', 'OnSymbolUpdate')
    }
    @('OnMT5ConnectionStatus', 'OnTick', 'OnTicksBatch',
      'OnUser', 'OnDeal', 'OnDealClean', 'OnOrder', 'OnOrderClean', 'OnOrderSync',
      'OnPosition', 'OnPositionClean', 'OnPositionSync', 'OnSymbol', 'OnSymbolSync')
}
