#!/bin/bash
# Собирает «Sidecar 120.app», ставит в /Applications и запускает. Повторный запуск обновляет установленную версию.
set -euo pipefail
cd "$(dirname "$0")"
APP="/Applications/Sidecar 120.app"
BIN="$APP/Contents/MacOS/sidecar120"

swift build -c release
STAGE=".build/Sidecar 120.app"
rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS"
cp Support/Info.plist "$STAGE/Contents/"
cp .build/release/sidecar120 "$STAGE/Contents/MacOS/"
codesign --force --sign - "$STAGE"

if [ -x "$BIN" ]; then "$BIN" agent-remove 2>/dev/null || true; fi
pkill -f "^$BIN" || true
for _ in $(seq 50); do pgrep -qf "^$BIN" || break; sleep 0.2; done  # иначе open активирует закрывающуюся копию
rm -rf "$APP"
ditto "$STAGE" "$APP"
open "$APP"
echo "Установлено: $APP"
