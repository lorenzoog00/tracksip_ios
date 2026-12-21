#!/usr/bin/env bash
# Builds the app and runs it on a simulator or on an iPhone, from the terminal: the same
# as choosing the destination in Xcode and pressing ⌘R. `make sim` and `make device`
# call it.
#
#   scripts/run-local.sh sim                  the simulator in $SIM (default "iPhone 18 Pro")
#   scripts/run-local.sh device               the first iPhone connected (cable or Wi-Fi)
#   DEVICE="Lorenzo's iPhone" scripts/run-local.sh device
#
# A device build is signed automatically for team 6T5DB8M42N. With the App Store Connect
# key of release-local.sh (~/.tracksip/asc.env), Xcode registers the iPhone and makes its
# profile by itself; without it, add your Apple ID in Xcode > Settings > Accounts once.
# The iPhone needs Developer Mode on (Settings > Privacy & Security).
set -euo pipefail

TEAM_ID=6T5DB8M42N
SCHEME=siptrack
PROJECT=siptrack.xcodeproj
BUNDLE_ID=com.lorenzoog.siptrack
DERIVED=build/local
SIM=${SIM:-iPhone 18 Pro}

cd "$(dirname "$0")/.."
fail() { echo "error: $*" >&2; exit 1; }

if ! xcodebuild -version > /dev/null 2>&1; then
  export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
fi

auth=()
if [ -f "$HOME/.tracksip/asc.env" ]; then
  # shellcheck disable=SC1091
  . "$HOME/.tracksip/asc.env"
  key="$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID:-}.p8"
  if [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ] && [ -f "$key" ]; then
    auth=(-allowProvisioningUpdates -authenticationKeyPath "$key"
          -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  fi
fi

# App Check: a Debug build proves itself with a debug token, which must be registered in
# the Firebase console (App Check > Apps > iOS > Manage debug tokens), or every server call
# fails with "could not be verified (App Check)". The registered one lives, outside the
# repository, in ~/.tracksip/appcheck-debug-token; it is set before every launch, because a
# reinstall can start the app with a new random token.
DEBUG_TOKEN_FILE="$HOME/.tracksip/appcheck-debug-token"
set_debug_token() {
  [ -f "$DEBUG_TOKEN_FILE" ] || { echo "warning: no $DEBUG_TOKEN_FILE; server calls will fail App Check." >&2; return; }
  xcrun simctl spawn "$1" defaults write "$BUNDLE_ID" GACAppCheckDebugToken "$(tr -d '[:space:]' < "$DEBUG_TOKEN_FILE")"
}

built_app() {
  find "$DERIVED/Build/Products/$1" -maxdepth 1 -name '*.app' | head -1
}

case "${1:-}" in
  sim)
    UDID=$(xcrun simctl list devices available | grep -F "    $SIM (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
    [ -n "$UDID" ] || fail "no simulator named \"$SIM\". See: xcrun simctl list devices available"
    echo "==> Building for $SIM"
    xcodebuild build -project "$PROJECT" -scheme "$SCHEME" -configuration Debug \
      -destination "id=$UDID" -derivedDataPath "$DERIVED" \
      CODE_SIGN_IDENTITY="Apple Development" -quiet
    APP=$(built_app Debug-iphonesimulator)
    [ -n "$APP" ] || fail "the build made no app."
    xcrun simctl boot "$UDID" 2> /dev/null || true
    # Show it: Xcode 27 shows simulators in DeviceHub, older ones in Simulator.app.
    xcode_apps="$(xcode-select -p)/../Applications"
    if [ -d "$xcode_apps/DeviceHub.app" ]; then
      open "$xcode_apps/DeviceHub.app" || true
    else
      open -a Simulator --args -CurrentDeviceUDID "$UDID" 2> /dev/null || true
    fi
    xcrun simctl bootstatus "$UDID" -b > /dev/null
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2> /dev/null || true
    xcrun simctl install "$UDID" "$APP"
    set_debug_token "$UDID"
    xcrun simctl launch "$UDID" "$BUNDLE_ID" > /dev/null
    echo "Running on $SIM."
    ;;

  device)
    list=$(mktemp)
    xcrun devicectl list devices --json-output "$list" > /dev/null
    UDID=$(/usr/bin/python3 - "$list" "${DEVICE:-}" <<'PY'
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
wanted = sys.argv[2]
for d in devices:
    props, hw = d.get("deviceProperties", {}), d.get("hardwareProperties", {})
    if hw.get("reality") != "physical" or hw.get("platform") != "iOS":
        continue
    if d.get("connectionProperties", {}).get("pairingState") != "paired":
        continue
    if wanted and props.get("name") != wanted:
        continue
    print(hw.get("udid", ""))
    break
PY
)
    rm -f "$list"
    [ -n "$UDID" ] || fail "no paired iPhone found${DEVICE:+ named \"$DEVICE\"}. Connect it by cable, tap Trust, and turn on Developer Mode."
    echo "==> Building for the iPhone $UDID"
    xcodebuild build -project "$PROJECT" -scheme "$SCHEME" -configuration Debug \
      -destination "id=$UDID" -derivedDataPath "$DERIVED" \
      DEVELOPMENT_TEAM="$TEAM_ID" ${auth[@]+"${auth[@]}"} -quiet
    APP=$(built_app Debug-iphoneos)
    [ -n "$APP" ] || fail "the build made no app."
    xcrun devicectl device install app --device "$UDID" "$APP" > /dev/null
    xcrun devicectl device process launch --device "$UDID" "$BUNDLE_ID" > /dev/null
    echo "Running on your iPhone."
    ;;

  *)
    sed -n '2,13p' "$0"
    exit 2
    ;;
esac
