#!/bin/sh

# Xcode Cloud runs this before each xcodebuild. It is the only place a secret
# can reach the build there: Xcode Cloud passes a workflow's environment
# variables to these scripts, never to xcodebuild as build settings.
#
# TikTok's App Secret is the one build setting the GitHub TestFlight workflow
# passes on the command line (Info.plist reads it as $(TIKTOK_APP_SECRET), and
# the repo is public, so it is not committed). Here the workflow's secret
# environment variable of the same name is written into Info.plist instead.
# Without it the placeholder stays, and the TikTok SDK simply stays off.

set -eu

PLIST="$CI_PRIMARY_REPOSITORY_PATH/SipTrack/Info.plist"

if [ -n "${TIKTOK_APP_SECRET:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :TikTokAccessToken $TIKTOK_APP_SECRET" "$PLIST"
  echo "TikTokAccessToken set from the workflow's TIKTOK_APP_SECRET."
else
  echo "TIKTOK_APP_SECRET is not set on this workflow; the TikTok SDK stays off in this build."
fi
