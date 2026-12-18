# MyWebApi — PowerShell SDK

[![PowerShell Gallery](https://img.shields.io/powershellgallery/v/MyWebApi?label=PowerShell%20Gallery)](https://www.powershellgallery.com/packages/MyWebApi)
[![Downloads](https://img.shields.io/powershellgallery/dt/MyWebApi?label=downloads)](https://www.powershellgallery.com/packages/MyWebApi)
[![CI](https://github.com/CPlugin/mywebapi.com-sdk-powershell/actions/workflows/ci.yml/badge.svg)](https://github.com/CPlugin/mywebapi.com-sdk-powershell/actions/workflows/ci.yml)

PowerShell 7.4 on .NET 8 client for the MyWebAPI.com trading-platform management API (v2): the full REST surface as idiomatic cmdlets, plus real-time streaming over SignalR.

The WebAPI works with MetaTrader 4 and MetaTrader 5 servers, so an administrator can script a broker's trade server from PowerShell on Windows, Linux or macOS without installing native platform libraries.

- Product and sign-up: <https://mywebapi.com>
- API reference: <https://cplugin.com/docs/webapi> · interactive: <https://cloud.mywebapi.com/swagger>
- Pricing: <https://cplugin.com/docs/pricing-and-terms>

> **Trademarks:** MetaTrader, MT4, MT5 and MetaQuotes are trademarks or registered trademarks of MetaQuotes Ltd. This is an independent client library, not affiliated with, endorsed by, or sponsored by MetaQuotes Ltd. All other trademarks are the property of their respective owners.

## What brokers do with it

Typical back-office tasks, each with the cmdlet that performs it. `$session` comes from `Connect-MyWebApi` and `$tp` is the trade platform id (see [Quickstart](#quickstart)); `$c = @{ Connection = $session; TradePlatform = $tp }` is splatted to keep the lines short.

**List open positions of a group** (MT4 `AdmTradesRequest`, MT5 `PositionRequestByGroup`):

```powershell
$c = @{ Connection = $session; TradePlatform = $tp }
Get-MT4AdmTradesRequest @c -Group real-usd -OpenOnly
Get-MT5PositionRequestByGroup @c -Mask 'real\*' -All |
    Format-Table login, symbol, volume, profit
```

**Stream trades in real time** (SignalR; the MT4 hub streams trades, ticks, account and symbol changes and margin calls):

```powershell
$rt = Connect-MT4Realtime -Session $session -TradePlatform $tp
Register-MT4Realtime -Connection $rt -Category Trades
Receive-MT4Realtime -Connection $rt -TimeoutSeconds 60 |
    Where-Object Method -eq 'StreamTrades' |
    ForEach-Object { '{0} #{1} {2} {3}' -f $_.Payload.kind, $_.Payload.order, $_.Payload.login, $_.Payload.symbol }
```

**Open an account from a CRM** (`UserRecordNew`, then `UserPasswordSet`):

```powershell
$user = Invoke-MT4UserRecordNew @c -IdempotencyKey $crmRequestId -Body @{
    login = 0; group = 'real-usd'; name = 'John Smith'; email = 'john@example.com'; leverage = 100 }
Invoke-MT4UserPasswordSet @c -Login $user.login -Body $newPassword
```

**Post a deposit or a withdrawal** (`TradeTransaction` balance operation; a negative amount withdraws):

```powershell
Invoke-MT4TradeTransaction @c -IdempotencyKey $paymentId -Body @{
    tradeTransactionType = 'BrBalance'; tradeCommand = 'Balance'
    orderBy = 1001; price = 500; comment = 'Deposit #8812' }
```

**Move an account to another group or change its leverage** (JSON Merge Patch, MT4 and MT5):

```powershell
Update-MT4UserRecord @c -Login 1001  -Body @{ group = 'real-vip'; leverage = 200 }
Update-MT5UserRecord @c -Login 50001 -Body @{ leverage = 200 }
```

**Read trade history for reports and statements** (`TradesUserHistory`, MT5 `DealRequestByGroup`):

```powershell
Get-MT4TradesUserHistory @c -Login 1001 -FromTime '2026-09-01T00:00:00Z' -ToTime '2026-10-01T00:00:00Z' |
    Export-Csv statement-1001.csv
Get-MT5DealRequestByGroup @c -Mask 'real\*' -All | Export-Csv deals.csv
```

**Watch margin levels** (cached snapshot of every account; the live stream is `Register-MT4Realtime -Category MarginCall`):

```powershell
Get-MT4MarginsGet @c |
    Where-Object { $_.level -gt 0 -and $_.level -lt 100 } |
    Format-Table login, group, balance, equity, margin, level
```

**Change symbol settings, for example swaps** (`SymbolConfig` on MT4, `SymbolRecord` on MT5):

```powershell
Update-MT4SymbolConfig @c -Symbol EURUSD -Body @{ swapLong = -6.1; swapShort = 1.2 }
Update-MT5SymbolRecord @c -Symbol EURUSD -Body @{ swapLong = -6.1; swapShort = 1.2 }
```

Every other endpoint (trading groups, server configuration, backups, journal, charts, news, plugins) has its own cmdlet — `Get-Command -Module MyWebApi` lists them; see also the [API reference](https://cplugin.com/docs/webapi).

## Install

The module is published to the [PowerShell Gallery](https://www.powershellgallery.com/packages/MyWebApi) — install it directly, no build step required:

```powershell
Install-Module MyWebApi -Scope CurrentUser
```

Update to the latest version later with `Update-Module MyWebApi`.

### Requirements

- **PowerShell 7.4 on .NET 8** (Windows, Linux, macOS) is the supported runtime for the packaged SignalR assemblies.
- The REST layer and realtime layer are loaded together; an incompatible bundled DLL is a clear import error, not a silently disabled feature. Use the exact supported runtime or a REST-only source tree with an empty lib/ directory.

## Credentials & environments

API keys and trade platforms are created and managed in the **CPlugin Toolbox**:

- Staging — [pre.toolbox.cplugin.com](https://pre.toolbox.cplugin.com)
- Production — [toolbox.cplugin.com](https://toolbox.cplugin.com)

`Connect-MyWebApi` takes a named environment preset (or explicit `-BaseUrl`/`-Authority` for a custom deployment):

| Preset | API base | Authority |
|--------|----------|-----------|
| `Staging` | `https://pre.mywebapi.com` | `https://pre.auth.cplugin.net` |
| `Production` | `https://cloud.mywebapi.com` | `https://auth.cplugin.net` |

## Quickstart

```powershell
Import-Module MyWebApi

# Connect once — the token is acquired and refreshed automatically. Keep the returned
# session when using more than one API target; every cmdlet accepts -Connection.
$secret = ConvertTo-SecureString $env:CPLUGIN_WEBAPI_CLIENT_SECRET -AsPlainText -Force
$session = Connect-MyWebApi -Environment Staging -ClientId $env:CPLUGIN_WEBAPI_CLIENT_ID -ClientSecret $secret

# Discover the trade platform id(s) your credentials can access.
$tp = (Get-MyWebApiTradePlatform -Connection $session)[0].id

Get-MT4UserRecordGet     -Connection $session -TradePlatform $tp -Login 42   # cached (pump) read
Get-MT4UserRecordRequest -Connection $session -TradePlatform $tp -Login 42   # live (manager) read
Get-MT4UsersRequest      -Connection $session -TradePlatform $tp -All        # follow every page

Disconnect-MyWebApi -Connection $session
```

If you have exactly one trade platform, `Get-MyWebApiTradePlatform` returns it directly; with several, pick the id you need. Omit -Connection only when deliberately using the optional default session.

Each connection validates HTTPS and same-origin OAuth discovery. HTTP is accepted only for an explicitly enabled loopback test endpoint (-AllowInsecureLoopback). Writes are never retried automatically; GET/HEAD/OPTIONS use only a bounded retry policy (see [Timeouts and retries](#timeouts-and-retries)).

## Cmdlet naming

The verb comes from the HTTP method (`Get`, `Invoke`, `Update`, `Set`, `Remove`); the noun is the platform (`MT4`/`MT5`) plus the API action name verbatim. Cached vs. live variants keep the API's own `Get`/`Request` suffix, so the cmdlets map one-to-one onto the REST endpoints. Discover them with:

```powershell
Get-Command -Module MyWebApi                 # everything
Get-Command -Module MyWebApi -Verb Get       # reads
Get-Help Get-MT4UserRecordGet -Full          # per-cmdlet help
```

A query parameter the API marks required is a Mandatory PowerShell parameter — for example `-Symbol` on `Get-MT4TradesGetBySymbol`, `-From`/`-To`/`-Logins` on the report windows, or `-Section`/`-Key` on `Get-MT5SettingGet`. PowerShell asks for it before anything is sent, so a missing value never reaches the server as a `Validation` error.

## Pagination

List endpoints accept `-Limit`/`-Cursor`, or `-All` to walk every page transparently:

```powershell
Get-MT4TradesGet -Connection $session -TradePlatform $tp -All | Where-Object { $_.profit -lt 0 }
```

## Timeouts and retries

Every REST cmdlet takes `-RequestTimeout` (seconds, 1–300): how long the server waits for the trading platform before it answers. It is sent as the `X-Request-Timeout` header. Set a default for a whole session with `Connect-MyWebApi -RequestTimeout`; a cmdlet's own value wins. Without either, the server applies the operation's default — trade 5 s, read 10 s, change 15 s, history/report 30 s, server maintenance 60 s (`Get-Help <cmdlet> -Parameter RequestTimeout` shows the value for each cmdlet).

The HTTP call itself waits longer than the server: the requested (or default) server timeout plus 30 s, so you get the server's answer rather than an ambiguous client-side abort. An `-HttpTimeoutSeconds` you set on `Connect-MyWebApi` is a hard cap for calls without an explicit `-RequestTimeout`.

When the platform does not answer in time, the cmdlet throws a terminating error. `FullyQualifiedErrorId` is `MyWebApiError,<code>`; `$_.TargetObject` (and `$_.Exception.Data`) carries `Code`, `Outcome` (the `X-Request-Outcome` response header), `Retryable`, `RequestTimeoutApplied`, `ActivityId`, `IdempotencyKey`, and a `Guidance` text that is also `$_.ErrorDetails.RecommendedAction`.

| Code | Outcome | Meaning | What to do |
|------|---------|---------|------------|
| `Timeout` | `not-started` | The call never reached the trade platform, read or write. Nothing was changed. | Safe to repeat; allow more time with `-RequestTimeout`. |
| `OutcomeUnknown` | `unknown` | A trade or change did not finish in time and **may still be applied**. | Never repeat blindly. Repeat with the **same** `-IdempotencyKey` to get the original result, or check the result first. |
| `OutcomeUnknown` | `in-progress` | A request with the same `Idempotency-Key` is still running; this repeat was not executed. | Repeat later with the same key. |
| `Busy` | `not-started` | Refused before it reached the platform. Nothing was changed. | Safe to repeat after a short pause. |
| `Validation` | — | HTTP 400/422, e.g. a malformed request or a timeout outside 1–300 s. A 422 also reports an `Idempotency-Key` that was reused with a different request, one bound to another caller, or a key state the server cannot resolve, and the original change may already have been applied. | For 400: fix the request. For 422: check the result of the original request or the server state before repeating; nothing is retried automatically. |
| `Forbidden` | — | HTTP 401/403: the credential lacks the right the operation needs. Nothing was changed. | Use a credential with that right. |
| `NotFound` | — | HTTP 404: the object does not exist or is not visible to this credential. Nothing was changed. | Check the identifier. |
| `Internal` | — | Any other non-2xx status (for example a 5xx from the host or a proxy). | A read is safe to repeat later; for a change, check its result first. |

A non-2xx answer is reported through the same terminating error as a v2 error envelope: `FullyQualifiedErrorId` is `MyWebApiError,<code>`, `TargetObject.HttpStatus` is the HTTP status, `TargetObject.ActivityId` is the server trace id (`traceId`, or `meta.activityId` of an envelope), and the server body is kept on `TargetObject.ProblemDetails` (ASP.NET ProblemDetails, with field errors in `TargetObject.ValidationErrors`) or `TargetObject.ServerEnvelope` (v2 envelope); an unparsed body is on `TargetObject.ResponseBodyText`.

If no HTTP response arrives at all within the deadline, the error id is `MyWebApiHttpTimeout` with `TargetObject.Source = 'client'`; for a write its `Outcome` is `unknown` and the same rule applies.

Retries: GET/HEAD/OPTIONS are retried automatically (at most `-MaxGetRetries`, default 2) on transport failures, HTTP 408/425/429/5xx and `Busy`; a `Timeout` is not retried automatically, because the platform is slow and only you know whether to wait longer. **Writes are never retried**, with or without an Idempotency-Key.

```powershell
$key = [guid]::NewGuid().ToString()
try {
    Invoke-MT4TradeTransaction -TradePlatform $tp -Body $order -IdempotencyKey $key -RequestTimeout 10
} catch {
    if ($_.TargetObject.Code -eq 'OutcomeUnknown') {
        Start-Sleep -Seconds 2
        # Same key: returns the original result instead of placing a second order.
        Invoke-MT4TradeTransaction -TradePlatform $tp -Body $order -IdempotencyKey $key
    } else { throw }
}
```

Real-time hub calls addressed to a trading platform (and the v2 hub connect) are failed by the server after 60 s; streams are not affected. `-RealtimeTimeoutSeconds` / `-TimeoutSeconds` above that therefore do not extend those calls.

## MT4 text encoding

MT4 v2 calls read and write 8-bit strings (names, comments, groups). By default the server uses the encoding configured on the trade platform connection. To choose another one for a call, pass `-Mt4TextEncoding` (for example `windows-1251` or `utf-8`); it is sent as the `X-MT4-Text-Encoding` header and applies to that call only, to the strings in the answer and to the strings you send. Only the MT4 v2 cmdlets that accept it have the parameter (`Get-Help <cmdlet> -Parameter Mt4TextEncoding`); MT5 cmdlets and v1 calls ignore the header and never receive it.

Set a default for a whole session with `Connect-MyWebApi -Mt4TextEncoding`; a cmdlet's own value wins, and with neither no header is sent.

```powershell
$session = Connect-MyWebApi -Environment Production -ClientId $id -ClientSecret $secret -Mt4TextEncoding windows-1251
Get-MT4UserRecordGet -Connection $session -TradePlatform $tp -Login 42                          # decoded as windows-1251
Get-MT4UserRecordGet -Connection $session -TradePlatform $tp -Login 42 -Mt4TextEncoding utf-8   # this call as utf-8
```

The module does not check the name: an empty or unsupported name (UTF-16 and UTF-32 are not supported) is refused by the server with the `Validation` error, and there is no fallback to another encoding. The header is part of the `-IdempotencyKey` check: the same key with a different encoding is refused as a `Conflict`.

## Real-time streaming

```powershell
$rt = Connect-MT4Realtime -Session $session -TradePlatform $tp

# Ticks use subscribe + callback (needs a symbol); trades, users, symbols and margin calls are server streams.
Register-MT4Realtime -Connection $rt -Category Ticks -Symbol EURUSD
Register-MT4Realtime -Connection $rt -Category Trades, Users, Symbols, MarginCall

Receive-MT4Realtime -Connection $rt -TimeoutSeconds 30 |
    Where-Object Method -eq 'OnTick' |
    ForEach-Object { '{0}  bid={1} ask={2}' -f $_.Payload.symbol, $_.Payload.bid, $_.Payload.ask }

Unregister-MT4Realtime -Connection $rt -Symbol EURUSD
Disconnect-MT4Realtime -Connection $rt
```

`Receive-*Realtime` keeps returning items while they arrive and returns once none has arrived for `-TimeoutSeconds` (or the connection ends); it is a wait for the next item, not a total duration. To stop earlier, end the pipeline with `Select-Object -First <n>` or press Ctrl+C.

MT5 exposes the same shape via `Connect-MT5Realtime` / `Register-MT5Realtime` / `Receive-MT5Realtime` / `Unregister-MT5Realtime` / `Disconnect-MT5Realtime`; `Register-MT5Realtime -Category Ticks -Symbol EURUSD` starts the MT5 tick feed.

Both hubs can batch ticks instead of pushing one event per tick. `-IntervalMs` is the longest a tick waits for its batch, `-MaxBatchSize` the maximum ticks in one payload:

```powershell
$rt = Connect-MT5Realtime -Session $session -TradePlatform $tp
Register-MT5Realtime -Connection $rt -Category TicksBatch -Symbol EURUSD -IntervalMs 500 -MaxBatchSize 100

Receive-MT5Realtime -Connection $rt -TimeoutSeconds 30 |
    Where-Object Method -eq 'OnTicksBatch' |
    ForEach-Object { '{0}  {1} ticks, last bid={2}' -f $_.Payload.symbol, $_.Payload.ticks.Count, $_.Payload.ticks[-1].bid }

Unregister-MT5Realtime -Connection $rt -Category TicksBatch -Symbol EURUSD
Disconnect-MT5Realtime -Connection $rt
```

While a symbol is subscribed to batches its per-tick `OnTick` events are not delivered; the two subscriptions are separate, so both can exist for one symbol. `Unregister-*Realtime -Category Ticks` (default) or `TicksBatch` stops one of them and keeps the connection open.

### What you can stream

| Platform | `-Category` | Delivers (`Method`) | Needs |
|---|---|---|---|
| MT4 | `Ticks` | `OnTick` per tick | `-Symbol` |
| MT4 | `TicksBatch` | `OnTicksBatch` per symbol | `-Symbol`, `-IntervalMs`, `-MaxBatchSize` |
| MT4 | `AllTicks` | `OnTicks`, batched ticks of every symbol | |
| MT4 | `TicksOHLC` | `OnTicksOHLC`, candles of every symbol that ticked | `-PeriodSeconds` (1-60, default 60) |
| MT4 | `MarginUpdates` | `OnMarginUpdate`, margin of accounts | |
| MT4 | `OnlineUpdates` | `OnOnlineUpdate`, an account went online or offline | |
| MT4 | `SymbolsPush` | `OnSymbolUpdate`, a symbol was added, changed or removed | |
| MT4 | `TicksStream` | `StreamTicks` stream items | `-Symbol` (optional: every symbol) |
| MT4 | `AllTicksStream` | `StreamAllTicks` stream items | |
| MT4 | `Trades`, `Users`, `Symbols`, `MarginCall` | `StreamTrades`, `StreamUserUpdates`, `StreamSymbolUpdates`, `StreamMarginCallUpdates` | |
| MT5 | `Ticks` | `OnTick` per tick | `-Symbol` |
| MT5 | `TicksBatch` | `OnTicksBatch` per symbol | `-Symbol`, `-IntervalMs`, `-MaxBatchSize` |
| MT5 | `AllTicks` | `OnTick` for every symbol | |
| MT5 | `TicksStream` | `StreamTicks` stream items | `-Symbol` (optional: every symbol) |
| MT5 | `MarginCall` | `StreamMarginCallUpdates` stream items | |
| MT5 | `Users`, `Deals`, `Orders`, `Positions`, `Symbols` | `OnUser`, `OnDeal`, `OnOrder`, `OnPosition`, `OnSymbol` (and their `Clean` and `Sync` companions) | |

`Unregister-*Realtime` stops the callback subscriptions (the table rows that name a `Method` starting with `On`); a stream runs until the connection is closed. On MT4 `Symbols` is the stream of symbol changes and `SymbolsPush` the push subscription of the same changes.

### Reconnect, resubscribe and gaps

The SDK reconnects, re-subscribes and resumes; the server does not replay events from the outage, so re-read the current state over REST after `Reconnected`.

A lost connection is re-opened automatically (after 0 s, 2 s, 10 s, 30 s, then every 30 s until `Disconnect-*Realtime`), each time with a fresh access token. The subscriptions you made with `Register-*Realtime` are repeated on the new connection and the server streams are re-opened, so `Receive-*Realtime` keeps returning events without any action from you. Pass `-NoReconnect` to `Connect-*Realtime` to turn this off.

Payloads are the trade server's records in full: every field the event carries reaches you, in the server's own casing and JSON form. Credentials travel with the account record (`password`, `passwordInvestor`, `otpSecret`, `phonePassword`, `secureReserved` and the other binary fields), byte fields are Base64 text (`convReserv`, `reserved2`, `unused`, `apiData`) and the symbol session calendar is a list of weekdays, each holding a list of open/close windows (`sessions` on MT4, `sessionQuote`/`sessionTrade` on MT5). The reserved blocks arrive too, exactly as the trade server stores them: `reserved` (26 words) of every MT5 tick, `align` (7 words) of every MT4 session window, and the reserved words of the MT4 user and symbol records. Values the contract publishes as text stay text: `gatewayId` of `externalAccounts` and `visitorID` of the account record are decimal strings that carry the whole unsigned 64-bit range, `bits` of `apiData` is 16 lowercase hexadecimal digits, and an account number in an external system is not trimmed or interpreted.

Enum values arrive by name; numbers from older servers are accepted too and shown as names: MT4 `kind` of `StreamTrades`, `StreamUserUpdates`, `StreamSymbolUpdates` and `OnSymbolUpdate`, `cmd`, `state`, `reason` and `activationType` of `StreamTrades`, `tradeMode`, `profitCalculationMode`, `symbolExecMode`, `swapType`, `gtcMode` and `marginCalculationMode` of the symbol records, `controllingType` and `levelType` of the margin records, and `type` of `OnOnlineUpdate`; MT5 `kind` of `OnUser`, `OnDeal`, `OnOrder`, `OnPosition` and `OnSymbol`. A value that is not known (an unknown name, a number that is not a member) is returned as it arrived, so a newer server never breaks the stream. Free-text fields are never read as enums: an account `state` stays the region name the server stored.

Besides the hub events, `Receive-*Realtime` returns status items you can react to:

| Method | Meaning | Payload |
|---|---|---|
| `Reconnecting` | a reconnect attempt starts | `attempt`, `delayMilliseconds`, `error` (why the last attempt failed) |
| `Reconnected` | the connection is back and the subscriptions are repeated | `attempt`, `generation` |
| `ResubscribeFailed` | the server refused one repeated subscription (the rest are repeated) | `method`, `arguments`, `error` |
| `ItemsDropped` | events arrived faster than they were read and were discarded | `dropped`, `totalDropped` |
| `Closed` | the connection ended and will not be re-opened | `reason` |

**The server does not replay events that happened while the connection was down.** After `Reconnected`, read the current state over REST (open trades, users, symbols) before you trust the stream again:

```powershell
Receive-MT5Realtime -Connection $rt -TimeoutSeconds 30 | ForEach-Object {
    if ($_.Method -eq 'Reconnected') { $positions = Get-MT5PositionGetByGroup -TradePlatform $tp -Mask '*' }   # reconcile
    else { $_ }
}
```

### MT5 users, deals, orders, positions and symbols

```powershell
$rt = Connect-MT5Realtime -Session $session -TradePlatform $tp
Register-MT5Realtime -Connection $rt -Category Orders, Positions

Receive-MT5Realtime -Connection $rt -TimeoutSeconds 30 |
    Where-Object Method -in 'OnOrder', 'OnPosition' |
    ForEach-Object { '{0}  {1}' -f $_.Method, $_.Payload.kind }   # Added, Updated or Deleted
```

`-Category AllTicks` delivers the ticks of every symbol as `OnTick` without a `-Symbol`. `-Category Users` delivers `OnUser`, `Deals` `OnDeal` and `OnDealClean`, `Orders` `OnOrder`, `OnOrderClean` and `OnOrderSync`, `Positions` `OnPosition`, `OnPositionClean` and `OnPositionSync`, `Symbols` `OnSymbol` and `OnSymbolSync`. A `Clean` event says that all cached records of one login were dropped; a `Sync` event says the trade server finished pushing a full snapshot. `Unregister-MT5Realtime -Category Orders` stops one of them.

## Examples

Runnable scripts live in [`examples/`](examples/):

- `01-connect-and-read.ps1` — connect, discover a platform, read (cached / live / paged)
- `02-realtime-ticks.ps1` — stream live ticks
- `03-trading-terminal.ps1` — live prices + open/close an order (dry-run by default; `-Live` places real orders)
- `04-mt5-deals-and-positions.ps1` — MT5 deals and positions as they happen, until Ctrl-C

Copy `.env.example`, fill in your `CPLUGIN_WEBAPI_CLIENT_ID` / `CPLUGIN_WEBAPI_CLIENT_SECRET`, and run any example.

## Development (from source)

You only need this to work on the SDK itself — consumers install from the Gallery. The repository `global.json` pins the build SDK to .NET 8.0.425 with SDK roll-forward disabled; `dotnet --version` must report `8.0.425` before running the build.

```bash
git clone https://github.com/CPlugin/mywebapi.com-sdk-powershell
cd mywebapi.com-sdk-powershell
dotnet --version   # 8.0.425, selected from global.json
./build.ps1        # restore SignalR lib, regenerate cmdlets, lint (PSScriptAnalyzer), test (Pester)
```

REST cmdlets are generated from `spec/v2.json`; the real-time layer and session/auth are hand-written. See `PUBLISHING.md` for the release process.

## License

MIT — see [`LICENSE`](LICENSE).
