function Get-MyWebApiRealtimeCategory {
    # The one table of what each -Category means on each hub. Kind:
    #   Symbol   - per-symbol subscription (needs -Symbol), replayed after a reconnect
    #   Callback - subscription without arguments, replayed after a reconnect
    #   Stream   - server stream, re-opened after a reconnect
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateSet('mt4','mt5')][string] $Hub)

    $common = [ordered]@{
        Ticks      = @{ Kind = 'Symbol'; Subscribe = 'SubscribeToTicks';      Unsubscribe = 'UnsubscribeFromTicks';      What = 'the tick subscription' }
        TicksBatch = @{ Kind = 'Symbol'; Subscribe = 'SubscribeToTicksBatch'; Unsubscribe = 'UnsubscribeFromTicksBatch'; What = 'the tick batch subscription' }
        MarginCall = @{ Kind = 'Stream'; Stream = 'StreamMarginCallUpdates' }
    }
    if ($Hub -eq 'mt4') {
        $common['Trades']  = @{ Kind = 'Stream'; Stream = 'StreamTrades' }
        $common['Users']   = @{ Kind = 'Stream'; Stream = 'StreamUserUpdates' }
        $common['Symbols'] = @{ Kind = 'Stream'; Stream = 'StreamSymbolUpdates' }
    } else {
        $common['AllTicks'] = @{ Kind = 'Callback'; Subscribe = 'SubscribeToAllTicks'; Unsubscribe = 'UnsubscribeFromAllTicks'; What = 'the all-symbols tick subscription' }
        foreach ($name in 'Users', 'Deals', 'Orders', 'Positions', 'Symbols') {
            $common[$name] = @{ Kind = 'Callback'; Subscribe = "SubscribeTo$name"; Unsubscribe = "UnsubscribeFrom$name"; What = "the $($name.ToLowerInvariant()) subscription" }
        }
    }
    $common
}
