# Forecast for iPhone

A native SwiftUI app (iOS 17+) for comparing Google search interest, with its own server backend. It is separate from the Forecast website and doesn't read or change it.

| Folder | What it holds |
| --- | --- |
| `Forecast/` | The app |
| `ForecastCore/` | Keyword and link parsing, CSV, statistics, chart rules. No UI, runs on Linux too |
| `ForecastTests/`, `ForecastUITests/` | App and UI tests |
| `server/` | `sql/` (schema) and `forecast-api/` (the edge function) |
| `../src/routes/s.$id.tsx` | The public web viewer for shared links |

`COVERAGE.md` maps every requirement to its implementation and evidence.

## Build

No Mac is needed: the **Forecast iOS** workflow tests on two simulators and uploads `Forecast-unsigned-ipa`.

On a Mac with Xcode 26: `brew install xcodegen && cd ios && xcodegen generate && open Forecast.xcodeproj`. `./package-ipa.sh` makes the same unsigned IPA. There are no third-party packages, so there is no package lock file.

### Installing it on an iPhone

**The IPA is unsigned and can't be installed as it is.** It needs one of:

- An Apple Developer account: a distribution certificate and provisioning profile for `com.capemountco.forecast` (change the ID in `project.yml` if you like), kept as GitHub Actions secrets. This also enables TestFlight.
- A re-signing tool with your own Apple ID, such as Sideloadly or AltStore. Free Apple IDs expire after 7 days. This hasn't been tried.

## Server

It runs in the Supabase project `fillsign` as `forecast-api`. Every table starts with `forecast_`, has row-level security on and no client policies; only the function can reach it. `verify_jwt` is off because the function checks its own revocable session tokens.

Secrets, set in **Supabase → Edge Functions → Secrets** (never in this repository):

| Name | Purpose |
| --- | --- |
| `FORECAST_ADMIN_PASSWORD` | Admin sign-in. Until it exists, nobody can sign in as admin |
| `FORECAST_SERPAPI_KEY_1` … `_20` | SerpApi keys. Added to the rotation automatically |
| `FORECAST_AI_KEY` (or `OPENAI_API_KEY`) | Chat |
| `FORECAST_AI_BASE_URL`, `FORECAST_AI_MODEL` | Optional: another OpenAI-compatible provider or model |

### How SerpApi keys rotate

The default key is used until it reaches 249 searches in its month or SerpApi says it is out of searches. Then the next key by priority takes over, and so on until every key is finished; only then does Forecast report a limit. Counts are reserved in a database lock, so parallel requests can't overrun a key. Each key's counter resets on its own day of the month (UTC). Keys can also be added in Admin → API Keys, one at a time or several at once.

One chart of up to five keywords costs one search, plus one per keyword when **Top & Rising** is on.

### Deploy and test

```
server/deploy.sh <project-ref> schema 0001_forecast.sql   # once each, in order
server/deploy.sh <project-ref> schema 0002_forecast_server_keys.sql
server/deploy.sh <project-ref>                            # the function
server/sql/test.sh                                        # schema rules, on a throwaway local Postgres
cd server/forecast-api && deno test                       # provider logic, with a mock provider
server/live_test.py <project-ref>                         # end to end, before real keys exist
```

## Share links

A link holds a random 12-character ID. Behind it are only the chart's settings and the server's own copy of the public data: no notes, names, styles or account details. Once this repository's web app is published, set its address in **Admin → Settings → Share link address**. Until then links open the same comparison in Google Trends.

Universal Links need a domain you control and an Apple team ID. `forecast://s/<id>` works now, and share links can be pasted into the Keywords field.

## Bringing data over from the website

Nothing has been migrated. To do it with the owner's approval: export `saved_dashboards` and `shared_configs` from the website's database, convert each row to the app's `SavedDashboard` format, and import into a session created for its owner. PINs, admin credentials, subscriptions and plaintext API keys should be created again, not copied.
