#!/bin/bash
# Builds PanicGuard and puts it in ~/Applications. No admin password needed.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh
DEST="$HOME/Applications/PanicGuard.app"
pkill -TERM -f "$DEST/Contents/MacOS/PanicGuard" 2>/dev/null && sleep 1 || true
mkdir -p "$HOME/Applications"; rm -rf "$DEST"; cp -R dist/PanicGuard.app "$DEST"
open "$DEST"
echo "PanicGuard is running. Look for the shield in your menu bar."
