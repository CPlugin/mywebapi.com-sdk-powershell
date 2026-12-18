# Changelog

All notable changes to the `MyWebApi` PowerShell module. The module follows [semver](https://semver.org/); while it is at `0.x`, a minor release may contain breaking changes.

## [0.12.0] - 2026-12-18

Regenerated from the WebAPI v2 specification of 18.12.2026 (the same 453 paths and 456 generated cmdlets; 469 exported functions).

### Added

- `-Currency` on `Get-MT5ExposureGet`, `Get-MT5ExposureGetAll`, `Get-MT5SummaryGet` and `Get-MT5SummaryGetAll`: the currency the report is expressed in, for example `Get-MT5ExposureGetAll -Currency EUR`. Without it the manager's current currency is used, as before.
- The MT5 exposure and summary records returned by these calls carry a `currency` field naming the currency of the figures.

### Changed

- The specification now describes 64-bit identifiers (logins, tickets, deal and order ids and similar) as unsigned 64-bit integers. Parameters that take them stay `[long]` or `[long[]]`, so no script needs a change; a value is a positive number that fits a signed 64-bit integer.
- The specification describes bearer-token authentication in its standard form. The module still obtains the token by client credentials and sends `Authorization: Bearer <token>` exactly as before; sign-in is unchanged.
- Descriptions are refreshed: a request carries at most 1,000 identifiers, every paged v2 answer carries `meta.paging`, an MT4 user record update answers `Conflict` when the record changed in the meantime, and the report currency is explained. `Invoke-MT5LicenseCheck` now documents a 10 s default timeout for a read (it was described as a 15 s change).

## [0.11.0] - 2026-12-18

Regenerated from the WebAPI v2 specification of 18.12.2026 (the same 453 paths and 456 generated cmdlets; 469 exported functions). MT4 v2 calls can now choose the text encoding of the 8-bit strings they read and write.

### Added

- `-Mt4TextEncoding` on the 175 MT4 v2 cmdlets whose operation accepts it, for example `Get-MT4UserRecordGet -Login 42 -Mt4TextEncoding windows-1251`. It is sent as the `X-MT4-Text-Encoding` header and applies to that call only, in both directions: strings in the answer are decoded with it and strings you send are encoded with it. Without it the encoding configured on the trade platform connection is used, as before.
- `Connect-MyWebApi -Mt4TextEncoding <name>` sets a default for a whole session (also for a session passed with `-Connection`). It is sent on those MT4 v2 calls only, never on MT5 or v1 calls, and a cmdlet's own `-Mt4TextEncoding` wins. Without either, no header is sent.
- The module does not check the name. The server answers `Validation` for an empty or unsupported name (UTF-16 and UTF-32 are not supported) and does not fall back to another encoding. The header is part of the `-IdempotencyKey` check: the same key sent with a different encoding is refused as a `Conflict` instead of replaying the first answer.

### Changed

- The specification now lists the production host (`https://cloud.mywebapi.com`) and the sandbox (`https://pre.mywebapi.com`). The module's addresses are unchanged: `-Environment Production` and `-Environment Staging` still point at those same hosts, and `-BaseUrl` is used as given.

## [0.10.0] - 2026-12-15

Regenerated from the WebAPI v2 specification of 15.12.2026 (453 paths, 456 generated cmdlets, 469 exported functions). The v2 records publish their reserved blocks and platform identifiers, and the real-time payloads follow the expanded records: an account record carries its credentials, a trade record its conversion and API data, and a symbol record its whole session calendar.

### Added

- `Get-MT5GroupSymbols`: the symbol settings of an MT5 group (`GET /api/v2/MT5/{tradePlatform}/GroupSymbols/{group}`).

### Changed

- The v2 records publish what the trade platform keeps for the account, deal, order, position, symbol and tick: `apiData` (per-application entries of `appId`, `id` and `bits`), `reserved2`, the MT4 symbol-session `align` block, the MT5 market-tick `reserved` block, and the MT5 account `externalAccounts` (each `gatewayId` a decimal string carrying the whole unsigned 64-bit range and an opaque account string), `visitorID` (the same decimal string form), `limitOrders` and `limitPositionsValue`. Values published as text stay that exact text; the same fields are returned by the real-time payloads.
- `Invoke-MT4BackupRestoreUsers` takes the extended restore record of the operation: `apiData` (16 bytes, Base64), `reserved2` (16 bytes, Base64), `unused` (40 bytes, Base64), and `enable`, `enableReadOnly` and `enableReserved` as the raw platform integers. The body is sent unchanged; the field descriptions come from the specification.
- `Get-MT4SymbolInfoUpdated` is described as the list of latest symbol records (cached).
- `Get-MT4NewsGet`, `Get-MT4NewsTopicGet` and `Get-MT4NewsBodyGet` return news topics with the record's body fields: `body` (the text the record carries, `null` when it carries none), `bodyState` (always present, by name: `NotReported`, `NotIncluded`, `Available` or `Malformed`) and `reportedBodyByteLength` (the length the record declared, `null` when it declared none). `Available` with an empty `body` is a genuinely empty message; the other states do not confirm an empty body. `Get-MT4NewsBodyGet` answers `NotFound` when no cached body exists. The two news reads are now described as listing and getting news topics.
- The `-RequestTimeout` help of every cmdlet whose operation documents both timeout outcomes names both, taken from the operation description: `X-Request-Outcome: unknown` answers `OutcomeUnknown` and the operation may still be completed or applied (check the result, or repeat with the same `-IdempotencyKey`), while `X-Request-Outcome: not-started` answers `Timeout`, nothing was changed and the request is safe to repeat. This covers every write and the reads that consume what they return (`Get-MT4UsersSyncRead`, `Get-MT4TradesSyncRead`), whose former wording promised a safe repeat.

- `Receive-MT4Realtime` and `Receive-MT5Realtime` document what a payload now contains: the trade server's record in full, in the server's own casing and JSON form, credentials included, byte fields as Base64 text (`convReserv`, `reserved2`, `unused`, `apiData`) and the session calendar as a list of weekdays each holding a list of open/close windows (`sessions` on MT4, `sessionQuote`/`sessionTrade` on MT5). No field is filtered from a payload.
- The reserved blocks are returned with the records: `reserved` (26 words) of an MT5 tick, `align` (7 words) of an MT4 session window, and the reserved words of the MT4 user and symbol records. Fields the contract publishes as text stay that exact text: `gatewayId` of `externalAccounts` and `visitorID` of the account record are decimal strings carrying the whole unsigned 64-bit range, `bits` of `apiData` is 16 lowercase hexadecimal digits, and an external account number is not trimmed or interpreted.

### Fixed

- More enum fields are presented by name when an older server sends them as numbers: MT4 `state`, `reason` and `activationType` of `StreamTrades` (the negative rollback codes included) and `profitCalculationMode`, `symbolExecMode`, `swapType`, `gtcMode` and `marginCalculationMode` of the symbol records. Before, those fields kept the raw number. Names sent by a current server are accepted in any letter case, and an unknown value is still returned as it arrived.
- A 422 is no longer described as a request the server refused before doing anything: the guidance now says that it also reports an `Idempotency-Key` reused with a different request, one bound to another caller or a key state the server cannot resolve, that the original change may already be applied, and that the caller checks the result or the server state before repeating. The SDK still never retries a 422 automatically and a write stays one-shot.
- A payload nested deeper than 20 levels no longer fails to parse with a JSON conversion error, which ended `Receive-*Realtime` mid-stream; the limit is now 100 levels, above any record the hubs send. The symbol session calendars nest two levels.

## [0.9.0] - 2026-12-15

Regenerated from the WebAPI v2 specification of 15.12.2026 (452 paths, 455 generated cmdlets, 468 exported functions). The REST surface changes; the real-time layer is unchanged.

### Changed

- **Breaking:** the 28 `Cfg*` write cmdlets (`Invoke-MT4CfgDelete*`, `Invoke-MT4CfgShift*`, `Invoke-MT4CfgUpdate*`) no longer take the row position as a mandatory `-Pos` path parameter. They take the record identity fields declared by the operation instead: for example `-Symbol` for symbols, `-Login` for managers, `-Group` for groups, `-Server` for data servers, `-Name` for symbol groups, `-Year`/`-Month`/`-Day`/`-From`/`-Symbol` for holidays, `-IpFrom`/`-IpTo`/`-Action` for access rules, `-Source` for gateway markup, `-Id` for gateway accounts, `-File`/`-Name` for plugins and `-Company` for LiveUpdate services. Scripts that passed `-Pos` must switch to those parameters.
- **Breaking:** `Invoke-MT5SelectedDelete`, `Invoke-MT5SelectedDeleteAll` and `Invoke-MT5SelectedDeleteBatch` require the new `-ConfirmQuery` switch. The server refuses the call without `confirm=true`, because the selected-symbol list belongs to the platform's single connection and is read by every caller and streaming subscriber.
- **Breaking:** `Invoke-MT5SelectedShift` is removed. The server no longer exposes the selected-record shift operation because it depended on shared server state; the other `Invoke-MT5Selected*` cmdlets keep their names and parameters.
- Ten MT5 reads now default to a 30 s server timeout, like history and reports, instead of 10 s: `Get-MT5OrderGetByLogins`, `Get-MT5OrderGetBySymbol`, `Get-MT5OrderGetByTickets`, `Get-MT5PositionGetByLogins`, `Get-MT5PositionGetBySymbol`, `Get-MT5PositionRequestByLogins`, `Get-MT5PositionRequestByLoginsSymbol`, `Get-MT5UserAccountGetByLogins`, `Get-MT5UserGetByGroup` and `Get-MT5UserGetByLogins`. Without `-RequestTimeout` the HTTP deadline therefore grows by 20 s for these calls; the help of each cmdlet states the new default.
- Mail records returned by `Get-MT4MailsRequest` carry two new fields. `bodyState` says what the server proved about the body: `Available` with an empty `body` is a genuinely empty message, while `NotReported` and `NotIncluded` mean no body text was published and do not confirm an empty body; `Malformed` does not occur in a successful answer. `reportedBodyByteLength` is the raw declared body length for diagnostics, `null` when no native record supplied one, and must not be used to infer `bodyState`.
- **Breaking:** the 50 query parameters the specification marks required are now Mandatory PowerShell parameters, so a call that omitted one fails at binding time instead of reaching the server and returning `Validation`. The affected calls cover report and history windows (`Get-MT4DailyReportsRequest`, `Get-MT4DailyReportsRequestEx`, `Get-MT4ReportsRequest`, `Get-MT4PerformanceRequest` `-From`/`-To`/`-Logins`), symbol lookups (`Get-MT4SymbolInfoGet`, `Get-MT4TradesGetBySymbol` `-Symbol`), MT5 groups and geo (`Get-MT5ClientRequestByGroup` `-Groups`, `Get-MT5GeoResolve` `-Address`, `Get-MT5GeoResolveBatch` `-Addresses`), the MT5 logger window (`Get-MT5LoggerServerRequest` `-From`/`-To`), settings (`Get-MT5SettingGet`, `Invoke-MT5SettingDelete` `-Section`/`-Key`), `Get-MT5SymbolExist` `-Group`, tick history (`Get-MT5TicksHistory`, `Get-MT5TickHistoryRequestRaw`, `Invoke-MT5TickHistoryReplace` `-From`, and `-To` where the window closes), `Invoke-MT5ChartReplace` `-From`/`-To`, and the `CfgDelete*`/`CfgShift*`/`CfgUpdate*` identity fields listed above.
- MT5 color fields are 64-bit integers in the contract: `color` and `colorBackground` of a symbol record, and `color` of a user record and of the user add/update requests. A value above the 32-bit range is no longer described as out of range.
- A non-2xx HTTP answer from the API host is now reported through the same terminating error as a v2 error envelope instead of a raw transport exception. The status maps to the error taxonomy — 400/422 to `Validation`, 401/403 to `Forbidden`, 404 to `NotFound`, any other status to `Internal` — and the server body is preserved: `TargetObject.HttpStatus` carries the status, `ActivityId` the trace id (`traceId` or `meta.activityId`), `ProblemDetails` the ASP.NET ProblemDetails with field errors in `ValidationErrors`, `ServerEnvelope` a v2 envelope, and `ResponseBodyText` an unparsed body.
- `Get-MT4TickInfoLast` and `Get-MT4TickInfoLastBySymbol` return the last tick actually observed for each symbol, served from the platform's stored newest quote instead of a fresh snapshot of the trade server's latest batch. A live symbol answers the same last bid/ask on every call instead of alternating between a tick and `OutcomeUnknown`; the all-symbols call returns one entry per symbol, sorted by symbol name and never repeated, and an empty list means no quote has been observed yet rather than a failed read. A symbol with no observed quote answers `NotFound`. The stored value is the newest quote seen on the connection and can lag the trade server by a moment; for sub-second prices use the SignalR tick stream.
- Operation summaries and body descriptions follow the refreshed specification (for example partial group and symbol updates keep omitted fields and refuse unknown fields and explicit nulls).

## [0.8.0] - 2026-12-02

Real-time parity with the v2 hubs. The REST surface is unchanged.

### Added

- `Register-MT4Realtime` categories: `AllTicks` (`OnTicks`, ticks of every symbol), `TicksOHLC` with `-PeriodSeconds` (1-60, default 60; `OnTicksOHLC` candles), `MarginUpdates` (`OnMarginUpdate`), `OnlineUpdates` (`OnOnlineUpdate`), `SymbolsPush` (`OnSymbolUpdate`, the push form of the changes `Symbols` streams), `TicksStream` and `AllTicksStream` (server streams of ticks). `Unregister-MT4Realtime -Category` removes `AllTicks`, `TicksOHLC`, `MarginUpdates`, `OnlineUpdates` and `SymbolsPush`; `-Symbol` is now required only for `Ticks` and `TicksBatch`.
- `Register-MT5Realtime -Category TicksStream` (server stream of ticks, one symbol or all) next to the existing `MarginCall` stream.
- All new subscriptions are repeated after a reconnect, and the new streams are re-opened, like the existing ones.
- The enum fields of the new events are returned by name: `kind` and `tradeMode` of `OnSymbolUpdate`, `type` of `OnOnlineUpdate` (`Add`, `Delete`, `Update`, `ChangeGrp`), and `controllingType` and `levelType` of each record in `OnMarginUpdate.margins`.
- Example `examples/04-mt5-deals-and-positions.ps1`: MT5 deals and positions as they happen, one line per event, stops cleanly on Ctrl-C.
- README: a table of everything that can be streamed per platform.

### Changed

- `AllTicks` now exists on both hubs; on MT4 it delivers `OnTicks` batches, on MT5 `OnTick` per tick.
- The examples read the credentials from `CPLUGIN_WEBAPI_CLIENT_ID` and `CPLUGIN_WEBAPI_CLIENT_SECRET` (the names used by the website and the guide); `.env.example` and the e2e harness follow, and the e2e harness still accepts the old `WEBAPI_CLIENT_ID` / `WEBAPI_CLIENT_SECRET`.

### Fixed

- Printing a session no longer shows its access token. `Connect-MyWebApi` returns the session, and a script that did not assign the result (the examples' own `Connect-FromEnv` among them) printed it to the console with `AccessToken` in plain text; so did printing a realtime connection, which carries the session. The default view of a session now lists `BaseUrl`, `Authority`, `ClientId`, `Scope`, `DefaultTradePlatform` and `ExpiresAt`, and inside another object it shows as `MyWebApi session (<BaseUrl>)`. The token is still available as `$session.AccessToken` and in `Format-List *`.
- `Receive-MT4Realtime` help now describes `-TimeoutSeconds`, as `Receive-MT5Realtime` did: it is how long to wait for the next item, not a total duration, so the cmdlet keeps returning items while they arrive. `examples/02-realtime-ticks.ps1` said "Stream 10 seconds of ticks" and ran for as long as ticks kept coming; it now prints the next 20 ticks (`Select-Object -First 20`).

## [0.7.1]

### Changed

- The enum fields of the v2 real-time payloads are returned by name. Servers up to now send them as numbers; a later server release sends names, and both forms are accepted, in any letter case. Fields: MT4 `StreamTrades` `kind` (`Added`, `Updated`, `Deleted`) and `cmd` (`Buy`, `Sell`, `BuyLimit`, `SellLimit`, `BuyStop`, `SellStop`, `Balance`, `Credit`); `StreamUserUpdates` `kind`; `StreamSymbolUpdates` `kind` and `tradeMode` (`No`, `Close`, `Full`); `StreamMarginCallUpdates` `controllingType` (`Percent`, `Currency`) and `levelType` (`Ok`, `MarginCall`, `StopOut`); and the MT5 `kind` of `OnUser`, `OnDeal`, `OnOrder`, `OnPosition` and `OnSymbol` from 0.7.0.
- A value that is not known (a number out of range, an unknown name) is returned exactly as it arrived, so a newer server never breaks the stream.
- Compatibility: scripts that compared these fields with numbers must compare with the names; no cmdlet, parameter or other field changes.

## [0.7.0]

Real-time resilience and MT5 push events. The REST surface is unchanged.

### Added

- Automatic reconnect for `Connect-MT4Realtime` and `Connect-MT5Realtime`, on by default (`-NoReconnect` turns it off). After a lost connection the module retries after 0 s, 2 s, 10 s, 30 s and then every 30 s until `Disconnect-*Realtime`. Every attempt asks the session for a fresh access token, so a token that expired while the connection was down is renewed.
- Subscriptions survive a reconnect: every `Register-*Realtime` subscription (per-symbol ticks and batched ticks, and the new MT5 categories) is remembered and repeated on the new connection before `Reconnected` is returned; `Unregister-*Realtime` forgets it. Server streams (`Trades`, `Users`, `Symbols` and `MarginCall` on MT4, `MarginCall` on MT5) are re-opened and keep feeding the same `Receive-*Realtime` output.
- Status items in the `Receive-MT4Realtime` / `Receive-MT5Realtime` output: `Reconnecting` (`attempt`, `delayMilliseconds`, `error`), `Reconnected` (`attempt`, `generation`), `ResubscribeFailed` (`method`, `arguments`, `error`: the server refused one repeated subscription, the others are still repeated), `ItemsDropped` (`dropped`, `totalDropped`) and `Closed` (the connection ended and will not be re-opened).
- `Register-MT5Realtime -Category AllTicks` (and `Unregister-MT5Realtime -Category AllTicks`) — the ticks of every symbol of the platform as `OnTick`, without naming symbols; repeated after a reconnect like the other subscriptions.
- `Register-MT5Realtime -Category Users, Deals, Orders, Positions, Symbols` and the matching `Unregister-MT5Realtime` categories. `Receive-MT5Realtime` returns `OnUser`, `OnDeal`, `OnDealClean`, `OnOrder`, `OnOrderClean`, `OnOrderSync`, `OnPosition`, `OnPositionClean`, `OnPositionSync`, `OnSymbol` and `OnSymbolSync`. The `kind` of the change events is returned as its name (`Added`, `Updated`, `Deleted`, and `Archived`, `Restored` for users); the server currently sends it as a number, and a name on the wire is accepted too.

### Changed

- Items that arrive faster than they are read are still dropped when the 1024-item queue stays full, but the loss is no longer silent: it is counted, one `ItemsDropped` item is returned and a warning is written.
- `Unregister-*Realtime -Category` accepts several values.

### Notes

- The server does not replay events that happened while a connection was down. After `Reconnected`, reconcile with the REST reads (open trades, users, symbols) before trusting the stream.
- A connection that was closed by `Disconnect-*Realtime` is never re-opened.

## [0.6.1]

### Fixed

- Release re-cut: `MyWebApi.Sdk` 0.6.0 did not reach nuget.org while `MyWebApi.Sdk.Models` 0.6.0 did, so the four SDKs move to 0.6.1 together. The API surface is identical to 0.6.0.

## 0.6.0

Regenerated from the refreshed WebAPI v2 specification of 24.11.2026 (453 paths, 456 generated cmdlets, 469 exported functions — the same surface as 0.5.1, no cmdlet added, removed or renamed).

### Changed

- `MT5ConSubscription` carries `priceCost` — the real cost of the subscription, the amount the client is actually charged — next to `price` and `priceCurrency`. Returned by `Get-MT5SubscriptionCfgGet` and the other configuration reads, and accepted on input.
- `MT5SubscriptionHistory` carries `time` — the time of the subscription action, in seconds since 1970-01-01. Returned by `Get-MT5SubscriptionHistoryRequest` and the other history reads, and accepted on input.
- The sandbox server (`https://pre.mywebapi.com`) is listed in the specification before production, and the tag and `TickStream` descriptions now point to the published history page instead of a repository file.

### Notes

- A request body stays a free-form hashtable or `[pscustomobject]`; the new fields need no module change, only the regenerated help text reflects the specification.

## 0.5.1

Regenerated from the refreshed WebAPI v2 specification of 23.11.2026 (453 paths, 456 generated cmdlets, 469 exported functions — the same surface as 0.5.0, no cmdlet added, removed or renamed).

### Changed

- Subscription models in the specification are typed enumerations instead of integer codes: `MT5ConSubscription` (`type`, `controlMode`, `periodMode`, `periodFreeMode`, `flags`) and `MT5ConSubscriptionSymbol` (`level`, `tickHistory`), `MT5Subscription` (`status`, `flags`) and `MT5SubscriptionHistory` (`action`). Each is sent and returned by name — for example `periodMode = 'Monthly'`, `level = 'RealtimeLevel2'`, `status = 'Active'`, `flags = 'FreePeriod'` — and the numeric value is still accepted on input. The flag values (`MT5ConSubscriptionFlags`, `MT5SubscriptionFlags`) are written as the names of the set bits joined by `, `, `None` when none is set.
- `MT5MarketTickStat` carries the price Greeks: `priceGreeksDelta`, `priceGreeksTheta`, `priceGreeksGamma`, `priceGreeksVega`, `priceGreeksRho`, `priceGreeksOmega` and `priceSensitivity`. The cmdlets pass the response through unchanged, so `Get-MT5TickStat` shows them without a code change.
- News time is the wall-clock time of the trade server in both directions: `MT5News.time` and `MT5NewsSendRequest.time` are returned and expected without a zone offset, in the server's time zone, and the previous "in UTC" wording is gone.
- Per-operation default `-RequestTimeout` follows the refreshed specification: reads now default to 30 s (was 10 s, "history or report" category), trade operations to 5 s (was 15 s).

### Notes

- A request body stays a free-form hashtable or `[pscustomobject]`; the new fields and enum names need no module change, only the regenerated help text reflects the specification.

## 0.5.0

Regenerated from the extended WebAPI v2 specification of 23.11.2026 (440 paths on the x64 deployment, plus the 13 MT4 x86 sidecar paths kept in the vendored spec — 453 paths, 456 generated cmdlets, 469 exported functions). Every cmdlet of 0.4.0 keeps its name and parameters; the release is additive.

### Added

- MT5 users and client records: `Get-MT5UserCertGet`, `Invoke-MT5UserCertConfirm`, `Invoke-MT5UserCertUpdate`, `Invoke-MT5UserCertDelete`, `Get-MT5UserExternalGet`, `Get-MT5UserExternalRequest`, `Invoke-MT5UserExternalSync`, `Get-MT5UserGroup`, `Get-MT5UserLogins`, `Get-MT5UserRequestArray`, `Get-MT5UserRequestByLogins`, `Get-MT5UserAccountGetByGroup`, `Get-MT5UserAccountGetByLogins`, `Get-MT5UserAccountRequestArray`, `Get-MT5UserAccountRequestByLogins`, `Invoke-MT5UserBalanceCheck`, `Invoke-MT5UserBalanceCheckBatch`, `Invoke-MT5UserUpdateBatch`, `Invoke-MT5UserUpdateBatchArray`, `Invoke-MT5UserDeleteBatch`; clients: `Get-MT5ClientRequestByGroup`, `Get-MT5ClientRequestHistory`, `Get-MT5ClientUserRequest`, `Invoke-MT5ClientUpdate`, `Invoke-MT5ClientAddBatch`, `Invoke-MT5ClientAddBatchArray`, `Invoke-MT5ClientUpdateBatch`, `Invoke-MT5ClientUpdateBatchArray`, `Invoke-MT5ClientDeleteBatch`, `Invoke-MT5ClientUserAddBatch`, `Invoke-MT5ClientUserDelete`, `Invoke-MT5ClientUserDeleteBatch`.
- MT5 CRM documents: comments (`Get-MT5CommentRequest`, `...ByClient`, `...ByDocument`, `Invoke-MT5CommentAdd/Update/Delete` and batch variants), documents (`Get-MT5DocumentRequest`, `...ByClient`, `...History`, `Invoke-MT5DocumentAdd/Update/Delete` and batch variants), attachments (`Get-MT5AttachmentRequest`, `Invoke-MT5AttachmentAdd`, `Invoke-MT5AttachmentAddBatch`, `Invoke-MT5AttachmentAddBatchArray`).
- MT5 subscriptions: configurations (`Get-MT5SubscriptionCfgGet`, `...ByID`, `...Request`, `...RequestByID`), live subscriptions (`Get-MT5SubscriptionRequest`, `...ByGroup`, `...ByID`, `...ByIDs`, `...ByLogins`, `Invoke-MT5SubscriptionJoin`, `...JoinBatch`, `Invoke-MT5SubscriptionUpdate`, `...UpdateBatch`, `...UpdateBatchArray`, `Invoke-MT5SubscriptionCancel`, `...CancelBatch`, `Invoke-MT5SubscriptionDelete`, `...DeleteBatch`) and history (`Get-MT5SubscriptionHistoryRequest`, `...ByGroup`, `...ByID`, `...ByIDs`, `...ByLogins`, `Invoke-MT5SubscriptionHistoryUpdate`, `...UpdateBatch`, `...UpdateBatchArray`, `Invoke-MT5SubscriptionHistoryDelete`, `...DeleteBatch`).
- MT5 trading and market data: `Invoke-MT5OrderAdd`, `...AddBatch`, `...AddBatchArray`, `Invoke-MT5OrderUpdate`, `...UpdateBatch`, `...UpdateBatchArray`, `Invoke-MT5OrderCancel`, `...CancelBatch`, `Invoke-MT5OrderDelete`, `Get-MT5OrderRequest`, `...ByLogins`, `...ByLoginsSymbol`, `Get-MT5OrderGetOpen`, `Get-MT5OrderRequestOpen`, `Invoke-MT5DealAdd`, `...AddBatch`, `...AddBatchArray`, `Invoke-MT5DealPerform`, `...PerformBatch`, `...PerformBatchArray`, `Invoke-MT5DealDelete`, `Invoke-MT5DealUpdateBatch`, `...UpdateBatchArray`, `Get-MT5DealRequestByLoginsSymbol`, `Get-MT5DealRequestPage`, `Get-MT5HistoryRequestByLogins`, `...ByLoginsSymbol`, `...ByGroupSymbol`, `Get-MT5HistoryRequestPage`, `Invoke-MT5PositionSplit`, `Invoke-MT5PositionUpdate`, `...UpdateBatch`, `...UpdateBatchArray`, `Invoke-MT5PositionDeleteByTicket`, `Invoke-MT5PositionRequestByTickets`, `Invoke-MT5TradeMarginCheck`, `...Ext`, `Invoke-MT5TradeProfit`, `...Ext`, `Invoke-MT5TradeRateBuy`, `...Sell`, `Invoke-MT5TradeAccountSet`, `Get-MT5BookGet`, `Get-MT5TickLast`, `...Raw`, `Get-MT5TickStat`, `Get-MT5TickHistoryRequestRaw`, `Invoke-MT5TickAdd`, `...Batch`, `...Stat`, `Invoke-MT5TickHistoryAdd`, `...Replace`.
- MT5 dealer workstation: `Invoke-MT5DealerGet`, `DealerStart`, `DealerStop`, `DealerLock`, `DealerAnswer`, `Invoke-MT5SelectedAdd`, `...AddAll`, `...AddBatch`, `...Delete`, `...DeleteAll`, `...DeleteBatch`, `...Next`, `...Shift`, `Get-MT5RequestGet`, `Get-MT5RequestGetAll`.
- MT5 server operation: `Get-MT5GeoResolve`, `...Batch`, `Get-MT5SettingGet`, `Invoke-MT5SettingSet`, `...Delete`, `Invoke-MT5NetworkRescan`, `Get-MT5NetworkAddress`, `...BytesRead`, `...BytesSent`, `...Server`, `Invoke-MT5LoggerFlush`, `...Out`, `...OutString`, `Get-MT5LoggerServerRequest`, `Invoke-MT5ProxySet`, `Invoke-MT5CustomCommand`, `Invoke-MT5LicenseCheck`, `Invoke-MT5PasswordChange`, `Get-MT5PluginGet`, `Invoke-MT5PluginUpdate`, `Invoke-MT5GroupUpdate`, `...Batch`, `Get-MT5SymbolRequest`, `Get-MT5SymbolExist`, `Invoke-MT5SymbolUpdateBatch`, `Get-MT5TimeServerRequest`, `Get-MT5ExposureGet`, `...GetAll`, `Get-MT5ExposureCurrency`, `Invoke-MT5ExposureCurrency`, `Get-MT5SummaryGet`, `...GetAll`, `Get-MT5SummaryCurrency`, `Invoke-MT5SummaryCurrency`.
- MT5 communications: `Get-MT5MailRequest`, `...BodyRequest`, `Invoke-MT5MailSend`, `MailDelete`, `MailDeleteId`, `Get-MT5NewsRequest`, `...BodyRequest`, `Invoke-MT5NewsSend`, `Invoke-MT5EmailSend`, `Invoke-MT5MessengerSend`, `...VerifyPhone`, `Invoke-MT5NotificationsSend`, `Invoke-MT5OnlineDisconnect`, `...DisconnectBatch`, `Get-MT5OnlineGet`, `Get-MT5OnlineRequest`.
- MT4: summary and exposure reports (`Get-MT4SummaryGet`, `...GetAll`, `...GetByCount`, `...GetByType`, `Get-MT4SummaryCurrency`, `Get-MT4ExposureGet`, `Get-MT4ExposureValueGet`), `Invoke-MT4LogsOut`, `Invoke-MT4LogsMode`, `Invoke-MT4TradeCalcProfit`.

### Changed

- A request body that is an array is now serialized as a JSON array even when it holds one element, which the batch-array endpoints (`DealAddBatchArray`, `OrderAddBatchArray`, `AttachmentAddBatchArray`, …) require; previously the pipeline unrolled it into a single object.
- `scripts/fetch-spec.sh` merges `spec/mt4-sidecar.json` after the download, so refreshing from an x64 deployment no longer drops the 13 MT4 x86 sidecar cmdlets (the previous release kept them by hand-editing the spec).
- The release probe (`ci/fixed-artifact-consumer.ps1`) expects module 0.5.0 and at least 469 exports.

### Notes

- The new cmdlets need a server that serves the extended v2 contract (443 operations on the x64 deployment); an older server answers the added routes with 404.
- Authorization follows each operation's requirement; destructive operations keep `ConfirmImpact = 'High'`.

## 0.4.0

Regenerated from the WebAPI v2 specification of 23.11.2026 (223 paths; 224 generated cmdlets, 237 exported functions). The MT5 surface reaches the full administrative set, MT5 names match v1 again, and the hub connection-status event now carries the platform name.

### Added

- MT5 client records: `Get-MT5ClientRequest`, `Invoke-MT5ClientAdd`, `Invoke-MT5ClientDelete` and `Invoke-MT5ClientUserAdd`.
- MT5 deals: `Get-MT5DealRequest`, `Get-MT5DealRequestByGroup`, `Get-MT5DealRequestByGroupSymbol`, `Get-MT5DealRequestByLogins`, `Get-MT5DealRequestByTicket`, `Get-MT5DealRequestByTickets`, `Invoke-MT5DealRequestByTickets`, `Invoke-MT5DealUpdate` and `Invoke-MT5DealDeleteBatch`.
- MT5 orders and positions: `Get-MT5OrderGet`, `Get-MT5OrderGetByGroup`, `Get-MT5OrderGetByLogins`, `Get-MT5OrderGetBySymbol`, `Get-MT5OrderGetByTickets`, `Get-MT5OrderRequestByGroup`, `Get-MT5OrderRequestByGroupSymbol`, `Invoke-MT5OrderRequestByTickets`, `Invoke-MT5OrderDeleteBatch`; the same reads and batch deletes for positions (`Get-MT5PositionGet*`, `Invoke-MT5PositionDeleteBatch`).
- MT5 history, users, symbol arrays and dealer operations: `Get-MT5HistoryRequest`, `Get-MT5HistoryRequestByGroup`, `Invoke-MT5HistoryRequestByTickets`, `Get-MT5UserAccountGet`, `Get-MT5UserAccountRequest`, `Get-MT5UserGetByGroup`, `Get-MT5UserGetByLogins`, `Get-MT5UserRequest`, `Invoke-MT5UserAdd`, `Invoke-MT5UserDelete`, `Invoke-MT5UserUpdate`, `Invoke-MT5UserPasswordCheck`, `Invoke-MT5UserPasswordChange`, `Get-MT5SymbolRequestArray`, `Invoke-MT5SymbolUpdate`, `Invoke-MT5DealerBalance`, `Invoke-MT5DealerBalanceRaw` and `Invoke-MT5DealerSend`.
- MT4: `Get-MT4ManagerCommonEx`, `Get-MT4CfgRequestGroup`, `Get-MT4CfgRequestSymbolGroup`, `Get-MT4SymbolsGetAll`, `Get-MT4SymbolsGetAllBySymbol`, `Get-MT4UsersGet` and `Invoke-MT4CfgUpdateGroup`.

### Changed

- MT5 names are those of v1 again: `Get-MT5TimeServer` (was `Get-MT5ServerTime`), `Get-MT5GroupRequest` for the live read beside the cached `Get-MT5GroupGet`, `Get-MT5OrderGetByGroup` (was `Get-MT5OrderByGroup`), `Get-MT5DealRequestByGroup` (was `Get-MT5DealByGroup`) and `Get-MT5PositionRequestByGroup` (was `Get-MT5PositionByGroup`).
- `Invoke-MT4UserRecordUpdate` updates the account named in the body; the `{login}` in the route is gone, and the body uses the `MT4UserUpdate` schema. `Invoke-MT4CfgUpdateGroup` uses `MT4GroupUpdate`.
- Update bodies carry only the fields you send: `UserUpdate`, `SymbolUpdate`, `CfgUpdateGroup`, `CfgUpdateCommon` and `UserRecordUpdate` accept a partial object, and an empty body is refused by the server.
- `Connect-MT4Realtime` and `Connect-MT5Realtime` register the hub-specific status event: payloads now arrive as `OnMT4ConnectionStatus` and `OnMT5ConnectionStatus`, there is no shared `OnConnectionStatus`.

### Removed

- Duplicate cmdlets that the specification no longer lists: `Get-MT4SymbolsGroupsGet`, `Invoke-MT4GroupRecordUpdate`, and the GET twins of mutating operations. The `-Login` path parameter of `Invoke-MT4UserRecordUpdate` is gone as well; the account is named in the body.

### Notes

- The new and renamed cmdlets need a server that serves the 23.11.2026 v2 contract; an older server answers the removed routes with 404 and does not know the new operations.
- Authorization is checked by effect: `Invoke-MT4AdmBalanceFix`, `Invoke-MT4SymbolAdd`, `Invoke-MT4SymbolHide` and `Invoke-MT4SymbolsRefresh` need Update rather than Request rights, `Invoke-MT4TradeTransaction` needs Update rather than Create, and `Get-MT5DealRequestByTicket` needs the order right.

## 0.3.4

MT5 market history over REST, real-time ticks on the MT5 v2 hub and batched ticks on both v2 hubs. Additive: existing cmdlets and subscriptions are unchanged.

### Added

- `Get-MT5ChartRequest` — chart bars of one symbol from `GET /api/v2/MT5/{tradePlatform}/ChartRequest/{symbol}`: `-Period` (`M1`, `M5`, `M15`, `M30`, `H1`, `H4` or `D1`, default `M1`), the `-From`/`-To` window and `-Limit` (0 = every bar). The answer carries `bars` ordered by time ascending, `total` and `truncated`. Bars coarser than a minute are aggregated by the server from its minute history on the boundaries of its trading time, so a day starts at 00:00 of the server clock. Times are the trade server's trading times, not UTC.
- `Get-MT5TicksHistory` — historical ticks of one symbol from `GET /api/v2/MT5/{tradePlatform}/TicksHistory/{symbol}` over the same window; the answer carries `ticks` ordered by time ascending with `total` and `truncated`. Prices come as the platform holds them, without rescaling; `flags` names the set tick-kind bits, as in the streaming events.
- `Register-MT5Realtime -Category Ticks -Symbol ...` — per-symbol tick subscription on the MT5 v2 hub, mirroring the MT4 layer. `Connect-MT5Realtime` registers the `OnTick` handler once per connection, and ticks arrive from `Receive-MT5Realtime` as `OnTick` payloads (`symbol`, `bid`, `ask`, `last`, `lastTime`, `volumeExt`, `flags`).
- `Unregister-MT5Realtime -Symbol ...` — removes a per-tick (`-Category Ticks`, default) or batched (`-Category TicksBatch`) subscription of a symbol without closing the connection.
- `Register-MT4Realtime -Category TicksBatch -Symbol ...` and `Register-MT5Realtime -Category TicksBatch -Symbol ...` — batched tick subscriptions on the v2 hubs. `-IntervalMs` (20..60000, default 200) is the longest a tick waits for its batch, `-MaxBatchSize` (1..10000, default 200) the maximum ticks in one payload, `-TimeoutSeconds` bounds the wait for the hub to confirm each symbol.
- `Unregister-MT4Realtime -Symbol ...` — removes a per-tick or batched subscription on the MT4 v2 hub; the MT4 layer had no such cmdlet before.
- Batched ticks arrive from `Receive-MT4Realtime` and `Receive-MT5Realtime` as `OnTicksBatch` payloads (`symbol`, `ticks`; each tick with `symbol`, `bid`, `ask`, `last`, `lastTime`, `volumeExt`, `flags`). A batched symbol receives no per-tick `OnTick`; its per-tick and batched subscriptions are separate, so both can exist for one symbol.

### Changed

- `Connect-MT4Realtime` and `Connect-MT5Realtime` register the `OnTicksBatch` handler once per connection; `Connect-MT5Realtime` also registers `OnTick`.
- Cmdlets regenerated from the current server specification — 174 operations, one cmdlet each. The 13 MT4 x86 sidecar operations, which the current x64 specification does not list, are kept in `spec/v2.json` with their schemas (plugins, mails and news, batch snapshots and sync reads, `ExternalCommandBinary`), so no existing cmdlet was lost.
- The rejection messages of the real-time tick subscriptions name the symbol that did not confirm in time.

### Notes

- The new cmdlets need a server that serves both MT5 history operations and pushes `OnTick` on `/hubs/mt5/v2`; the batched subscriptions need a server that pushes `OnTicksBatch` on `/hubs/mt4/v2` and `/hubs/mt5/v2`. An older server simply has no data behind the history cmdlets and refuses a batch subscription.

## 0.3.3

Regenerated from the WebAPI v2 specification of 05.10.2026; no change to the cmdlets.

### Changed

- The operation and schema texts, which become the cmdlet help, no longer name the server's internal library; they speak about the trade server itself.

## 0.3.1

Regenerated from the WebAPI v2 specification of 03.10.2026; no change to the cmdlets.

### Changed

- `Invoke-MT4TradeTransaction` and `Invoke-MT4TradeCheckStops` document the values the server accepts for `tradeTransactionType`, `tradeCommand` and `tradeRequestFlags`, and `Invoke-MT4UsersGroupOp` for `command`; the old help listed names such as `ModifyTrade` and `BalanceAdd` that the server does not know.
- An unknown value in those fields is refused by the server with error code `Validation` (`$_.TargetObject.Code`) instead of silently becoming the default. The behaviour belongs to the server, so it applies to every module version.

## 0.3.0

Request timeouts.

### Added

- `-RequestTimeout` (seconds, 1–300) on every REST cmdlet, sent as the `X-Request-Timeout` header, and `Connect-MyWebApi -RequestTimeout` as the session default.
- `Timeout`, `OutcomeUnknown` and `Busy` errors carry the `X-Request-Outcome` value, the `Retryable` flag and the guidance on `TargetObject`, `Exception.Data` and `ErrorDetails.RecommendedAction`; a client-side HTTP deadline is reported as `MyWebApiHttpTimeout`.

### Changed

- The HTTP deadline follows the server timeout plus 30 s, so the server's answer arrives instead of an ambiguous client-side abort.
- Busy GETs are retried within `-MaxGetRetries`; writes are never retried.
