#!/bin/bash
# Builds VTVPro and launches it. Options: --no-open, --release
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=Debug; OPEN=1
for a in "$@"; do case "$a" in --no-open) OPEN=0;; --release) CONFIG=Release;; *) echo "Unknown option: $a" >&2; exit 2;; esac; done
command -v xcodegen >/dev/null || { echo "XcodeGen is required: brew install xcodegen" >&2; exit 1; }
xcodegen generate --quiet
xcodebuild -project VTVPro.xcodeproj -scheme VTVPro -configuration "$CONFIG" \
  -destination 'platform=macOS' -derivedDataPath build -quiet build
APP="build/Build/Products/$CONFIG/VTVPro.app"
echo "Built $APP"
if [ "$OPEN" = 1 ]; then open "$APP"; fi
