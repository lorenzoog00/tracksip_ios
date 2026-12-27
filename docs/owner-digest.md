# Owner digest

`ownerDigest` (`functions/owner-digest.js`) answers with the app's totals for the owner's
last whole day (Mexico City time). The owner's own server asks for it once an hour, sends
the owner a note each morning, and a push when someone sends a report.

It is an HTTPS function, not a callable: the caller is a server, so there is no App Check
and no account.

## What it returns

| Field | What |
|---|---|
| `day` | The day `yesterday` means below, as `YYYY-MM-DD` |
| `users.total` | Accounts, the owner's and the testers' included |
| `users.newYesterday`, `newLast7Days`, `newThisMonth` | Accounts created, up to the end of `day`. The month is the one `day` is in. |
| `users.activeLast7Days` | Accounts whose sign-in the app renewed in the last 7 days |
| `nights.total`, `yesterday`, `last7Days`, `thisMonth` | Nights that started, up to the end of `day`, incognito ones included. A deleted night or account stops counting, so the total can go down. A night kept on the phone without an account is not here. One that uploads late counts on the day it started, so past days can also go up. |
| `ai.month`, `ai.calls`, `ai.estimatedCostMxn` | Calls to Claude this UTC month and an estimate of their cost, each at the worst case `report-policy.js` prices. Emoji-heavy text and retries can cost more (`docs/UNIT-ECONOMICS.md`). A deleted account takes its calls with it. |
| `reports.total`, `reports.yesterday` | Reports people sent about someone or something |
| `photosPending` | Recovery photos waiting for review |

**Totals only.** No uid, name, date, text or anything else about a person goes in. The
test compares the whole answer, so a new field has to be added there on purpose.

The AI month starts over at 00:00 UTC, 18:00 the evening before in Mexico City, and the
ledger does not keep the old one. Whoever wants a month's closing figure keeps the last
answer that carried that `ai.month`; the owner's server does.

Not in it: money that comes in, ad spend, downloads, the moderation of avatars and night
photos (Google Vision), and what the recovery photos cost.

## Who can read it

The caller sends `Authorization: Bearer <token>`. The token is 32 random bytes that live
only on the owner's server; this repo has its SHA-256, `DIGEST_TOKEN_SHA256` in
`functions/.env`. An empty value refuses everyone. To replace the token, or shut the
endpoint, change that line and deploy.

## First deploy

It adds an index: `report_usage.month`, collection group. Until Firestore finishes
building it (Console → Firestore → Indexes → Single field), the function answers 500 and
logs an error, which can also send the backend error email (`scripts/setup-ops.mjs`). The
server tries again every hour.
