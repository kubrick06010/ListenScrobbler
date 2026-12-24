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
    # About one test process in thirty never ends in this image, whatever the
    # test does, so one that runs out of time gets a second chance.
    status=0; timeout 20 "$BIN" "$t" >/tmp/out 2>&1 || status=$?
    if [ "$status" -eq 124 ]; then
      echo "timed out, trying again: $t"
      status=0; timeout 20 "$BIN" "$t" >/tmp/out 2>&1 || status=$?
    fi
    # A name that matches nothing also succeeds, with no test executed.
    if [ "$status" -eq 0 ] && grep -q "Executed 1 test" /tmp/out; then
      pass=$((pass+1))
    else
      fail=$((fail+1)); echo "FAIL $t (exit $status)"; grep -E "error|failed" /tmp/out | head -5 || true
    fi
  done
  echo "tests: $pass passed, $fail failed"
  [ "$fail" -eq 0 ] && [ "$pass" -gt 0 ]
'
