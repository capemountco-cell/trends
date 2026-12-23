# Coverage

**Tested**: an automated test covers it. **Live**: checked against the deployed server. **Built**: implemented, with no automated proof. **Blocked**: needs something outside the code.

## Requirements

| § | Requirement | Where | Status |
| --- | --- | --- | --- |
| 2 | Native SwiftUI, XcodeGen, CI on simulators, unsigned IPA | `project.yml`, `.github/workflows/ios.yml`, `package-ipa.sh` | Tested in CI |
| 2 | Signed, installable build | – | **Blocked**: Apple signing credentials |
| 3 | Omegle's visual language on Forecast's palette | `DesignSystem/` | Built from the Omegle project's code (`7220a759…`): capsules, 24-pt cards, black canvas in dark mode. Not a pixel match |
| 3 | 44-pt targets, Dynamic Type, landscape, VoiceOver names | all views | Tested (toolbar frames, large text, landscape, accessibility audit). VoiceOver wasn't tried by hand |
| 4 | Keywords, chips, Anchor, menus, Trends links | `QueryCard`, `KeywordParser` | Tested |
| 5 | Shared scale, calibration above five keywords, partial success, Try Anyway, cancel, cache | `forecast-api/trends.ts`, `Workspace` | Tested with a mock provider. **Blocked** live: a SerpApi key |
| 6 | First series only, legend, Hide/Show All, Trend, mixed types, notes | `ChartState`, `TrendsChart`, `ChartCard` | Tested |
| 7 | CSV import and export | `CSV.swift` | Tested |
| 8 | PNG at 3×, Photos, share sheet | `Export.swift` | Image tested. Saving to Photos is built |
| 8 | Short links | `forecast-api`, `ChartToolbar` | Live |
| 8 | Web viewer | `src/routes/s.$id.tsx` | Tested. **Blocked** live: the web app isn't published |
| 8 | Universal Links | – | **Blocked**: domain and Apple team ID |
| 9 | Saved Dashboards, filters, sort, local pins, sync | `Library`, `Dashboards.swift` | Tested; server side live |
| 10 | PIN sessions, admin sign-in, one Logout | `Session`, `forecast-api` | Tested, live. Real admin sign-in **blocked**: `FORECAST_ADMIN_PASSWORD` |
| 11 | Keys, rotation, reset, analytics | `Admin.swift`, `sql/` | Tested, live with a fake key |
| 11 | Seven keys used one after another until all are finished | `forecast_reserve_key`, `search()` | Tested with 7 keys |
| 12 | Paywall, off by default; free search; Override | `forecast-api`, `PaywallSheet` | Live |
| 12 | Purchases | `forecast_entitlements` only | **Blocked**: App Store products and StoreKit verification. The app says purchases aren't available |
| 13 | Chat from computed statistics | `Statistics.swift`, `Chat.swift` | Statistics tested. **Blocked** live: an AI key. The optional chat-driven style edits weren't built |
| 14 | Own tables, RLS, no client access | `server/sql` | Tested, live |
| 14 | Data migration | `README.md` | Plan only. Nothing was transferred |

## Acceptance tests

| # | Evidence |
| --- | --- |
| 1, 2 | `InputTests`; `FlowTests.testKeywordsFetchTryAnywayAndRelated`; `trends_test` "validation" |
| 3 | `CSVTests` |
| 4 | `StateTests`; `AppTests` fetch, import, dashboard and link tests |
| 5, 6, 7 | `StateTests`; `FlowTests.testImportedChartControls` |
| 8 | `StateTests` (axis labels); PNG tests; screenshots |
| 9 | `AppTests.testNotesSurviveRelaunchAndStayWithTheirDataset` |
| 10 | `AppTests.testPartialSuccessKeepsGoodKeywords`; `trends_test` "partial success" |
| 11 | `trends_test` "related failures"; `FlowTests` (+250% next to Breakout) |
| 12 | `trends_test` "guard, override and a real 429"; `AppTests` Try Anyway test |
| 13 | `sql/test.sh` (60 parallel reservations, default and secret changes); `live_test.py` (unauthorized callers) |
| 14 | `live_test.py` |
| 15 | `FlowTests.testAdminOneEntryOneLogout`; `AppTests.testOneLogoutEndsBothSessions`; `live_test.py` |
| 16 | `AppTests` save tests; `StateTests` filters and pins; `live_test.py` (four parallel saves) |
| 17 | `AppTests.testPNG…`. Refused Photos access is built, not tested |
| 18 | `CSVTests` |
| 19 | `live_test.py`; `FlowTests` (copy); `shared-chart.test.tsx` |
| 20 | `StatisticsTests`. The model's own wording can't be tested without an AI key |
| 21 | `AppTests` relaunch and stale-token tests; `FlowTests.testSaveRelaunchSearchPinDelete` |
| 22 | `FlowTests` on iPhone SE and iPhone 17 Pro: large text, landscape, audit |
| 23 | CI; `package-ipa.sh` checks the contents for secrets |

## Left out on purpose

Superseded by later requirements: the normalization panel, smoothing, zoom and pan, weekend shading, SVG and PDF export, the cream and burgundy theme, the marketing hero and footer, `/?admin=true`, the special admin PIN and the three-search trial.

## Assumptions

iPhone only; SwiftUI on iOS 17+; five highlighted leaders; first keyword visible; pins stay on the device; paywall off by default. Date filters use the iPhone's calendar and time zone. Usage weeks start on Monday.
