# Safety

The app talks to the production Firebase project. The owner's Mac is also the CI runner and the machine that signs and uploads to TestFlight. A careless command here reaches real people's data or the owner's signing keys.

## The owner's account and simulators

- **iPhone 18 Pro simulator**: the owner's. It is signed in to their real account. Install a build on it only when they ask to see something, and never drive it, post, log drinks, change settings or create anything there.
- **iPhone 17e**: the work simulator, for every build, test and look. If it is signed in to a real account, the same care applies: a step that posts, logs, deletes or changes a setting is done only when that step is the test, and undone right after.
- **The simulator CI boots** (iPhone Air): leave it alone. `scripts/run-simulator-tests.sh` (CI) can shut every simulator down when one hangs; if your run dies that way, rerun it, don't "fix" the code.
- Don't boot a second spare simulator; shut down any you booted once idle.

## Secrets

- Never print, paste, copy into the repo or send anywhere: the App Store Connect key (`~/.appstoreconnect/private_keys/AuthKey_*.p8`, mode 600), `~/.tracksip/asc.env`, the App Check debug token (`~/.tracksip/appcheck-debug-token`), certificates, `GoogleService-Info.plist` values beyond what is already committed.
- Never commit signing material, `.env` files or `xcuserdata`.
- The repository is **public**: everything in a commit, PR body, comment or CI log is public. No personal data, no emails, no tokens, no internal URLs.

## What a PR never touches without the owner asking

- `functions/`, `firestore.rules`, `storage.rules` (the backend and its security rules).
- `.github/` (CI, the release and TestFlight workflows, the runner's trust boundary: fork PRs must never run on the Mac).
- `MARKETING_VERSION` (only `make release` bumps it, in all 14 entries).
- `scripts/architecture-lock.json` (only lowered on dev).

## Commands to stop and think before

- `git push --force` (use `--force-with-lease`, only on your own branch), `git reset --hard`, `git clean`, deleting branches or worktrees that are not yours: other sessions work in this repository at the same time. Never `git stash` / `git stash pop` bare: the stash is shared.
- `gh pr merge` on anything but a PR into `dev` whose CI you saw green.
- Anything that writes to Firestore or Storage outside the app (the Firebase console, scripts in `scripts/` that take an admin key).
- `killall`, `xcrun simctl shutdown all`, `xcrun simctl erase`: they hit the owner's and CI's simulators too. Address your own by name or UDID.
