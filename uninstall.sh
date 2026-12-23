#!/bin/bash
# Останавливает и полностью удаляет «Sidecar 120».
APP="/Applications/Sidecar 120.app"
BIN="$APP/Contents/MacOS/sidecar120"
if [ -x "$BIN" ]; then "$BIN" agent-remove --login 2>/dev/null || true; fi
pkill -f "^$BIN" || true
for _ in $(seq 50); do pgrep -qf "^$BIN" || break; sleep 0.2; done  # иначе open активирует закрывающуюся копию
rm -rf "$APP"
rm -f "$HOME/Library/Logs/sidecar120.log"
rm -rf "$HOME/Library/Application Support/Sidecar 120"
defaults delete local.sidecar120 2>/dev/null
echo "Удалено."
