#!/usr/bin/env bash
# Lists functions, types and properties of the app that are declared and never used again:
# candidates to delete when a change has to pay for its lines (scripts/architecture-lock.py,
# swift_lines). A name is a candidate when it appears once in the app's targets and tests.
#
#   scripts/find-unused.sh
#
# Check each one before deleting it: a protocol requirement, an @objc or system callback
# (locationManagerDidChangeAuthorization, makeCoordinator...) or a name built by string is
# used without being named.
set -uo pipefail
cd "$(dirname "$0")/.."

TARGETS=(SipTrack Firebase "SipTrack Watch Watch App" SipTrackWidgets SipTrackActivityKit siptrackTests)
names() { grep -rhoE "$1" SipTrack Firebase | sed -E "$2" | sort -u; }
once() { while read -r name; do
  [ "$(grep -rwo -- "$name" "${TARGETS[@]}" 2> /dev/null | wc -l)" -le 1 ] && echo "$1 $name"
done; }

names '^\s*(static |private |fileprivate |@MainActor |nonisolated |override )*func [a-zA-Z_][a-zA-Z0-9_]*' 's/.*func //' | once func
names '^\s*(private |fileprivate |final |nonisolated |@MainActor )*(struct|enum|class|protocol) [A-Z][a-zA-Z0-9_]*' 's/.*(struct|enum|class|protocol) //' | once type
names '^\s*(static |private |fileprivate |@MainActor |nonisolated )*(var|let) [a-z][a-zA-Z0-9_]*' 's/.*(var|let) //' | once property
