#!/bin/bash
# Fails unless an app is safe to publish.
#
# usage: verify-macos-app.sh <app> <version>
#
# Checks the signature, the hardened runtime, the entitlements of every
# architecture, and the bundle version.
set -euo pipefail

app="${1:?usage: verify-macos-app.sh <app> <version>}"
version="${2:?usage: verify-macos-app.sh <app> <version>}"

fail() {
  echo "error: $*" >&2
  exit 1
}

codesign --verify --deep --strict --verbose=2 "$app" || fail "invalid code signature"

app_version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
[[ "$app_version" == "$version" ]] || fail "the app is version $app_version, expected $version"

executable="$app/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")"
for arch in $(lipo -archs "$executable"); do
  signature="$(codesign -d --verbose=2 --arch "$arch" "$app" 2>&1)" || fail "$arch: cannot read the signature"
  entitlements="$(codesign -d --entitlements - --xml --arch "$arch" "$app" 2>/dev/null)" \
    || fail "$arch: cannot read the entitlements"

  # Any mention fails, even with a false value: it has no place in a release.
  if [[ "$entitlements" == *"com.apple.security.get-task-allow"* ]]; then
    fail "$arch: the app has the get-task-allow entitlement, so other processes could read its memory"
  fi
  if ! [[ "$signature" =~ flags=0x[0-9a-f]+\([a-z,-]*runtime ]]; then
    fail "$arch: the hardened runtime is off"
  fi
  # Without it the hardened runtime blocks the questions to Music and Spotify.
  if ! [[ "$entitlements" =~ com\.apple\.security\.automation\.apple-events\</key\>[[:space:]]*\<true/\> ]]; then
    fail "$arch: the Apple events entitlement is missing"
  fi
  echo "$arch: hardened runtime on, no get-task-allow"
done

echo "$app is ready to publish."
