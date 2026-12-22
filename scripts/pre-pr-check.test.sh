#!/usr/bin/env bash
# Tests for scripts/pre-pr-check.sh, in a throwaway clone: bash scripts/pre-pr-check.test.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
DEV=$(git -C "$HERE" rev-parse origin/dev)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
REPO="$TMP/repo"
git clone -q --no-checkout "$HERE" "$REPO"
cd "$REPO"
git update-ref refs/remotes/origin/dev "$DEV"
git checkout -q -b fix/probe "$DEV"
cp "$HERE/scripts/pre-pr-check.sh" scripts/pre-pr-check.sh
git add scripts/pre-pr-check.sh && git -c user.name=t -c user.email=t@t commit -qm "the check" --no-verify

FAILED=0
# expect <0|2> <name> <command> [cwd]
expect() {
  local want=$1 name=$2 command=$3 cwd=${4:-$REPO} got
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$command" "$cwd" \
    | (cd / && "$REPO/scripts/pre-pr-check.sh") > /dev/null 2>"$TMP/err"
  got=$?
  if [ "$got" = "$want" ]; then echo "ok   $name"; else echo "FAIL $name (exit $got, want $want)"; sed 's/^/     /' "$TMP/err"; FAILED=1; fi
}
reset() { git reset -q --hard; git clean -qfd SipTrack siptrackTests .github; }
APP=SipTrack/Services/Haptics.swift
GOOD='**Checks:** 10 passed. Senior review: 0 findings'

expect 0 "another command" "ls -la"
expect 0 "a clean commit" "git commit -m x"

sed -i '' '1s/.*/\/\/ probe print("x")/' "$APP"; git add "$APP"
expect 0 "print( in a comment" "git commit -m x"
reset

sed -i '' '1s/.*/func probe() { print("x") }/' "$APP"
expect 0 "unstaged print( is not committed" "git commit -m 'Drop the -a shortcut'"
expect 2 "git add && git commit" "git add -A && git commit -m x"
expect 2 "commit -qam" "git commit -qam x"
git add "$APP"
expect 2 "staged print(" "git commit -m x"
expect 2 "git -c … commit" "git -c commit.gpgsign=false commit -m x"
expect 2 "git --no-pager commit" "git --no-pager commit -m x"
expect 2 "an earlier git -C elsewhere" "git -C /tmp status; git commit -m x"
expect 2 "relative cd from the session's folder" "cd repo && git commit -m x" "$TMP"
expect 2 "git -C on the commit" "git -C $REPO commit -m x" "/"
reset

printf 'let a = 1\n' > SipTrack/ZZUnstaged.swift
expect 0 "the lock ignores files that are not committed" "git commit -m x"
git add SipTrack/ZZUnstaged.swift
expect 2 "the lock counts a staged new file" "git commit -m x"
reset

printf '// TEMPORARY harness\n' > SipTrack/PhotoHarness.swift; git add SipTrack/PhotoHarness.swift
expect 2 "a temporary harness" "git commit -m x"
reset
sed -i '' '1s/.*/\/\/ Shared test harness for the store tests/' siptrackTests/TestApp.swift; git add siptrackTests
expect 0 "the word harness in a test" "git commit -m x"
reset

F=$(grep -lE '^[[:space:]]*@Test' siptrackTests/*.swift | head -1)
L=$(grep -nE '^[[:space:]]*@Test' "$F" | head -1 | cut -d: -f1)
sed -i '' "${L}s/@Test//" "$F"; git add "$F"
expect 2 "a deleted test" "git commit -m x"
expect 0 "a deleted test, with a reason" "git commit -m \"x

Tests-removed: the screen is gone\""
reset

mkdir -p .github; echo x > .github/probe; git add .github
expect 2 "CI from an app branch" "git commit -m x"
reset

expect 2 "a PR without Checks or Senior review" "gh pr create --title t --body hi"
expect 2 "a PR whose body mentions git commit" "gh pr create --title t --body 'Run git commit first'"
expect 0 "a PR with both lines" "gh pr create --title t --body '$GOOD'"
printf '%s\n' "$GOOD" > "$TMP/body.md"
expect 0 "a PR with --body-file" "gh pr create --title t --body-file $TMP/body.md"
expect 2 "commit && push && PR without lines" "git commit -m x && git push && gh pr create --title t --body y"

exit $FAILED
