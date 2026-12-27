#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --quiet
xcodebuild -project VTVPro.xcodeproj -scheme VTVPro -destination 'platform=macOS' \
  -derivedDataPath build -quiet test
echo "Tests passed"
