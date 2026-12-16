#!/bin/bash
# Usage: watch-simulator-load.sh <output directory>
#
# Runs until it is killed. Every 30 seconds it adds to <output directory>/load.txt how
# loaded the Mac is: the load average, the swap in use and the six processes using the
# most processor. The app walkthrough in ci.yml runs it beside the UI test: when a step
# times out waiting for the app, this says whether the runner had anything to spare.
# On 2026-12-16 it showed a load average of 400 to 600 for a whole walk.
#
# It only reads counters: on a runner that busy, anything heavier (top, sample) took
# minutes to answer and added to the load.
set -u

out="$1"
mkdir -p "$out"

while true; do
  {
    echo "== $(date -u +%H:%M:%S) UTC"
    echo "load average $(sysctl -n vm.loadavg 2>/dev/null)"
    echo "swap $(sysctl -n vm.swapusage 2>/dev/null)"
    ps -Ao pcpu,pmem,comm -r 2>/dev/null | head -n 7 | awk '{ n = split($3, parts, "/"); print $1, $2, parts[n] }'
  } >> "$out/load.txt"
  sleep 30
done
