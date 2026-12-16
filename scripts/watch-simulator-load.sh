#!/bin/bash
# Usage: watch-simulator-load.sh <pattern> <output directory>
#
# Runs until it is killed. Every 20 seconds it writes down what is using the Mac's
# processors and where the main thread is in the simulator process whose command line
# matches <pattern>. The app walkthrough in ci.yml runs it beside the UI test: when a step
# times out waiting for the app, these files say whether the app was busy, blocked, or
# starved by something else on the runner.
#
#   <output directory>/load.txt             the six busiest processes, each time
#   <output directory>/main-thread/<time>   one second of the main thread's stacks
set -u

pattern="$1"
out="$2"
mkdir -p "$out/main-thread"

while true; do
  now=$(date -u +%H%M%S)
  {
    echo "== $now UTC"
    # top's first sample has no processor figures, so it takes two and the second is kept.
    top -l 2 -n 6 -o cpu -stats pid,command,cpu,time 2>/dev/null \
      | awk '/^Processes:/ { sample++ } sample == 2' \
      | grep -E '^Load Avg|^CPU usage|^PID|^ *[0-9]+ '
  } >> "$out/load.txt"

  pid=$(pgrep -f "$pattern" | head -n 1)
  if [ -n "$pid" ]; then
    # At the lowest priority and for 45 seconds at most, so that looking does not slow
    # the app. Only the first thread of the report, the main one, is kept.
    perl -e 'alarm shift; exec @ARGV' 45 \
      nice -n 20 sample "$pid" 1 10 -mayDie -file "$out/sample.tmp" > /dev/null 2>&1
    if [ -f "$out/sample.tmp" ]; then
      awk '/^Call graph:/ { on = 1 } on && /Thread_/ { threads++ } threads >= 2 { exit } on' \
        "$out/sample.tmp" | head -n 150 > "$out/main-thread/$now.txt"
      rm -f "$out/sample.tmp"
    fi
  fi
  sleep 20
done
