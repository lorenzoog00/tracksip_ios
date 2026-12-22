#!/usr/bin/env bash
# Runs the unit tests on the work simulator and says plainly how it went.
#
#   scripts/test-all.sh                      every unit test (about 12 minutes)
#   scripts/test-all.sh NightStoreTests ...  only these suites
#
# - Only the work simulator: SIM, "iPhone 17e" unless set. Never the owner's iPhone 18 Pro,
#   which is signed in to the real account, nor the one CI boots.
# - Waits while CI runs simulator tests on this Mac. They share it: two runs at once overload
#   it (the self-hosted runner has lost its connection that way), and the reset in
#   run-simulator-tests.sh kills a run in progress.
# - Reads the result bundle, not the log: counts and every failure. A test that "crashed with
#   signal term" was killed by a simulator reset, not by the code: its suite is run again on
#   its own, once, and only a second failure counts.
# - The walkthrough (siptrackUITests) is left out, as in CI's unit-test step.
#
# Exit 0 when everything passed. The full log is build/tests/last-run.log.
set -uo pipefail

SIM=${SIM:-iPhone 17e}
cd "$(dirname "$0")/.."
OUT=${TEST_OUT:-build/tests}
LOG="$OUT/last-run.log"
mkdir -p "$OUT"

if pgrep -f run-simulator-tests.sh > /dev/null; then
  echo "Waiting: CI is running simulator tests on this Mac."
  while pgrep -f run-simulator-tests.sh > /dev/null; do sleep 30; done
fi

run() {
  local only=()
  for suite in "$@"; do only+=("-only-testing:siptrackTests/$suite"); done
  xcodebuild test -project siptrack.xcodeproj -scheme siptrack \
    -destination "platform=iOS Simulator,name=$SIM" -derivedDataPath "$OUT" \
    -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO -skip-testing:siptrackUITests \
    ${only[@]+"${only[@]}"} > "$LOG" 2>&1
}

# Prints the summary of the newest result bundle. Its last line is "killed: <suites>" for the
# suites a simulator reset killed, "failed" for any other failure, or "passed".
summary() {
  local bundle
  bundle=$(ls -td "$OUT"/Logs/Test/*.xcresult 2>/dev/null | head -1)
  if [ -z "$bundle" ] || ! grep -q "Test run with" "$LOG"; then
    echo "The build failed:"
    grep -E " error: " "$LOG" | sort -u | head -20
    echo "failed"
    return
  fi
  xcrun xcresulttool get test-results summary --path "$bundle" > "$OUT/last-summary.json"
  python3 - "$OUT/last-summary.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print(f"{d['passedTests']} passed, {d['failedTests']} failed, {d['skippedTests']} skipped, of {d['totalTestCount']}")
killed, real = set(), []
for f in d.get("testFailures", []):
    name, text = f["testIdentifierString"], f["failureText"]
    if "signal term" in text or "signal kill" in text:
        killed.add(name.split("/")[0])
    else:
        real.append(f"  {name}: {text}")
for line in real:
    print(line)
if real:
    print("failed")
elif killed:
    print("killed: " + " ".join(sorted(killed)))
else:
    print("passed")
PY
}

run "$@"
result=$(summary)
echo "$result" | sed '$d'
verdict=$(echo "$result" | tail -1)

if [[ "$verdict" == killed:* ]]; then
  suites=${verdict#killed: }
  echo "A simulator reset killed: $suites. Running them again on their own."
  # shellcheck disable=SC2086
  run $suites
  result=$(summary)
  echo "$result" | sed '$d'
  verdict=$(echo "$result" | tail -1)
fi

echo "Log: $LOG"
[ "$verdict" = passed ]
