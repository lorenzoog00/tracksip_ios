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
#
# Written for the macOS system bash (3.2), so no newer bash features.

set -u

START_LIMIT=${START_LIMIT:-1500}
SILENCE_LIMIT=${SILENCE_LIMIT:-360}
ATTEMPT_LIMIT=${ATTEMPT_LIMIT:-1800}
POLL=${POLL:-5}
STOP_GRACE=${STOP_GRACE:-20}
FLUSH_WAIT=${FLUSH_WAIT:-10}

# A line that means tests are running. Without parallel testing, xcodebuild prints
# "Testing started" only at the end, and Swift Testing prints its own lines
# ("◇ Test run started.", "✔ Test ends() passed after 0.1 seconds.").
STARTED_RE="^Testing started|Test [Ss]uite '.*' started|Test run started|Test [Cc]ase '.*' (passed|failed|skipped)"
# What xcodebuild says when the runner or the simulator never got going.
HANG_RE="The test runner hung before establishing connection|The test runner timed out while preparing to run tests|Test runner never began executing tests|Failed to establish communication with the test runner|Failed to clone device|Unable to boot (the )?(device|[Ss]imulator)"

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

# Asks a process tree to stop, then kills whatever is left after STOP_GRACE.
# The tree is listed first: once a parent dies, its children can't be found.
stop_tree() {
  local pid=$1 pids waited=0
  pids=$(tree_pids "$pid")
  kill -TERM $pids 2>/dev/null
  while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt "$STOP_GRACE" ]; do
    sleep 1
    waited=$((waited + 1))
  done
  kill -KILL $pids 2>/dev/null
}

# Runs a command for at most $1 seconds. simctl itself can hang when
# CoreSimulator is wedged.
run_limited() {
  local limit=$1 pid waited=0
  shift
  "$@" >/dev/null 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge "$limit" ]; then
      echo "Gave up on '$*' after $limit s."
      kill -KILL $(tree_pids "$pid") 2>/dev/null
      break
    fi
    sleep 1
    waited=$((waited + 1))
  done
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

# Runs the tests once and streams their output. Sets STATUS to the exit status,
# and HUNG to why the run counts as hung (empty when it did not hang).
run_once() {
  local attempt=$1 log fifo runner streamer started=0 start now size last_size="" last_change waited
  shift
  log="$WORK/attempt-$attempt.log"
  fifo="$WORK/attempt-$attempt.fifo"
  : > "$log"
  mkfifo "$fifo" || exit 2
  HUNG=""
  # The output goes through a pipe, as it did before this script, and tee
  # copies it to the job log and to the file the checks below read. tail -f
  # let the job log fall minutes behind that file and dropped its end.
  tee "$log" < "$fifo" &
  streamer=$!
  TEST_ATTEMPT=$attempt "$@" > "$fifo" 2>&1 &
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
      stop_tree "$runner"
      break
    fi
  done
  wait "$runner" 2>/dev/null
  STATUS=$?
  # tee ends once every writer has closed the pipe. Something the test command
  # left running can hold it open, so stop waiting after FLUSH_WAIT seconds.
  waited=0
  while kill -0 "$streamer" 2>/dev/null && [ "$waited" -lt "$FLUSH_WAIT" ]; do
    sleep 1
    waited=$((waited + 1))
  done
  kill "$streamer" 2>/dev/null
  wait "$streamer" 2>/dev/null
  if [ -z "$HUNG" ] && [ "$STATUS" -ne 0 ]; then
    if [ "$STATUS" -ge 128 ]; then
      HUNG="the test command crashed (exit $STATUS)"
    elif grep -qE "$HANG_RE" "$log"; then
      HUNG=$(grep -oE "$HANG_RE" "$log" | head -n 1)
    fi
  fi
}

run_once 1 "$@"
if [ "$STATUS" -eq 0 ] || [ -z "$HUNG" ]; then
  exit "$STATUS"
fi

message="First try: $HUNG."
# XCTest and the clone's lines say "Test case 'NightTests/ends()' failed";
# Swift Testing's own lines say "✘ Test ends() failed after 0.1 seconds".
failed_before=$( {
  grep -oE "Test [Cc]ase '[^']*' failed" "$WORK/attempt-1.log" | sed -E "s/^Test [Cc]ase '(.*)' failed$/\1/"
  grep -oE "Test [^ ]+ failed after" "$WORK/attempt-1.log" | sed -E "s/^Test (.*) failed after$/\1/"
} | head -n 5 | paste -s -d ' ' -)
if [ -n "$failed_before" ]; then
  message="$message Before that these tests failed, check them in the log: $failed_before"
fi
echo "::warning title=Simulator hung - running the tests again::$message"

reset_simulators
run_once 2 "$@"
if [ "$STATUS" -ne 0 ] && [ -n "$HUNG" ]; then
  echo "::error title=Simulator hung twice::Second try: $HUNG. Rerun the failed job."
  exit 1
fi
if [ "$STATUS" -eq 0 ]; then
  echo "The tests passed on the second try."
fi
exit "$STATUS"
