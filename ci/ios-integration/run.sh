#!/bin/bash
set -euo pipefail

inputs="$RUNNER_TEMP/immich-integration-models"
fixture_log="$RUNNER_TEMP/immich-fixture.log"
python3 ci/ios-integration/immich-fixture.py "$inputs" > "$fixture_log" 2>&1 &
fixture_pid=$!
trap 'kill "$fixture_pid" 2>/dev/null || true' EXIT
curl --fail --silent --show-error --retry 10 --retry-connrefused --retry-delay 1 http://127.0.0.1:29864/health

device="$(xcrun simctl list devices available --json | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]["com.apple.CoreSimulator.SimRuntime.iOS-26-2"]
print(next(device["udid"] for device in devices if device["name"] == "iPhone 17 Pro"))
')"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcodebuild test-without-building -project HomeRoll.xcodeproj -scheme SemanticImmichIntegration \
  -destination "id=$device" -parallel-testing-enabled NO -derivedDataPath "$RUNNER_TEMP/immich-integration-build" \
  -resultBundlePath "$RUNNER_TEMP/immich-integration.xcresult" -test-timeouts-enabled YES \
  -default-test-execution-time-allowance 180 -maximum-test-execution-time-allowance 300 \
  CODE_SIGNING_ALLOWED=NO -quiet \
  2>&1 | tee "$RUNNER_TEMP/immich-xcodebuild.log"
grep -F '"GET /fixture/reconciled HTTP/' "$fixture_log"
