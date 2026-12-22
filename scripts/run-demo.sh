#!/usr/bin/env bash
# Builds the app and runs it in demo mode on the work simulator, for recording marketing
# footage: signed in as a fake demo user, with fake services and no Firebase
# (`-TracksipDemo YES`, Debug builds only), and a clean status bar.
#
#   scripts/run-demo.sh                          build, install and launch the demo
#   scripts/run-demo.sh --hour 23                the app runs in a time zone where it is 23:xx now
#   scripts/run-demo.sh --morning --hour 11      the morning after: last night was New Year's Eve
#   scripts/run-demo.sh --no-build               reinstall and relaunch the last demo build
#   scripts/run-demo.sh --no-status-bar          leave the status bar as it is
#   SIM="iPhone 17" scripts/run-demo.sh          another simulator (default "iPhone 17e")
#
# The demo lays its world out around the time the app reads. --hour picks the time zone
# (Etc/GMT±N) whose clock reads that hour now, so tonight's night started at 21:30 even
# when recording at noon; the date and the minutes stay real. The status bar is overridden
# by default (--clean-status-bar): full battery, wifi and cellular bars, and 9:41, or the
# app's time with --hour. Never the owner's "iPhone 18 Pro" nor
# CI's "iPhone Air". The build goes to build/demo-derived, its log to build/demo-derived/build.log.
set -euo pipefail

SCHEME=siptrack
PROJECT=siptrack.xcodeproj
# The demo installs as an app of its own (TRACKSIP_BUNDLE_SUFFIX, Debug only): its own files,
# defaults, notifications and Live Activity, never the simulator's real Tracksip.
BUNDLE_ID=com.lorenzoog.siptrack.demo
DERIVED=build/demo-derived
SIM=${SIM:-iPhone 17e}

cd "$(dirname "$0")/.."
fail() { echo "error: $*" >&2; exit 1; }
usage() { sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; }

build=1
status_bar=1
hour=""
morning=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --no-build) build=0 ;;
    --morning) morning=1 ;;
    --clean-status-bar) status_bar=1 ;;
    --no-status-bar) status_bar=0 ;;
    --hour)
      [ $# -ge 2 ] || fail "--hour needs a value from 0 to 23, like 23."
      hour=$2; shift ;;
    --hour=*) hour=${1#--hour=} ;;
    *) usage >&2; fail "unknown option: $1" ;;
  esac
  shift
done

zone=""
if [ -n "$hour" ]; then
  [[ "$hour" =~ ^[0-9]{1,2}$ ]] && [ $((10#$hour)) -le 23 ] || fail "--hour must be 0 to 23 (got \"$hour\")."
  # Hours ahead of UTC, kept within the zones that exist (UTC-12 to UTC+14).
  ahead=$(( (10#$hour - 10#$(date -u +%H) + 36) % 24 - 12 ))
  [ "$ahead" -ge -10 ] || ahead=$((ahead + 24))
  # Etc/GMT's sign is POSIX's: Etc/GMT-3 is three hours ahead of UTC.
  if [ "$ahead" -gt 0 ]; then zone="Etc/GMT-$ahead"; elif [ "$ahead" -lt 0 ]; then zone="Etc/GMT+$((-ahead))"; else zone="Etc/GMT"; fi
fi

case "$SIM" in
  "iPhone 18 Pro") fail "\"iPhone 18 Pro\" is the owner's simulator, signed in to their real account. Use the work simulator, iPhone 17e." ;;
  "iPhone Air") fail "\"iPhone Air\" is the simulator CI boots. Use the work simulator, iPhone 17e." ;;
esac

if ! xcodebuild -version > /dev/null 2>&1; then
  export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
fi

# The simulator by name, as scripts/run-local.sh finds it; a booted one first, so a second
# copy under another runtime is never booted.
udid_of() {
  xcrun simctl list devices "$1" | grep -F "    $SIM (" | head -1 \
    | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/' || true
}
UDID=$(udid_of booted)
[ -n "$UDID" ] || UDID=$(udid_of available)
[ -n "$UDID" ] || fail "no simulator named \"$SIM\". See: xcrun simctl list devices available"

if ! xcrun simctl list devices booted | grep -qF "($UDID)"; then
  echo "==> Booting $SIM ($UDID)"
  xcrun simctl boot "$UDID"
fi
# Show it: Xcode 27 shows simulators in DeviceHub, older ones in Simulator.app (as run-local.sh).
xcode_apps="$(xcode-select -p)/../Applications"
if [ -d "$xcode_apps/DeviceHub.app" ]; then
  open "$xcode_apps/DeviceHub.app" || true
else
  open -a Simulator --args -CurrentDeviceUDID "$UDID" 2> /dev/null || true
fi

LOG="$DERIVED/build.log"
if [ "$build" = 1 ]; then
  echo "==> Building $SCHEME (Debug) for $SIM"
  mkdir -p "$DERIVED"
  if ! xcodebuild build -project "$PROJECT" -scheme "$SCHEME" -configuration Debug \
      -destination "id=$UDID" -derivedDataPath "$DERIVED" \
      CODE_SIGN_IDENTITY="Apple Development" TRACKSIP_BUNDLE_SUFFIX=.demo -quiet > "$LOG" 2>&1; then
    echo "The build failed. Errors:" >&2
    grep -E "(error|fatal error): " "$LOG" | sort -u | head -20 >&2 || true
    echo "--- last lines of $LOG:" >&2
    tail -25 "$LOG" >&2
    exit 1
  fi
fi

# The .app whose bundle id is the app's (the products folder can hold others).
APP=""
for candidate in "$DERIVED/Build/Products/Debug-iphonesimulator/"*.app; do
  [ -d "$candidate" ] || continue
  id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$candidate/Info.plist" 2> /dev/null || true)
  if [ "$id" = "$BUNDLE_ID" ]; then APP=$candidate; break; fi
done
if [ -z "$APP" ]; then
  [ "$build" = 1 ] && fail "the build made no app with bundle id $BUNDLE_ID."
  fail "no demo build in $DERIVED yet: run it once without --no-build."
fi

xcrun simctl bootstatus "$UDID" -b > /dev/null

if [ "$status_bar" = 1 ]; then
  clock="9:41"
  # simctl refuses any time in the 00 hour ("non-ISO date/time string"): 12:MM, as a
  # 12-hour phone shows it.
  [ -z "$zone" ] || clock=$(TZ=$zone date +%H:%M | sed 's/^00:/12:/')
  xcrun simctl status_bar "$UDID" override --time "$clock" \
    --batteryState charged --batteryLevel 100 \
    --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 \
    || echo "warning: the status bar kept its own time; the demo runs anyway." >&2
fi

xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2> /dev/null || true
xcrun simctl install "$UDID" "$APP"
launch_args=(-TracksipDemo YES)
[ "$morning" = 0 ] || launch_args+=(-TracksipDemoMorning YES)
# simctl hands SIMCTL_CHILD_* to the app as its environment; TZ sets its time zone. Unset
# without --hour: an empty TZ would read as UTC.
if [ -n "$zone" ]; then export SIMCTL_CHILD_TZ=$zone; else unset SIMCTL_CHILD_TZ; fi
xcrun simctl launch "$UDID" "$BUNDLE_ID" "${launch_args[@]}" > /dev/null

echo
echo "Demo running on $SIM ($UDID): $BUNDLE_ID ${launch_args[*]}${zone:+ (time zone $zone)}"
if [ "$status_bar" = 1 ]; then
  echo "Status bar: $clock, full battery and bars. Clear it: xcrun simctl status_bar $UDID clear"
fi
echo "Record:     xcrun simctl io $UDID recordVideo --codec=h264 demo.mov   (Ctrl-C stops)"
