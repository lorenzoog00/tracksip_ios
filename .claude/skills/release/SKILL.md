---
name: release
description: Ship what is on dev to TestFlight - check it is ready, open the dev to main release PR with a new version, watch its full CI, and only merge when the owner wants testers to get it. Use when the owner says "súbelo a TestFlight", "haz release", "sacar versión", "1.0.x".
---

# Release to TestFlight

A merge into `main` signs the app on the owner's Mac and uploads it to TestFlight, where testers get it. That reaches people: do it only when the owner asked for a release.

## 1. Is dev ready?

- No PR the owner is waiting for is still open (`gh pr list --base dev`); no draft stopped for a High review finding.
- The last full suite on dev is green (`scripts/test-all.sh` on a worktree at `origin/dev`).
- The owner has seen the changes they care about on their phone or simulator, or said they don't need to.
- `MAC_RUNNER` is `self-hosted` and the Mac will stay on (`gh variable list`); otherwise CLAUDE.md says what changes.

## 2. Open the release PR

```bash
make release VERSION=<x.y.z>      # from a clean checkout of dev; scripts/start-release.sh
```

It checks the version is above `main`'s (Apple refuses a version it already received, only at upload time), bumps `MARKETING_VERSION` in all 14 entries, pushes `release/<x.y.z>` and opens the PR into `main` with the list of PRs it ships. Never bump the version by hand.

## 3. Its CI

The release PR runs every unit test and the walkthrough. A failure there can come from any PR merged since the last release: fix it **on dev** (a normal PR), then update the release branch from dev. Look at the walkthrough PNGs in the `screenshots` artifact for screens that changed.

## 4. Merge

Only with the owner's go-ahead for this release: `gh pr merge <n> --merge`. Then `testflight.yml` archives, signs and uploads; `sync-dev.yml` merges `main` back into `dev`. Watch the TestFlight run (`gh run list -w testflight.yml -L 1`) and report: version, build number, and that it is processing in App Store Connect.

By hand, without a merge (the owner asks to try a build now): `make testflight` (`scripts/release-local.sh`). It never bumps the version: a version already uploaded is refused.
