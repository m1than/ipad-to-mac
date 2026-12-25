#!/bin/bash
# Собирает готовый dist/Sidecar 120.app. Хватает Command Line Tools, Xcode не нужен.
set -euo pipefail
cd "$(dirname "$0")"
APP="dist/Sidecar 120.app"
ICONSET=".build/AppIcon.iconset"

swift build -c release

rm -rf "$APP" "$ICONSET"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ICONSET"
# Без Xcode SwiftPM помечает программу собранной под SDK 14.0, и macOS рисует ей старые кнопки вместо Liquid Glass.
vtool -set-build-version macos 14.0 "$(xcrun --sdk macosx --show-sdk-version)" -replace \
  -output "$APP/Contents/MacOS/sidecar120" "$(swift build -c release --show-bin-path)/sidecar120" 2>/dev/null
cp Support/Info.plist "$APP/Contents/"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Все размеры иконки — из одного PNG 1024×1024.
for size in 16 32 128 256 512; do
  sips -z $size $size Support/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) Support/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

plutil -lint -s "$APP/Contents/Info.plist"
xattr -cr "$APP"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "Собрано: $APP"
