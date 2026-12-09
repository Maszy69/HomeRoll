#!/bin/bash
set -euo pipefail

xcodebuild -version
archive="$RUNNER_TEMP/xcodegen.zip"
curl --fail --silent --show-error --location --retry 3 \
  "https://github.com/yonaskolb/XcodeGen/releases/download/${XCODEGEN_VERSION}/xcodegen.zip" \
  --output "$archive"
echo "$XCODEGEN_SHA256  $archive" | shasum -a 256 -c -
unzip -q "$archive" -d "$RUNNER_TEMP"
echo "$RUNNER_TEMP/xcodegen/bin" >> "$GITHUB_PATH"
