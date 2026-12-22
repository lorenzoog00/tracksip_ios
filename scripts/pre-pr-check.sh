#!/usr/bin/env bash
# The checks every commit and every pull request of this repository must pass, run by Claude
# Code before it runs `git commit` or `gh pr create` (the PreToolUse hook in .claude/settings.json).
# It reads the hook's JSON on stdin. Any other command passes through at once.
#
# It blocks (exit 2, the reason on stderr, which Claude reads) when what is committed, or what
# the pull request holds:
#   - fails the architecture lock (run on exactly those files, not on what else is on disk);
#   - adds a temporary harness or a "do not commit" marker, a launch switch, `print(`, `try!`
#     or `as!` to the app's code;
#   - removes more tests than it adds, unless the command says why ("Tests-removed: <reason>");
#   - changes the lock's baseline, functions/, .github/, the Firebase rules or the version,
#     on a branch that is not for that (tools/… for CI and scripts, release/… for the version);
#   - is a pull request whose body has no "**Checks:**" line or no "Senior review:" line.
# It also refuses `git add … && git commit` in one command: before it runs, nothing is staged
# yet, so the check could not see what is committed. Stage first, then commit.
#
# Try it by hand:
#   echo '{"tool_input":{"command":"git commit -m x"},"cwd":"'"$PWD"'"}' | scripts/pre-pr-check.sh
set -uo pipefail

# Reads the command: which checks apply, the folder it runs in, and the PR body.
PARSED=$(/usr/bin/python3 -c '
import json, os, re, shlex, sys
data = json.load(sys.stdin)
command = data.get("tool_input", {}).get("command", "") or ""
cwd = data.get("cwd") or os.getcwd()
# Heredoc bodies and quoted strings are text (a commit message, a PR body), never flags.
bare = re.sub(r"<<-?\s*[\x27\"]?(\w+)[\x27\"]?.*?\n\1\b", " ", command, flags=re.S)
bare = re.sub(r"\"(?:\\.|[^\"\\])*\"|\x27[^\x27]*\x27", " ", bare, flags=re.S)
segments = re.split(r"&&|\|\||;|\||\n", bare)
GIT = r"(?:^|\s|\()git((?:\s+(?:-C\s+\S+|-c\s+\S+|--[\w-]+(?:=\S+)?))*)\s+"
commit = pr = staged_here = all_flag = False
folder = cwd
for segment in segments:
    cd = re.match(r"\s*cd\s+(\S+)", segment)
    if cd and not (commit or pr):
        folder = os.path.join(folder, os.path.expanduser(cd.group(1)))
    if re.search(GIT + r"add(\s|$)", segment) and not commit:
        staged_here = True
    match = re.search(GIT + r"commit(\s|$)", segment)
    if match and not commit:
        commit = True
        options = re.search(r"-C\s+(\S+)", match.group(1))
        if options:
            folder = os.path.join(folder, os.path.expanduser(options.group(1)))
        all_flag = bool(re.search(r"(^|\s)(-[a-zA-Z]*a[a-zA-Z]*|--all)(\s|$)", segment[match.end():]))
    if re.search(r"(?:^|\s|\()gh\s+pr\s+create(\s|$)", segment):
        pr = True
body = ""
if pr:
    try:
        words = shlex.split(command)
    except ValueError:
        words = command.split()
    body = command
    for i, word in enumerate(words[:-1]):
        if word in ("--body-file", "-F"):
            path = os.path.join(folder, os.path.expanduser(words[i + 1]))
            try:
                body = open(path, encoding="utf-8").read()
            except OSError:
                body = ""
print(json.dumps({"command": command, "commit": commit, "pr": pr, "staged_here": staged_here, "all": all_flag,
                  "folder": os.path.normpath(folder), "body": body}))
' <<< "$(cat)" 2>/dev/null) || exit 0
field() { printf '%s' "$PARSED" | /usr/bin/python3 -c "import json,sys; v=json.load(sys.stdin)['$1']; print(str(v).lower() if isinstance(v,bool) else v)"; }
COMMIT=$(field commit); PR=$(field pr)
[ "$COMMIT" = true ] || [ "$PR" = true ] || exit 0

cd "$(field folder)" 2>/dev/null || exit 0
ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
cd "$ROOT"
# Only this repository: another one that happens to be open in the session is not ours to judge.
[ -f scripts/architecture-lock.py ] && [ -d SipTrack ] || exit 0
BRANCH=$(git branch --show-current)
case "$BRANCH" in dev|main|"") exit 0 ;; esac   # merges and releases are made by the scripts

PROBLEMS=()
problem() { PROBLEMS+=("$1"); }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
GIT_DIR_ABS=$(cd "$(git rev-parse --git-dir)" && pwd)

# check <label> <diff range…>: every rule on one set of changes.
check() {
  local label=$1; shift
  local range=("$@")

  # 1. The architecture lock, on exactly the files this commit or PR holds.
  local tree="$TMP/$label"; mkdir -p "$tree"
  if [ "${range[0]}" = --cached ]; then
    git ls-files -z -- SipTrack Firebase scripts/architecture-lock.py scripts/architecture-lock.json \
      | git checkout-index -z --stdin --prefix="$tree/"
  else
    git archive "${range[$((${#range[@]} - 1))]}" SipTrack Firebase scripts/architecture-lock.py scripts/architecture-lock.json \
      | tar -x -C "$tree"
  fi
  local lock
  if ! lock=$(GIT_DIR="$GIT_DIR_ABS" python3 "$tree/scripts/architecture-lock.py" 2>&1); then
    problem "$label fails the architecture lock. Pay for the new lines (scripts/find-unused.sh, delete the view you replace); never --update on a branch:
$(printf '%s\n' "$lock" | grep -vE 'below the baseline|^[a-z_]+ +0 +baseline|^$' | tail -15)"
  fi

  # 2. What it adds to the app's code (comments aside for the code patterns).
  local app_added code h
  app_added=$(git diff "${range[@]}" -U0 -- SipTrack Firebase \
    | awk '/^\+\+\+ /{f=substr($0,7); next} /^\+/{print f": "substr($0,2)}' | grep -E '^[^:]+\.swift: ' || true)
  code=$(printf '%s\n' "$app_added" | grep -vE '^[^:]+: [[:space:]]*(//|\*|/\*)' || true)
  h=$(printf '%s\n' "$app_added" | grep -E '(TEMPORARY|DO NOT COMMIT|[Nn]ever (be )?committed|[Nn]ot to be committed|[Hh]arness)' | head -5)
  [ -z "$h" ] || problem "$label adds a temporary harness or a do-not-commit marker. Take it out (it may stay on disk, unstaged):
$h"
  h=$(git diff "${range[@]}" --name-only --diff-filter=A -- SipTrack Firebase | grep -iE 'harness|scratch|probe|tmp' | head -5)
  [ -z "$h" ] || problem "$label adds a file that looks temporary: $h"
  h=$(printf '%s\n' "$code" | grep -E 'processInfo\.(environment|arguments)' | head -5)
  [ -z "$h" ] || problem "$label adds a launch switch (environment or arguments) to the app. Tests use TestApp and fakes, not switches in the shipped app:
$h"
  h=$(printf '%s\n' "$code" | grep -E '(^|[^.[:alnum:]_])print\(' | head -5)
  [ -z "$h" ] || problem "$label adds print( to the app. Report the error to the person or to the store's state, or drop it:
$h"
  h=$(printf '%s\n' "$code" | grep -E '(try!|[[:space:]]as![[:space:]])' | head -5)
  [ -z "$h" ] || problem "$label adds try! or as! to the app: handle the failure (guard, switch, do/catch):
$h"

  # 3. Tests are replaced, not deleted.
  local tests removed added
  tests=$(git diff "${range[@]}" -U0 -- siptrackTests siptrackUITests)
  removed=$(printf '%s\n' "$tests" | grep -cE '^-[[:space:]]*(@Test|func test[A-Z_])' || true)
  added=$(printf '%s\n' "$tests" | grep -cE '^\+[[:space:]]*(@Test|func test[A-Z_])' || true)
  if [ "$removed" -gt "$added" ] && ! printf '%s' "$COMMAND_TEXT" | grep -q 'Tests-removed:'; then
    problem "$label removes $removed tests and adds $added. Replace each one that guarded behaviour that still exists with an equivalent test. If the behaviour itself is gone, say so in the message or PR body: a line \"Tests-removed: <what and why>\"."
  fi

  # 4. Files this kind of branch never changes.
  local changed
  changed=$(git diff "${range[@]}" --name-only)
  if printf '%s\n' "$changed" | grep -qx 'scripts/architecture-lock.json'; then
    problem "$label changes scripts/architecture-lock.json. A branch never changes the baseline: git checkout origin/dev -- scripts/architecture-lock.json"
  fi
  case "$BRANCH" in
    tools/*|release/*) ;;
    *) h=$(printf '%s\n' "$changed" | grep -E '^(functions/|\.github/|firestore\.rules|storage\.rules)' | head -5)
       [ -z "$h" ] || problem "$label changes the backend or CI on $BRANCH, which an app change never does. Move it to a tools/ branch of its own:
$h" ;;
  esac
  case "$BRANCH" in
    release/*) ;;
    *) if git diff "${range[@]}" -U0 -- siptrack.xcodeproj/project.pbxproj | grep -qE '^[-+].*MARKETING_VERSION'; then
         problem "$label changes MARKETING_VERSION. Only make release (a release/ branch) sets the version."
       fi ;;
  esac
}

COMMAND_TEXT=""
if [ "$COMMIT" = true ]; then
  if [ "$(field staged_here)" = true ] || [ "$(field all)" = true ]; then
    problem "This command stages and commits at once (git add … && git commit, or commit -a), so the check cannot see what will be committed. Run git add in one command, then git commit in the next."
  else
    COMMAND_TEXT=$(field command)
    check "The commit" --cached
  fi
fi
if [ "$PR" = true ]; then
  BASE=$(git merge-base HEAD origin/dev 2>/dev/null) || BASE=origin/dev
  BODY=$(field body)
  COMMAND_TEXT=$BODY
  check "The pull request" "$BASE" HEAD
  printf '%s' "$BODY" | grep -q '\*\*Checks:\*\*' \
    || problem "The PR body has no \"**Checks:**\" line: full suite count, the lock, and what was not verified (ship-pr skill)."
  printf '%s' "$BODY" | grep -qi 'Senior review:' \
    || problem "The PR body has no \"Senior review:\" line. Run the senior-review skill (an independent reviewer that has not seen your reasoning) on the diff, fix what it finds, then write \"Senior review: <n> findings, all fixed\" or what is left and why."
fi

[ ${#PROBLEMS[@]} -eq 0 ] && exit 0
{
  echo "Blocked by scripts/pre-pr-check.sh (on $BRANCH). Fix these, then run the command again:"
  for p in "${PROBLEMS[@]}"; do printf -- '\n- %s\n' "$p"; done
} >&2
exit 2
