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
| `ai.month`, `ai.calls`, `ai.maxCostMxn` | AI calls this UTC month and the most they can have cost, at the worst case `report-policy.js` prices. A deleted account takes its calls with it. |
| `reports.total`, `reports.yesterday` | Reports people sent about someone or something |
| `photosPending` | Recovery photos waiting for review |

**Totals only.** No uid, name, date, text or anything else about a person goes in. The
test compares the whole answer, so a new field has to be added there on purpose.

Not in it: money that comes in, ad spend, downloads, and what the recovery photos cost.

## Who can read it

The caller sends `Authorization: Bearer <token>`. The token is 32 random bytes that live
only on the owner's server; this repo has its SHA-256, `DIGEST_TOKEN_SHA256` in
`functions/.env`. An empty value refuses everyone. To replace the token, or shut the
endpoint, change that line and deploy.

## First deploy

It adds an index: `report_usage.month`, collection group. Until Firestore finishes
building it (Console → Firestore → Indexes → Single field), the function answers 500 and
logs an error. The server tries again every hour.
