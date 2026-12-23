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
GIT=(git -c user.name=t -c user.email=t@t -c commit.gpgsign=false)
"${GIT[@]}" add scripts/pre-pr-check.sh && "${GIT[@]}" commit -qm "the check" --no-verify --allow-empty
git update-ref refs/remotes/origin/dev HEAD   # the check itself is not part of what is judged
PBX=siptrack.xcodeproj/project.pbxproj

FAILED=0
# The hook runs in the session's locale: a terminal's UTF-8 one collates unlike C.
HOOK_LOCALE=$(locale -a 2>/dev/null | grep -ixE 'en_US\.utf-?8' | head -1)
HOOK_LOCALE=${HOOK_LOCALE:-C}
# expect <0|2|2:why> <name> <command> [cwd]
# With 2:why, the block must also be for that reason: `why` is a text its message holds.
expect() {
  local want=${1%%:*} why="" name=$2 command=$3 cwd=${4:-$REPO} got
  case "$1" in *:*) why=${1#*:} ;; esac
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$command" "$cwd" \
    | (cd / && LC_ALL=$HOOK_LOCALE "$REPO/scripts/pre-pr-check.sh") > /dev/null 2>"$TMP/err"
  got=$?
  if [ "$got" = "$want" ] && { [ -z "$why" ] || grep -qF -- "$why" "$TMP/err"; }; then
    echo "ok   $name"
  else
    echo "FAIL $name (exit $got, want $want${why:+ with \"$why\"})"; sed 's/^/     /' "$TMP/err"; FAILED=1
  fi
}
reset() { git merge --abort 2>/dev/null; git reset -q --hard; git clean -qfd SipTrack siptrackTests .github scripts .claude functions; }
on() { reset; git checkout -q -B "$1" origin/dev; }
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
expect "2:adds print(" "staged print(" "git commit -m x"
expect "2:adds print(" "git -c … commit" "git -c commit.gpgsign=false commit -m x"
expect "2:adds print(" "git --no-pager commit" "git --no-pager commit -m x"
expect "2:adds print(" "an earlier git -C elsewhere" "git -C /tmp status; git commit -m x"
expect "2:adds print(" "relative cd from the session's folder" "cd repo && git commit -m x" "$TMP"
expect "2:adds print(" "git -C on the commit" "git -C $REPO commit -m x" "/"
# A cd inside a ( subshell ) ends with it: the commit after it runs here.
expect "2:adds print(" "a cd in a subshell before the commit" "(cd /tmp && ls); git commit -m x"
expect "2:adds print(" "a commit in a subshell after a cd" "(cd repo && git commit -m x)" "$TMP"
expect "2:adds print(" "a cd in one subshell, the commit in the next" "(cd /tmp && ls); (git commit -m x)"
expect "2:adds print(" "a cd in one subshell, && the commit in the next" "(cd /tmp && ls) && (git commit -m x)"
# Paths with spaces, quoted: the folder is parsed like the shell does, never guessed.
ln -s "$REPO" "$TMP/my repo"
expect "2:adds print(" "cd to a quoted path with a space" "cd \"$TMP/my repo\" && git commit -m x" "/"
expect "2:adds print(" "git -C a quoted path with a space" "git -C '$TMP/my repo' commit -m x" "/"
expect "2:adds print(" "relative cd to a quoted folder with a space" "cd 'my repo' && git commit -m x" "$TMP"
expect "2:not in a git repository" "a commit in a folder outside any repository" "cd / && git commit -m x"
expect "2:does not exist" "a commit after a cd to a folder that does not exist" "cd '$TMP/no where' && git commit -m x"
expect "2:does not exist" "a commit after a cd to a variable" "cd \"\$SOMEWHERE\" && git commit -m x" "/"
expect "2:not in a git repository" "a PR from a folder outside any repository" "gh pr create --title t --body x" "/"
# Messages are text: && ; and newlines in them split nothing.
expect "2:adds print(" "a message with && and ; in it" "git commit -m 'a && b; c'"
expect "2:adds print(" "a heredoc message" "git commit -F - <<'EOF'
x && git add y
EOF"
expect "2:adds print(" "a commit with redirections" "git commit -m x > /dev/null 2>&1"
expect "2:adds print(" "commit --author with a space in it" "git commit --author 'A B <a@b>' -m x"
expect "2:adds print(" "a \$(cat <<EOF) message" "git commit -m \"\$(cat <<'EOF'
x; y
EOF
)\""
expect "2:adds print(" "a line continuation" "git commit -m x \\
  --no-verify"
expect "2:adds print(" "a line continuation joins a word: not a comment" "true\\
#; git commit -m x"
expect "2:adds print(" "a line continuation inside a word" "git commit -m fix\\
ed"
expect "2:adds print(" "a comment after the commit" "git commit -m x # done"
expect "2:adds print(" "\${#x} is not a comment" "n=\${#x}; git commit -m x"
expect "2:adds print(" "commit --amend --no-edit -v -S" "git commit --amend --no-edit -v -S"
# git commit that stages by itself.
expect "2:stages and commits at once" "commit with a path" "git commit -m x $APP"
expect "2:stages and commits at once" "commit -- path" "git commit -m x -- $APP"
expect "2:stages and commits at once" "commit -i" "git commit -i -m x"
expect "2:stages and commits at once" "commit --include" "git commit --include -m x"
expect "2:stages and commits at once" "commit -o" "git commit -o -m x"
expect "2:stages and commits at once" "commit --only" "git commit --only -m x"
expect "2:stages and commits at once" "a # inside a word is not a comment" "git commit -m a#b $APP"
expect "2:stages and commits at once" "commit --pathspec-from-file" "git commit -m x --pathspec-from-file=list.txt"
expect "2:stages and commits at once" "commit --pathspec-from-file, its value apart" "git commit -m x --pathspec-from-file list.txt"
reset

# A design literal in Features/, where the lock's limit is zero (a plain line might fit the
# slack dev's baseline has in swift_lines).
printf 'import SwiftUI\nlet f = Font.system(size: 12)\n' > SipTrack/Features/ZZUnstaged.swift
expect 0 "the lock ignores files that are not committed" "git commit -m x"
git add SipTrack/Features/ZZUnstaged.swift
expect "2:fails the architecture lock" "the lock counts a staged design literal" "git commit -m x"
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
expect "2:changes the backend, CI" "CI from an app branch" "git commit -m x"
on tools/probe
mkdir -p .github; echo x > .github/probe; git add .github
expect 0 "CI from a tools branch" "git commit -m x"
on fix/probe

for f in scripts/architecture-lock.py scripts/pre-pr-check.sh scripts/pre-pr-check.test.sh .claude/settings.json; do
  echo >> "$f"; git add -f "$f"
  expect "2:this hook on fix/probe" "$f from an app branch" "git commit -m x"
  reset
done
git rm -q scripts/architecture-lock.py
expect "2:this hook on fix/probe" "deleting the lock's script does not switch the hook off" "git commit -m x"
reset
on tools/probe
echo '# x' >> scripts/architecture-lock.py; git add scripts
expect 0 "the lock's script from a tools branch" "git commit -m x"
on fix/probe

sed -i '' -E 's/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = 9.9.9;/g' "$PBX"; git add "$PBX"
expect "2:changes MARKETING_VERSION" "MARKETING_VERSION from an app branch" "git commit -m x"
on release/9.9.9
sed -i '' -E 's/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = 9.9.9;/g' "$PBX"; git add "$PBX"
expect 0 "MARKETING_VERSION from a release branch" "git commit -m x"
on fix/probe

# Completing a merge of dev: what dev brings in (a release's version, a tools/ change, a lowered
# baseline, code) passed on its own branch; only what is written while resolving it is judged.
git checkout -q -b side origin/dev
sed -i '' -E 's/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = 9.9.9;/g' "$PBX"
mkdir -p .github; echo x > .github/probe
echo >> scripts/architecture-lock.json
sed -i '' '1s/.*/func probe() { print("x") }/' "$APP"
"${GIT[@]}" add -A && "${GIT[@]}" commit -qm "dev moved on" --no-verify
DEV_BEFORE=$(git rev-parse origin/dev); git update-ref refs/remotes/origin/dev side   # side is dev now
git checkout -q fix/probe
printf '// branch work\n' >> siptrackTests/TestApp.swift; git add siptrackTests
"${GIT[@]}" commit -qm "branch work" --no-verify
git merge -q --no-ff --no-commit side > /dev/null 2>&1
expect 0 "completing a merge that brings a version, CI, the baseline and code from dev" "git commit -m merge"
sed -i '' '2s/.*/func resolved() { print("x") }/' "$APP"; git add "$APP"
expect "2:adds print(" "a line added while resolving a merge" "git commit -m merge"
reset; git merge -q --no-ff --no-commit side > /dev/null 2>&1
sed -i '' -E 's/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = 8.8.8;/g' "$PBX"; git add "$PBX"
expect "2:changes MARKETING_VERSION" "a version written while resolving a merge" "git commit -m merge"
reset; git merge -q --no-ff --no-commit side > /dev/null 2>&1
mkdir -p functions; echo x > functions/probe.js; git add functions
expect "2:changes the backend, CI" "a backend file written while resolving a merge" "git commit -m merge"
reset; git merge -q --no-ff --no-commit side > /dev/null 2>&1
F=$(grep -lE '^[[:space:]]*@Test' siptrackTests/*.swift | head -1)
L=$(grep -nE '^[[:space:]]*@Test' "$F" | head -1 | cut -d: -f1)
sed -i '' "${L}s/@Test//" "$F"; git add "$F"
expect "2:Tests-removed" "a test deleted while resolving a merge" "git commit -m merge"
reset
# Merge mode is for the commit only: a PR opened in the same command is judged in full.
printf 'func mine() { print("x") }\n' > SipTrack/Features/ZZPrint.swift; git add SipTrack/Features/ZZPrint.swift
"${GIT[@]}" commit -qm "branch print" --no-verify
git merge -q --no-ff --no-commit side > /dev/null 2>&1
expect "2:The pull request adds print(" "a merge commit and a PR in one command" "git commit --no-edit && git push && gh pr create --title t --body '$GOOD'"
reset; git update-ref refs/remotes/origin/dev "$DEV_BEFORE"; git branch -qD side; on fix/probe
# dev and the branch each delete a different test file holding the same @Test line.
SAME=$(grep -hE '^[[:space:]]*@Test' siptrackTests/*.swift | sort | uniq -d | head -1)
set -- $(grep -lxF -- "$SAME" siptrackTests/*.swift | head -2)
if [ $# = 2 ]; then
  git checkout -q -b side origin/dev; git rm -q "$1"; "${GIT[@]}" commit -qm "dev deletes" --no-verify
  git checkout -q fix/probe; git rm -q "$2"; "${GIT[@]}" commit -qm "branch deletes" --no-verify -m "Tests-removed: x"
  git update-ref refs/remotes/origin/dev side
  git merge -q --no-ff --no-commit side > /dev/null 2>&1
  expect 0 "a merge of dev where each side deleted a different test file" "git commit --no-edit"
  reset; git update-ref refs/remotes/origin/dev "$DEV_BEFORE"; git branch -qD side; git reset -q --hard HEAD~1; on fix/probe
else
  echo "skip a merge where each side deleted a test file (no shared @Test line)"
fi
# A merge of something that is not in dev, or a fake MERGE_HEAD, is judged like any commit.
git checkout -q -b other origin/dev
mkdir -p .github; echo x > .github/probe; "${GIT[@]}" add .github && "${GIT[@]}" commit -qm other --no-verify
git checkout -q fix/probe
git merge -q --no-ff --no-commit other > /dev/null 2>&1
expect "2:changes the backend, CI" "completing a merge of a branch that is not in dev" "git commit -m merge"
reset; git branch -qD other; on fix/probe
sed -i '' '1s/.*/func probe() { print("x") }/' "$APP"; git add "$APP"
git rev-parse "$("${GIT[@]}" stash create)" > "$(git rev-parse --git-path MERGE_HEAD)"
expect "2:adds print(" "a fake MERGE_HEAD" "git commit -m x"
rm -f "$(git rev-parse --git-path MERGE_HEAD)"; reset

expect "2:Senior review:" "a PR without Checks or Senior review" "gh pr create --title t --body hi"
expect "2:**Checks:**" "a PR whose body mentions git commit" "gh pr create --title t --body 'Run git commit first'"
expect 0 "a PR with both lines" "gh pr create --title t --body '$GOOD'"
printf '%s\n' "$GOOD" > "$TMP/body.md"
expect 0 "a PR with --body-file" "gh pr create --title t --body-file $TMP/body.md"
expect 2 "commit && push && PR without lines" "git commit -m x && git push && gh pr create --title t --body y"

[ $FAILED = 0 ] && echo "all passed" || echo "some failed"
exit $FAILED
