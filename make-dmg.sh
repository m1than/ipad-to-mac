#!/bin/bash
# Собирает dist/Sidecar-120.dmg для GitHub Releases: приложение и ярлык «Программы».
set -euo pipefail
cd "$(dirname "$0")"
./build-app.sh
STAGE=".build/dmg"
rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "dist/Sidecar 120.app" "$STAGE/Sidecar 120.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -ov -volname "Sidecar 120" -srcfolder "$STAGE" -fs HFS+ -format UDZO dist/Sidecar-120.dmg
hdiutil verify -quiet dist/Sidecar-120.dmg
(cd dist && shasum -a 256 Sidecar-120.dmg > Sidecar-120.dmg.sha256)
echo "Built: dist/Sidecar-120.dmg"
