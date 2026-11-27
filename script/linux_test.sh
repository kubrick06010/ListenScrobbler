#!/usr/bin/env bash
# Builds and tests the portable SwiftPM package inside a GNU/Linux container.
#
# - The tree is copied into the container (not bind-mounted): SwiftPM resource
#   copying fails across Docker Desktop bind mounts.
# - Each test runs in its own process with a timeout. On swift-corelibs-
#   foundation, many URLProtocol-stubbed URLSessions in one process can hang
#   (see docs/DESKTOP_PORTS.md); every test passes in isolation.
set -euo pipefail
IMAGE="${SWIFT_IMAGE:-swift:6.1-jammy}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
docker run --rm -v "$ROOT":/src:ro -w /work "$IMAGE" bash -c '
  set -e
  tar -C /src --exclude=./build --exclude=./DerivedData --exclude=./dist \
      --exclude=./tmp --exclude=./.git --exclude=./.build -cf - . | tar -xf -
  swift build -c release --product listenscrobbler
  swift build --build-tests
  BIN=$(find .build -name "ListenScrobblerPackageTests.xctest" -type f | head -1)
  pass=0; fail=0
  for t in $(swift test --skip-build --list-tests 2>/dev/null); do
    case="${t/\//.}"   # Module.Class/test -> Module.Class.test
    if timeout 30 "$BIN" "$case" >/tmp/out 2>&1; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $t"; grep -E "error|failed" /tmp/out | head -5; fi
  done
  echo "tests: $pass passed, $fail failed"
  [ "$fail" -eq 0 ]
'
