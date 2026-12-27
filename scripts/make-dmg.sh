#!/bin/bash
# Builds a Release copy of VTVPro for Apple silicon and Intel, and packages it as
# dist/VTVPro-<version>.dmg. The version is MARKETING_VERSION in project.yml.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(awk -F'"' '/MARKETING_VERSION/ {print $2; exit}' project.yml)"

xcodegen generate --quiet
# Always ad-hoc signed: a personal development certificate would put its owner's
# email address in the download, and wouldn't satisfy Gatekeeper anyway.
xcodebuild -project VTVPro.xcodeproj -scheme VTVPro -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build/release -quiet \
  CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= ENABLE_HARDENED_RUNTIME=YES ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/stage" dist
ditto build/release/Build/Products/Release/VTVPro.app "$WORK/stage/VTVPro.app"
cp LICENSE "$WORK/stage/LICENSE.txt"
ln -s /Applications "$WORK/stage/Applications"
codesign --verify --deep --strict "$WORK/stage/VTVPro.app"

DMG="dist/VTVPro-$VERSION.dmg"
hdiutil create -volname "VTVPro $VERSION" -srcfolder "$WORK/stage" -ov -format UDZO "$WORK/out.dmg" >/dev/null
mv -f "$WORK/out.dmg" "$DMG"
echo "Created $DMG"
