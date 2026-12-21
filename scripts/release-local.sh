#!/usr/bin/env bash
# Builds, signs and uploads TrackSip to TestFlight from the owner's Mac, by hand,
# the same way the `upload` job of .github/workflows/testflight.yml does.
#
#   scripts/release-local.sh               archive, export and upload what is checked out
#   scripts/release-local.sh --no-upload   stop after the .ipa (to check the signing)
#   scripts/release-local.sh --allow-dirty build even with uncommitted changes
#
# Needs, once (see "Building on the owner's Mac" in CLAUDE.md):
# - Xcode 27 in /Applications (or DEVELOPER_DIR pointing at another one).
# - The App Store Connect API key: ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8,
#   and its IDs in ~/.tracksip/asc.env:
#       ASC_KEY_ID=XXXXXXXXXX
#       ASC_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
#   (or ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH in the environment).
#
# Signing is automatic: with the API key, Xcode fetches or creates what it needs.
# The build number is a UTC timestamp, like CI's; MARKETING_VERSION is never touched,
# so bump it first if this version was already submitted for review (CLAUDE.md).
set -euo pipefail

TEAM_ID=6T5DB8M42N
SCHEME=siptrack
PROJECT=siptrack.xcodeproj

upload=true
allow_dirty=false
for arg in "$@"; do
  case "$arg" in
    --no-upload) upload=false ;;
    --allow-dirty) allow_dirty=true ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg (see --help)" >&2; exit 2 ;;
  esac
done

cd "$(dirname "$0")/.."

fail() { echo "error: $*" >&2; exit 1; }

# xcode-select may still point at the Command Line Tools, which have no xcodebuild.
if ! xcodebuild -version > /dev/null 2>&1; then
  export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
  xcodebuild -version > /dev/null 2>&1 \
    || fail "no Xcode found. Install Xcode 27, or set DEVELOPER_DIR to it."
fi
xcodebuild -version | head -1

# The App Store Connect API key.
if [ -f "$HOME/.tracksip/asc.env" ]; then
  # shellcheck disable=SC1091
  . "$HOME/.tracksip/asc.env"
fi
[ -n "${ASC_KEY_ID:-}" ] || fail "ASC_KEY_ID is not set (put it in ~/.tracksip/asc.env)."
[ -n "${ASC_ISSUER_ID:-}" ] || fail "ASC_ISSUER_ID is not set (put it in ~/.tracksip/asc.env)."
ASC_KEY_PATH=${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8}
[ -f "$ASC_KEY_PATH" ] || fail "no API key at $ASC_KEY_PATH."
[ "$(basename "$ASC_KEY_PATH")" = "AuthKey_${ASC_KEY_ID}.p8" ] \
  || fail "altool finds the key by its name: call the file AuthKey_${ASC_KEY_ID}.p8."
openssl pkey -in "$ASC_KEY_PATH" -noout 2> /dev/null \
  || fail "$ASC_KEY_PATH is not a valid private key."
# altool looks for AuthKey_<id>.p8 in this folder, besides its usual ones.
export API_PRIVATE_KEYS_DIR
API_PRIVATE_KEYS_DIR=$(dirname "$ASC_KEY_PATH")

# What is being shipped.
if [ "$allow_dirty" = false ] && [ -n "$(git status --porcelain)" ]; then
  fail "there are uncommitted changes; commit them or pass --allow-dirty."
fi
VERSION=$(grep -m1 -o 'MARKETING_VERSION = [^;]*' "$PROJECT/project.pbxproj" | cut -d' ' -f3)
BUILD=$(date -u +%Y%m%d%H%M)
OUT="build/release-$BUILD"
mkdir -p "$OUT"
echo "Releasing $VERSION ($BUILD) from $(git rev-parse --abbrev-ref HEAD) @ $(git rev-parse --short HEAD) into $OUT"

auth=(
  -allowProvisioningUpdates
  -authenticationKeyPath "$ASC_KEY_PATH"
  -authenticationKeyID "$ASC_KEY_ID"
  -authenticationKeyIssuerID "$ASC_ISSUER_ID"
)

# The Facebook SDK's download from GitHub releases fails now and then; retry, as CI does.
for attempt in 1 2 3 4; do
  if xcodebuild -resolvePackageDependencies -project "$PROJECT" -scheme "$SCHEME" -quiet; then
    break
  fi
  [ "$attempt" -lt 4 ] || fail "resolving packages failed 4 times."
  echo "Resolving packages failed (attempt $attempt of 4); trying again in $((attempt * 30)) s."
  sleep $((attempt * 30))
done

echo "==> Archive"
xcodebuild archive \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$OUT/SipTrack.xcarchive" \
  "${auth[@]}" \
  CURRENT_PROJECT_VERSION="$BUILD" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  -quiet

echo "==> Export"
cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>teamID</key><string>${TEAM_ID}</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>destination</key><string>export</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive \
  -archivePath "$OUT/SipTrack.xcarchive" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" \
  "${auth[@]}"

IPA=$(find "$OUT/export" -name '*.ipa' | head -1)
[ -n "$IPA" ] || fail "the export made no .ipa."
ls -lh "$IPA"

if [ "$upload" = false ]; then
  echo "Built $VERSION ($BUILD), not uploaded: $IPA"
  exit 0
fi

echo "==> Upload to TestFlight"
xcrun altool --upload-app --type ios --file "$IPA" \
  --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
echo "Uploaded $VERSION ($BUILD). It shows in TestFlight once Apple has processed it (usually 5-15 min)."
