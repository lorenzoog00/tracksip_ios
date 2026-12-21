#!/usr/bin/env bash
# Opens the release pull request dev -> main for a new version: `make release VERSION=1.0.37`.
#
# 1. Checks the version is higher than the one on main (Apple refuses a version it has
#    already approved or received for review, and only says so at the very end).
# 2. Makes release/<version> from origin/dev and sets MARKETING_VERSION in all 14 entries.
# 3. Pushes it and opens the PR into main, listing the pull requests it ships.
#
# The PR's CI runs every test on the owner's Mac. Merging it uploads to TestFlight
# (testflight.yml), and sync-dev.yml then merges main back into dev.
set -euo pipefail

VERSION=${1:-}
PBX=siptrack.xcodeproj/project.pbxproj
GH=${GH:-$(command -v gh || echo /opt/homebrew/bin/gh)}

cd "$(dirname "$0")/.."
fail() { echo "error: $*" >&2; exit 1; }

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "usage: make release VERSION=1.2.3"
[ -z "$(git status --porcelain --untracked-files=no)" ] || fail "commit or stash your changes first."

git fetch -q origin main dev
ON_MAIN=$(git show origin/main:$PBX | grep -m1 -o 'MARKETING_VERSION = [^;]*' | cut -d' ' -f3)
HIGHEST=$(printf '%s\n%s\n' "$ON_MAIN" "$VERSION" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
[ "$HIGHEST" = "$VERSION" ] && [ "$VERSION" != "$ON_MAIN" ] \
  || fail "$VERSION is not higher than $ON_MAIN, the version on main."
if git ls-remote --exit-code --heads origin "release/$VERSION" > /dev/null; then
  fail "release/$VERSION already exists on GitHub."
fi

git switch -q -c "release/$VERSION" origin/dev
sed -i '' -E "s/MARKETING_VERSION = [0-9.]+;/MARKETING_VERSION = $VERSION;/" "$PBX"
COUNT=$(grep -c "MARKETING_VERSION = $VERSION;" "$PBX")
[ "$COUNT" -eq 14 ] || fail "expected 14 MARKETING_VERSION entries, found $COUNT. Nothing was pushed."
git commit -q -am "Bump to $VERSION"
git push -q -u origin "release/$VERSION"

SHIPS=$(git log --merges --format='- %s' origin/main..HEAD | sed -nE 's/^- Merge pull request #([0-9]+) from [^ ]+/- #\1/p')
BODY="Release $VERSION: dev into main. Merging uploads it to TestFlight from the owner's Mac.

## What ships
${SHIPS:-- (no merged pull requests since the last release)}

## Before merging
- [ ] CI green (every test runs on this PR)
- [ ] Tried on the simulator or an iPhone from dev"
"$GH" pr create --base main --head "release/$VERSION" --title "Release $VERSION" --body "$BODY"
