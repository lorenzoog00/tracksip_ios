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
#   - changes the lock's baseline (never on a branch); functions/, .github/, the Firebase
#     rules, the lock's script, this hook or its tests, or .claude/settings.json on a branch
#     that is not tools/… or release/…; or the version on a branch that is not release/…;
#   - is a pull request whose body has no "**Checks:**" line or no "Senior review:" line.
# It also refuses `git add … && git commit` in one command, and `git commit` with -a, -i, -o
# or a path: before it runs, nothing is staged yet, so the check could not see what is
# committed. Stage first, then commit. A commit or PR in a folder it cannot find (a cd to a
# path that does not exist yet, or written with a variable) is blocked, never let through.
# Completing a merge of dev judges only what the resolution writes (the lock still runs whole).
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
# Heredoc bodies are text (a commit message, a PR body), never commands.
bare = re.sub(r"<<-?\s*[\x27\"]?(\w+)[\x27\"]?.*?\n\1\b", " ", command, flags=re.S)


def segments(text):
    """The simple commands of a command line, split on && || ; | and newlines outside quotes,
    each with how deep in ( subshells ) it starts and the lowest depth it reaches (a ) in it
    closes one). A line continuation vanishes; a # that starts a word starts a comment."""
    parts, current, quote, i, depth, start, low = [], "", None, 0, 0, 0, 0
    while i < len(text):
        c = text[i]
        if quote:
            current += c
            if c == "\\" and quote == "\"" and i + 1 < len(text):
                current += text[i + 1]; i += 1
            elif c == quote:
                quote = None
        elif c in "\x27\"":
            quote = c; current += c
        elif c == "\\" and i + 1 < len(text):
            current += "" if text[i + 1] == "\n" else c + text[i + 1]; i += 1
        elif c == "#" and (not current or current[-1] in " \t("):
            while i + 1 < len(text) and text[i + 1] != "\n":
                i += 1
        elif text.startswith(("&&", "||"), i):
            parts.append((current, start, low)); current = ""; start = low = depth; i += 1
        elif c in ";|\n" or (c == "&" and not current.endswith((">", "<")) and not text.startswith(">", i + 1)):
            parts.append((current, start, low)); current = ""; start = low = depth
        else:
            if c == "(":
                depth += 1
                if not current.strip(" \t({"):   # ( opens the subshell this command runs in
                    start = low = depth
            elif c == ")":
                depth = max(depth - 1, 0); low = min(low, depth)
            current += c
        i += 1
    parts.append((current, start, low))
    return parts


def words(segment):
    """The words of one simple command, quotes removed: shlex, so a quoted path with spaces is one word."""
    try:
        found = shlex.split(segment)
    except ValueError:
        found = segment.split()
    if found and segment.rstrip().endswith(")"):   # the ) that closes a subshell
        found[-1] = found[-1].rstrip(")")
    found = [w.lstrip("({") for w in found]
    found = [w for w in found if w]
    while found and re.fullmatch(r"[A-Za-z_]\w*=.*", found[0]):   # FOO=bar git …
        found.pop(0)
    while found and found[0] in ("command", "builtin", "exec", "time", "nohup"):
        found.pop(0)
    return found


def git_command(w):
    """(folder from -C or None, subcommand, its arguments) for a git command, else None."""
    if not w or os.path.basename(w[0]) != "git":
        return None
    i, folder = 1, None
    while i < len(w):
        word = w[i]
        if word == "-C" and i + 1 < len(w):
            folder = os.path.join(folder or "", os.path.expanduser(w[i + 1])); i += 2
        elif word in ("-c", "--git-dir", "--work-tree", "--namespace", "--exec-path") and i + 1 < len(w) and "=" not in word:
            i += 2
        elif word.startswith("-"):
            i += 1
        else:
            return folder, word, w[i + 1:]
    return None


# Options of git commit that take a value (the next word, or glued to a short one).
COMMIT_VALUE_SHORT = set("mFCctS")
COMMIT_VALUE_LONG = {"--message", "--file", "--reuse-message", "--reedit-message", "--template",
                     "--author", "--date", "--cleanup", "--fixup", "--squash", "--trailer",
                     "--pathspec-from-file", "--gpg-sign", "--untracked-files"}
# Optional-value options: only ever glued (--gpg-sign=KEY, -Skey, -uall), never the next word.
COMMIT_OPTIONAL = {"--gpg-sign", "--untracked-files"}


def commit_stages(args):
    """True when git commit itself stages: -a/--all, -i/--include, -o/--only, or a path."""
    i = 0
    while i < len(args):
        a = args[i]
        if re.fullmatch(r"\d*(?:[<>]|>>|&>|>&|<&)", a):   # a redirection: its target is the next word
            i += 2
            continue
        if re.match(r"\d*(?:[<>]|&>)", a):                # a redirection glued to its target
            i += 1
            continue
        if a == "--":
            return i + 1 < len(args)
        if a.startswith("--"):
            name = a.split("=", 1)[0]
            if name in ("--all", "--include", "--only", "--interactive", "--patch", "--pathspec-from-file"):
                return True
            if name in COMMIT_VALUE_LONG and "=" not in a and name not in COMMIT_OPTIONAL:
                i += 1
        elif a.startswith("-") and len(a) > 1:
            for j, c in enumerate(a[1:]):
                if c in "aiop":
                    return True
                if c in COMMIT_VALUE_SHORT:
                    if j == len(a) - 2 and c != "S":   # the value is the next word
                        i += 1
                    break
                if c == "u":                            # -u[mode]: the mode is glued
                    break
        else:
            return True                                 # a pathspec
        i += 1
    return False


commit = pr = staged_here = stages = False
# The folder at each subshell depth: a cd inside ( … ) ends with its subshell.
folders = [(0, cwd)]
folder = cwd
closed = 0   # the lowest depth the previous command reached: subshells deeper than it are over
for segment, depth, low in segments(bare):
    while len(folders) > 1 and folders[-1][0] > min(depth, closed):
        folders.pop()
    closed = low
    if not (commit or pr):
        folder = folders[-1][1]
    w = words(segment)
    if not w:
        continue
    if w[0] == "cd" and not (commit or pr):
        target = w[1] if len(w) > 1 and w[1] != "--" else (w[2] if len(w) > 2 else "~")
        folder = os.path.join(folder, os.path.expanduser(target))
        if folders[-1][0] == depth:
            folders[-1] = (depth, folder)
        else:
            folders.append((depth, folder))
        continue
    g = git_command(w)
    if g:
        where, sub, args = g
        if sub == "add" and not commit:
            staged_here = True
        if sub == "commit" and not commit:
            commit = True
            if where:
                folder = os.path.join(folder, where)
            stages = commit_stages(args)
    if len(w) >= 3 and os.path.basename(w[0]) == "gh" and w[1] == "pr" and w[2] == "create":
        pr = True
body = ""
if pr:
    try:
        all_words = shlex.split(command)
    except ValueError:
        all_words = command.split()
    body = command
    for i, word in enumerate(all_words[:-1]):
        if word in ("--body-file", "-F"):
            path = os.path.join(folder, os.path.expanduser(all_words[i + 1]))
            try:
                body = open(path, encoding="utf-8").read()
            except OSError:
                body = ""
print(json.dumps({"command": command, "commit": commit, "pr": pr, "staged_here": staged_here, "all": stages,
                  "folder": os.path.normpath(folder), "body": body}))
' <<< "$(cat)" 2>/dev/null) || exit 0
field() { printf '%s' "$PARSED" | /usr/bin/python3 -c "import json,sys; v=json.load(sys.stdin)['$1']; print(str(v).lower() if isinstance(v,bool) else v)"; }
COMMIT=$(field commit); PR=$(field pr)
[ "$COMMIT" = true ] || [ "$PR" = true ] || exit 0

# Fail closed: a commit or a PR whose folder cannot be found is never waved through.
FOLDER=$(field folder)
blocked_folder() {
  echo "Blocked by scripts/pre-pr-check.sh: this command commits or opens a pull request in $FOLDER, $1, so the check cannot see what it holds. Run the cd in a command of its own (or use an absolute path without variables), then the commit or gh pr create in the next." >&2
  exit 2
}
cd "$FOLDER" 2>/dev/null || blocked_folder "which does not exist (yet), or is written with a variable"
ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || blocked_folder "which is not in a git repository"
cd "$ROOT"
# Only this repository: another one that happens to be open in the session is not ours to judge.
# Known by HEAD as well as the disk, so staging the lock's deletion does not switch the hook off.
{ [ -f scripts/architecture-lock.py ] || git cat-file -e HEAD:scripts/architecture-lock.py 2>/dev/null; } \
  && [ -d SipTrack ] || exit 0
BRANCH=$(git branch --show-current)
case "$BRANCH" in dev|main|"") exit 0 ;; esac   # merges and releases are made by the scripts

# What only a tools/ (or release/) branch changes: the backend, CI, the lock's script, this
# hook and its tests, and the hook's settings. (The lock's baseline no branch changes.)
PROTECTED='^(functions/|\.github/|firestore\.rules$|storage\.rules$|scripts/architecture-lock\.py$|scripts/pre-pr-check(\.test)?\.sh$|\.claude/settings\.json$)'

PROBLEMS=()
problem() { PROBLEMS+=("$1"); }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
GIT_DIR_ABS=$(cd "$(git rev-parse --git-dir)" && pwd)
# Completing a merge of dev (MERGE_HEAD is in origin/dev): what dev brings in was checked on its
# own branch, and dev legitimately carries a new version, a lowered baseline or a tools/ change.
# So for that commit every rule but the lock looks only at what the merge itself writes: lines
# and files changed against both parents, that is, written while resolving it. A merge of
# anything else is judged like any commit.
MERGE_COMMIT=false
if [ "$COMMIT" = true ] && git rev-parse -q --verify MERGE_HEAD > /dev/null \
   && git merge-base --is-ancestor MERGE_HEAD origin/dev 2>/dev/null; then
  MERGE_COMMIT=true
fi

# diff_lines <git diff args…>: "file: +line" or "file: -line" for each line added or removed.
diff_lines() {
  git diff -U0 "$@" | awk '/^--- /{a=substr($0,7); next} /^\+\+\+ /{f=($0=="+++ /dev/null") ? a : substr($0,7); next}
                          /^[-+]/{print f": "$0}'
}
# lines <paths…> and names [options] -- <paths…>: the lines and the file names the change being
# checked (check's RANGE, or a merge's resolution when MERGE is true) changes in those paths.
lines() {
  if [ "$MERGE" = true ]; then
    LC_ALL=C comm -12 <(diff_lines --cached HEAD -- "$@" | LC_ALL=C sort) <(diff_lines --cached MERGE_HEAD -- "$@" | LC_ALL=C sort)
  else
    diff_lines "${RANGE[@]}" -- "$@"
  fi
}
names() {
  if [ "$MERGE" = true ]; then
    LC_ALL=C comm -12 <(git diff --cached HEAD --name-only "$@" | LC_ALL=C sort) <(git diff --cached MERGE_HEAD --name-only "$@" | LC_ALL=C sort)
  else
    git diff "${RANGE[@]}" --name-only "$@"
  fi
}

# check <label> <true|false: a merge of dev being completed> <diff range…>: every rule on one
# set of changes.
check() {
  local label=$1 MERGE=$2; shift 2
  local RANGE=("$@") range=("$@")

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
  local app_added code h new_files
  app_added=$(lines SipTrack Firebase | sed -n 's/^\([^:]*\.swift\): +/\1: /p')
  new_files=$(names --diff-filter=A -- SipTrack Firebase)
  code=$(printf '%s\n' "$app_added" | grep -vE '^[^:]+: [[:space:]]*(//|\*|/\*)' || true)
  h=$(printf '%s\n' "$app_added" | grep -E '(TEMPORARY|DO NOT COMMIT|[Nn]ever (be )?committed|[Nn]ot to be committed|[Hh]arness)' | head -5)
  [ -z "$h" ] || problem "$label adds a temporary harness or a do-not-commit marker. Take it out (it may stay on disk, unstaged):
$h"
  h=$(printf '%s\n' "$new_files" | grep -iE 'harness|scratch|probe|tmp' | head -5)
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
  local tests removed gained
  tests=$(lines siptrackTests siptrackUITests)
  removed=$(printf '%s\n' "$tests" | grep -cE '^[^:]+: -[[:space:]]*(@Test|func test[A-Z_])' || true)
  gained=$(printf '%s\n' "$tests" | grep -cE '^[^:]+: \+[[:space:]]*(@Test|func test[A-Z_])' || true)
  if [ "$removed" -gt "$gained" ] && ! printf '%s' "$COMMAND_TEXT" | grep -q 'Tests-removed:'; then
    problem "$label removes $removed tests and adds $gained. Replace each one that guarded behaviour that still exists with an equivalent test. If the behaviour itself is gone, say so in the message or PR body: a line \"Tests-removed: <what and why>\"."
  fi

  # 4. Files this kind of branch never changes.
  local changed
  changed=$(names --)
  if printf '%s\n' "$changed" | grep -qx 'scripts/architecture-lock.json'; then
    problem "$label changes scripts/architecture-lock.json. A branch never changes the baseline: git checkout origin/dev -- scripts/architecture-lock.json"
  fi
  case "$BRANCH" in
    tools/*|release/*) ;;
    *) h=$(printf '%s\n' "$changed" | grep -E "$PROTECTED" | head -5)
       [ -z "$h" ] || problem "$label changes the backend, CI, the lock's script or this hook on $BRANCH, which an app change never does. Move it to a tools/ branch of its own (and take dev's copies: git checkout origin/dev -- <file>):
$h" ;;
  esac
  case "$BRANCH" in
    release/*) ;;
    *) if lines siptrack.xcodeproj/project.pbxproj | grep -q 'MARKETING_VERSION'; then
         problem "$label changes MARKETING_VERSION. Only make release (a release/ branch) sets the version."
       fi ;;
  esac
}

COMMAND_TEXT=""
if [ "$COMMIT" = true ]; then
  if [ "$(field staged_here)" = true ] || [ "$(field all)" = true ]; then
    problem "This command stages and commits at once (git add … && git commit, or commit -a, -i, -o or a path after commit), so the check cannot see what will be committed. Run git add in one command, then git commit in the next."
  else
    COMMAND_TEXT=$(field command)
    check "The commit" "$MERGE_COMMIT" --cached
  fi
fi
if [ "$PR" = true ]; then
  BASE=$(git merge-base HEAD origin/dev 2>/dev/null) || BASE=origin/dev
  BODY=$(field body)
  COMMAND_TEXT=$BODY
  check "The pull request" false "$BASE" HEAD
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
