#!/usr/bin/env bash
# Runs the iOS simulator tests. If the simulator hangs instead of a test
# failing, it resets the simulators and runs the tests once more.
#
#   bash scripts/run-simulator-tests.sh xcodebuild test-without-building <args...>
#
# On the hosted Mac runners the test runner sometimes never connects, or goes
# quiet halfway through the tests. xcodebuild then waits 8-10 min before it
# gives up, or never does and the job times out. Five iOS runs failed like that
# between 2026-12-10 and 2026-12-14, a TestFlight release among them. Each one
# passed when simply run again. A test that really fails is never run again.
#
# A run counts as hung when:
# - no test has started START_LIMIT seconds after launch. A healthy start took
#   up to 16.5 min, and xcodebuild's own check fired after 14-25 min.
# - once tests are running, nothing is printed for SILENCE_LIMIT seconds. The
#   longest quiet stretch in a healthy run was 164 s; hung runs went quiet for
#   8-10 min.
# - the run is still going after ATTEMPT_LIMIT seconds. A healthy one took
#   15-16 min; a stuck one on 2026-12-14 was still running 39 min in.
# - xcodebuild says the test runner never got going, or xcodebuild crashed.
# - xcodebuild ends with exit 65 and "** TEST EXECUTE FAILED **" but names no
#   failing test and no reason at all. The xcresult of each such run (PR 160,
#   164 and 166, 2026-12-15 and 16) says "The test runner hung before
#   establishing connection", but xcodebuild left that line out of its output.
#
# A try in which any test failed is never run again, even when the simulator
# hung afterwards: the job fails and names the tests.
#
# Before each try the simulator named by SIMULATOR_UDID, if any, is booted and
# the script waits until it has finished booting. Twice (PR 165 and 169) the app
# sat at launch waiting on the simulator's notification service, on both tries.
#
# The verdict on one finished try can be asked for without running anything,
# which is how scripts/run-simulator-tests.test.mjs checks it against saved logs:
#
#   bash scripts/run-simulator-tests.sh --decide <exit status> <log file>
#
# prints "pass", "fail [reason]" or "retry <reason>".
#
# Every limit is wall-clock time, read from the clock: on a runner loaded into
# the hundreds a "sleep 1" takes far longer than a second, and a limit counted
# in loop turns ran 1.7 times over ("Gave up after 120 s" came 208 s in).
#
# The script never waits on a process that may not die, nor on a command that
# looks at one. On PR 175 (run 50087175338, 2026-12-17) it printed "Stopping the
# tests" and then nothing for 56 minutes, until the job ran out of time: the
# tests had hung on a wedged CoreSimulator, and a process stuck like that stays
# alive after kill -9 until its call returns. So the tests run inside a
# subshell, which always dies on kill -9, and their exit status comes back
# through a file. On PR 193 (run 50146865777) each stop still took 3 to 5
# minutes, and ended the moment xcodebuild died: listing the processes with
# pgrep waited on the stuck xcodebuild too. So the listing has a limit of its
# own, and the tests' own pid, which the subshell writes to a file, is signalled
# whatever the listing finds.
#
# Written for the macOS system bash (3.2), so no newer bash features.

set -u

START_LIMIT=${START_LIMIT:-1500}
SILENCE_LIMIT=${SILENCE_LIMIT:-360}
ATTEMPT_LIMIT=${ATTEMPT_LIMIT:-1800}
BOOT_LIMIT=${BOOT_LIMIT:-300}
POLL=${POLL:-5}
STOP_GRACE=${STOP_GRACE:-20}
FLUSH_WAIT=${FLUSH_WAIT:-10}
LIST_LIMIT=${LIST_LIMIT:-10}

# A line that means tests are running. Without parallel testing, xcodebuild prints
# "Testing started" only at the end, and Swift Testing prints its own lines
# ("◇ Test run started.", "✔ Test ends() passed after 0.1 seconds.").
STARTED_RE="^Testing started|Test [Ss]uite '.*' started|Test run started|Test [Cc]ase '.*' (passed|failed|skipped)"
# What xcodebuild says when the runner or the simulator never got going.
HANG_RE="The test runner hung before establishing connection|The test runner timed out while preparing to run tests|Test runner never began executing tests|Failed to establish communication with the test runner|Failed to clone device|Unable to boot (the )?(device|[Ss]imulator)"
# A line that reports a failing test. XCTest and the clone's lines say
# "Test case 'NightTests/ends()' failed"; Swift Testing's own lines say
# "✘ Test ends() failed after 0.1 seconds" and "Test ends() recorded an issue".
FAILED_TEST_RE="Test [Cc]ase '[^']*' failed|Test [Ss]uite '[^']*' failed|Test [^ ]+ failed after|Test [^ ]+ recorded an issue"
# Where xcodebuild lists why the run failed. Without either, it gave no reason.
SUMMARY_RE="^Testing failed:|^Failing tests:"

# Prints up to five failing tests named in a log, on one line.
failed_tests() {
  {
    grep -oE "Test [Cc]ase '[^']*' failed" "$1" | sed -E "s/^Test [Cc]ase '(.*)' failed$/\1/"
    grep -oE "Test [^ ]+ (failed after|recorded an issue)" "$1" | sed -E "s/^Test ([^ ]+) .*$/\1/"
  } | awk '!seen[$0]++' | head -n 5 | paste -s -d ' ' -
}

# Prints why a finished try counts as hung, from its exit status and log, or
# nothing when it does not.
hang_reason() {
  local status=$1 log=$2
  if [ "$status" -ge 128 ]; then
    echo "the test command crashed (exit $status)"
  elif grep -qE "$HANG_RE" "$log"; then
    grep -oE "$HANG_RE" "$log" | head -n 1
  elif [ "$status" -eq 65 ] && grep -q '\*\* TEST EXECUTE FAILED \*\*' "$log" &&
    ! grep -qE "$FAILED_TEST_RE" "$log" && ! grep -qE "$SUMMARY_RE" "$log"; then
    echo "xcodebuild stopped the tests (exit 65) without naming a failing test or a reason"
  fi
}

# The verdict on one try: "pass", "fail [reason]" or "retry <reason>".
# $3 is why the watch loop stopped the try, if it did.
decide() {
  local status=$1 log=$2 hung=${3:-} failed
  if [ "$status" -eq 0 ]; then
    echo "pass"
    return
  fi
  [ -n "$hung" ] || hung=$(hang_reason "$status" "$log")
  if [ -z "$hung" ]; then
    echo "fail"
    return
  fi
  failed=$(failed_tests "$log")
  if [ -n "$failed" ]; then
    echo "fail $hung, after these tests had failed: $failed"
    return
  fi
  echo "retry $hung"
}

if [ "${1:-}" = "--decide" ]; then
  if [ "$#" -ne 3 ] || [ ! -r "$3" ]; then
    echo "usage: $0 --decide <exit status> <log file>" >&2
    exit 2
  fi
  decide "$2" "$3"
  exit 0
fi

if [ "$#" -eq 0 ]; then
  echo "usage: $0 <test command> [arguments...]" >&2
  exit 2
fi

WORK=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/simulator-tests.XXXXXX") || exit 2

# Prints a process and everything it started, children first.
tree_pids() {
  local pid=$1 child
  if command -v pgrep >/dev/null 2>&1; then
    for child in $(pgrep -P "$pid" 2>/dev/null); do
      tree_pids "$child"
    done
  fi
  echo "$pid"
}

# Seconds since $1, a time from "date +%s".
seconds_since() {
  echo $(( $(date +%s) - $1 ))
}

# Waits until process $1 has ended, for at most $2 seconds. False if it is
# still running then.
wait_gone() {
  local pid=$1 limit=$2 start
  start=$(date +%s)
  while kill -0 "$pid" 2>/dev/null; do
    [ "$(seconds_since "$start")" -lt "$limit" ] || return 1
    sleep 1
  done
  return 0
}

# Prints what tree_pids prints, or only $1 when listing takes more than
# LIST_LIMIT seconds: pgrep can wait as long as a process stuck on a wedged
# CoreSimulator does. The listing is left running then, and writes to a file,
# so nothing here waits for it.
tree_pids_limited() {
  local pid=$1 file="$WORK/tree-$1" lister
  ( tree_pids "$pid" ) > "$file" 2>/dev/null &
  lister=$!
  if wait_gone "$lister" "$LIST_LIMIT"; then
    cat "$file"
  else
    echo "Could not list what process $pid started after $LIST_LIMIT s; going on without the list." >&2
    echo "$pid"
  fi
}

# Asks what process $1 started to stop, waits at most STOP_GRACE seconds for $1
# to end, then kills the whole tree. $1 itself is not asked: it is the subshell
# around the tests, which would die at once and leave xcodebuild no time to stop
# cleanly and write its results. The tree is listed first: once a parent dies,
# its children can't be found. The file $2, when given, holds the pid of the
# tests themselves, which are signalled even when the listing gave up.
stop_tree() {
  local pid=$1 pids child tests=""
  pids=$(tree_pids_limited "$pid")
  if [ -n "${2:-}" ] && [ -s "$2" ]; then
    read -r tests < "$2"
    pids="$pids $tests"
  fi
  for child in $pids; do
    [ "$child" = "$pid" ] || kill -TERM "$child" 2>/dev/null
  done
  wait_gone "$pid" "$STOP_GRACE"
  kill -KILL $pids 2>/dev/null
}

# Runs a command for at most $1 seconds. simctl itself can hang when
# CoreSimulator is wedged. The command runs in a subshell, so the wait below
# ends once that is killed, whatever the command does.
run_limited() {
  local limit=$1 pid
  shift
  ( "$@" >/dev/null 2>&1; exit $? ) &
  pid=$!
  if ! wait_gone "$pid" "$limit"; then
    echo "Gave up on '$*' after $limit s."
    kill -KILL $(tree_pids_limited "$pid") 2>/dev/null
  fi
  wait "$pid" 2>/dev/null
}

reset_simulators() {
  command -v xcrun >/dev/null 2>&1 || return 0
  echo "Shutting down every simulator, deleting Xcode's test clones and restarting CoreSimulator."
  run_limited 120 xcrun simctl shutdown all
  run_limited 120 xcrun simctl --set testing shutdown all
  run_limited 120 xcrun simctl --set testing delete all
  killall -9 com.apple.CoreSimulator.CoreSimulatorService >/dev/null 2>&1
  sleep 5
}

# Boots the simulator the tests run on and waits until it has finished booting,
# so the app is not launched into a half-started simulator. Does nothing without
# SIMULATOR_UDID or xcrun; a boot that does not finish in time is left to the try.
boot_simulator() {
  [ -n "${SIMULATOR_UDID:-}" ] || return 0
  command -v xcrun >/dev/null 2>&1 || return 0
  local start=$(date +%s)
  echo "Booting simulator $SIMULATOR_UDID and waiting for it to finish booting (at most $BOOT_LIMIT s)."
  run_limited "$BOOT_LIMIT" xcrun simctl bootstatus "$SIMULATOR_UDID" -b
  echo "The simulator was ready after $(( $(date +%s) - start )) s."
}

# Runs the tests once and streams their output. Sets STATUS to the exit status,
# and HUNG to why the watch loop stopped the run (empty when it did not).
run_once() {
  local attempt=$1 log fifo status_file pid_file runner streamer started=0 start now size last_size="" last_change
  shift
  log="$WORK/attempt-$attempt.log"
  fifo="$WORK/attempt-$attempt.fifo"
  status_file="$WORK/attempt-$attempt.status"
  pid_file="$WORK/attempt-$attempt.pid"
  : > "$log"
  mkfifo "$fifo" || exit 2
  HUNG=""
  # The output goes through a pipe, as it did before this script, and tee
  # copies it to the job log and to the file the checks below read. tail -f
  # let the job log fall minutes behind that file and dropped its end.
  tee "$log" < "$fifo" &
  streamer=$!
  # The subshell writes the tests' pid and exit status, and is what the script
  # waits on: the commands around the tests keep bash from replacing it with them.
  ( TEST_ATTEMPT=$attempt "$@" &
    echo $! > "$pid_file"
    wait $!
    echo $? > "$status_file" ) > "$fifo" 2>&1 &
  runner=$!
  start=$(date +%s)
  last_change=$start
  while kill -0 "$runner" 2>/dev/null; do
    sleep "$POLL"
    now=$(date +%s)
    size=$(wc -c < "$log")
    if [ "$size" != "$last_size" ]; then
      last_size=$size
      last_change=$now
    fi
    if [ "$started" -eq 0 ] && grep -qE "$STARTED_RE" "$log"; then
      started=1
    fi
    if [ "$started" -eq 0 ]; then
      if [ $((now - start)) -ge "$START_LIMIT" ]; then
        HUNG="no test had started after $START_LIMIT s"
      fi
    elif [ $((now - last_change)) -ge "$SILENCE_LIMIT" ]; then
      HUNG="nothing was printed for $SILENCE_LIMIT s while testing"
    fi
    if [ -z "$HUNG" ] && [ $((now - start)) -ge "$ATTEMPT_LIMIT" ]; then
      HUNG="the tests had not finished after $ATTEMPT_LIMIT s"
    fi
    if [ -n "$HUNG" ]; then
      echo "Stopping the tests: $HUNG."
      stop_tree "$runner" "$pid_file"
      break
    fi
  done
  wait "$runner" 2>/dev/null
  STATUS=$?
  # The tests' own status, when they ended. Killed with the subshell, they left
  # none, and the subshell's own (137) stands.
  if [ -s "$status_file" ]; then
    STATUS=$(cat "$status_file")
  fi
  # tee ends once every writer has closed the pipe. Something the test command
  # left running can hold it open, so stop waiting after FLUSH_WAIT seconds.
  wait_gone "$streamer" "$FLUSH_WAIT" || kill -KILL "$streamer" 2>/dev/null
  wait "$streamer" 2>/dev/null
  VERDICT=$(decide "$STATUS" "$log" "$HUNG")
}

# The exit status for a failed try: its own, unless it was stopped or crashed.
failure_status() {
  if [ "$STATUS" -ne 0 ] && [ "$STATUS" -lt 128 ]; then
    echo "$STATUS"
  else
    echo 1
  fi
}

boot_simulator
run_once 1 "$@"
case "$VERDICT" in
  pass) exit 0 ;;
  "fail "*)
    echo "::error title=Tests failed, then the simulator hung - not run again::First try: ${VERDICT#fail }"
    exit "$(failure_status)"
    ;;
  fail) exit "$STATUS" ;;
esac

echo "::warning title=Simulator hung - running the tests again::First try: ${VERDICT#retry }. No test had failed, so the tests run once more."

reset_simulators
boot_simulator
run_once 2 "$@"
case "$VERDICT" in
  pass)
    echo "The tests passed on the second try."
    exit 0
    ;;
  "retry "*)
    echo "::error title=Simulator hung twice::Second try: ${VERDICT#retry }. Rerun the failed job."
    exit 1
    ;;
  "fail "*)
    echo "::error title=Tests failed on the second try::Second try: ${VERDICT#fail }"
    exit "$(failure_status)"
    ;;
esac
exit "$STATUS"
