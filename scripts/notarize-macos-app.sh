#!/bin/bash
# Notarizes a Developer ID signed app and staples the ticket to it.
#
# usage: notarize-macos-app.sh <app> <api-key.p8>
# environment: NOTARY_KEY_ID, NOTARY_ISSUER_ID
set -euo pipefail

app="${1:?usage: notarize-macos-app.sh <app> <api-key.p8>}"
key="${2:?usage: notarize-macos-app.sh <app> <api-key.p8>}"
credentials=(--key "$key" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

ditto -c -k --keepParent "$app" "$work/app.zip"
# Read the verdict instead of trusting the exit code, which only says that the
# submission went through.
xcrun notarytool submit "$work/app.zip" "${credentials[@]}" \
  --wait --timeout 45m --output-format json > "$work/result.json" || true
status="$(plutil -extract status raw "$work/result.json" 2>/dev/null || true)"
if [[ "$status" != "Accepted" ]]; then
  echo "error: notarization ended with status '${status:-unknown}'" >&2
  cat "$work/result.json" >&2
  submission="$(plutil -extract id raw "$work/result.json" 2>/dev/null || true)"
  if [[ -n "$submission" ]]; then
    xcrun notarytool log "$submission" "${credentials[@]}" >&2 || true
  fi
  exit 1
fi

xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
