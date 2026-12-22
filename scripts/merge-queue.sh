#!/usr/bin/env bash
# Merges pull requests one after another, each once its CI on its current commit is green.
#
#   scripts/merge-queue.sh 281 282          281, then 282
#   scripts/merge-queue.sh --after 280 281  waits for 280 to be merged or closed, then 281
#
# Run it in the background: it can take an hour. For each pull request it waits for the CI
# run of its latest commit; a failed run is re-run once (the shared Mac sometimes kills a
# simulator or loses the runner), a second failure skips it. A draft is marked ready first.
# It prints MERGED #n, SKIP #n with the reason, and QUEUE DONE at the end.
#
# It never pushes, never touches main and never merges a pull request into main: dev only.
set -uo pipefail

GH=${GH:-$(command -v gh || echo /opt/homebrew/bin/gh)}

if [ "${1:-}" = --after ]; then
  first=$2; shift 2
  until [ "$($GH pr view "$first" --json state -q .state 2>/dev/null)" != OPEN ]; do sleep 60; done
  echo "#$first is $($GH pr view "$first" --json state -q .state)"
fi

for n in "$@"; do
  base=$($GH pr view "$n" --json baseRefName -q .baseRefName 2>/dev/null)
  [ "$base" = dev ] || { echo "SKIP #$n: it goes into '$base', and only pull requests into dev are merged here"; continue; }
  branch=$($GH pr view "$n" --json headRefName -q .headRefName)
  ok=1
  for attempt in 1 2; do
    sha=$($GH pr view "$n" --json headRefOid -q .headRefOid)
    while :; do
      st=$($GH run list -b "$branch" -w CI -c "$sha" -L 1 --json status,conclusion -q '.[0]|"\(.status) \(.conclusion)"' 2>/dev/null)
      [[ "$st" == completed* ]] && break
      sleep 90
    done
    [ "$st" = "completed success" ] && break
    if [ $attempt = 1 ]; then
      id=$($GH run list -b "$branch" -w CI -c "$sha" -L 1 --json databaseId -q '.[0].databaseId')
      $GH run rerun "$id" --failed > /dev/null 2>&1
      echo "RERUN #$n ($st)"
      sleep 120
    else
      ok=0
    fi
  done
  [ $ok = 1 ] || { echo "SKIP #$n: CI $st twice, read it with: gh run view --log-failed"; continue; }
  for _ in 1 2 3 4 5 6; do
    m=$($GH pr view "$n" --json mergeable -q .mergeable 2>/dev/null)
    [ "$m" != UNKNOWN ] && break
    sleep 10
  done
  [ "$m" = MERGEABLE ] || { echo "SKIP #$n: mergeable=$m (a conflict with dev: rebase it)"; continue; }
  [ "$($GH pr view "$n" --json isDraft -q .isDraft)" = true ] && $GH pr ready "$n" > /dev/null 2>&1
  if $GH pr merge "$n" --merge > /dev/null 2>&1; then echo "MERGED #$n"; else echo "SKIP #$n: the merge was refused"; fi
  sleep 15
done
echo "QUEUE DONE: $*"
