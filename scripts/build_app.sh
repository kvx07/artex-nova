#!/bin/bash
# Build ARTEX Nova.app — SwiftPM release binary + hand-assembled bundle (ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
APP_NAME="ARTEX Nova"
BUNDLE="build/${APP_NAME}.app"

echo "==> swift build -c ${CONFIG}"
swift build -c "${CONFIG}" --product ARTEXNova

echo "==> assemble bundle"
rm -rf "${BUNDLE}"
mkdir -p "${BUNDLE}/Contents/MacOS" "${BUNDLE}/Contents/Resources"
cp ".build/${CONFIG}/ARTEXNova" "${BUNDLE}/Contents/MacOS/ARTEXNova"
cp "Resources/Info.plist" "${BUNDLE}/Contents/Info.plist"
cp "Resources/AppIcon.icns" "${BUNDLE}/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "${BUNDLE}/Contents/PkgInfo"

echo "==> codesign (ad-hoc)"
codesign --force --deep --sign - "${BUNDLE}" 2>&1 | tail -2

echo "==> verify"
codesign --verify --verbose=1 "${BUNDLE}" 2>&1 | tail -2
/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "${BUNDLE}/Contents/Info.plist"
du -sh "${BUNDLE}"
echo "OK: ${BUNDLE}"
