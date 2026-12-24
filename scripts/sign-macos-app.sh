#!/bin/bash
# Re-signs a built ListenScrobbler.app for distribution.
#
# usage: sign-macos-app.sh <app> [identity]
#
# The identity defaults to "-" (ad-hoc). Both kinds of signature use the
# hardened runtime and only the entitlements listed next to this script, which
# drops the get-task-allow entitlement Xcode adds to local builds.
set -euo pipefail

app="${1:?usage: sign-macos-app.sh <app> [identity]}"
identity="${2:--}"
entitlements="$(cd "$(dirname "$0")" && pwd)/ListenScrobbler.release.entitlements"
main_executable="$app/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")"

# Embedded code needs its own signature first, and an ad-hoc app with the
# hardened runtime cannot load it at all: library validation accepts only
# Apple's libraries when there is no Team ID. The app has none today.
nested="$(find "$app" -type f ! -path "$main_executable" -exec file -h {} + | grep 'Mach-O' || true)"
if [[ -n "$nested" ]]; then
  echo "error: the app contains embedded code that this script does not sign:" >&2
  echo "$nested" >&2
  exit 1
fi

timestamp="--timestamp"
if [[ "$identity" == "-" ]]; then
  timestamp="--timestamp=none"
fi

codesign --force --sign "$identity" "$timestamp" \
  --options runtime \
  --entitlements "$entitlements" \
  "$app"
