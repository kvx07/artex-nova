#!/bin/bash
# Assemble an ad-hoc signed ARTEX Nova.app and pack it into a compressed DMG.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-0.2.0}"
CONFIG="${2:-release}"
APP_NAME="ARTEX Nova"
STAGING="build/dmg-staging"
DMG="build/ARTEXNova-${VERSION}-macos.dmg"

./scripts/build_app.sh "${CONFIG}"

rm -rf "${STAGING}"
mkdir -p "${STAGING}"
cp -R "build/${APP_NAME}.app" "${STAGING}/${APP_NAME}.app"
cp LICENSE "${STAGING}/LICENSE"
cat > "${STAGING}/Install.txt" <<EOF
ARTEX Nova ${VERSION}
AGPL-3.0. A native derivative of BaaRai/ARTEX (https://github.com/BaaRai/ARTEX).

Drag "ARTEX Nova.app" to Applications.
The headless engine is inside the app bundle; the CLI "nova" is a separate build.
Data: ~/Library/Application Support/ARTEXNova/
EOF

rm -f "${DMG}"
hdiutil create -volname "ARTEX Nova ${VERSION}" -srcfolder "${STAGING}" -ov -format UDZO "${DMG}"
echo "OK: ${DMG}"
ls -lh "${DMG}"
