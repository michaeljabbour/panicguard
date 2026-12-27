#!/bin/bash
# Builds TheGuard and puts it in ~/Applications. No admin password needed.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh
DEST="$HOME/Applications/TheGuard.app"
pkill -TERM -f "$DEST/Contents/MacOS/TheGuard" 2>/dev/null && sleep 1 || true
mkdir -p "$HOME/Applications"; rm -rf "$DEST"; cp -R dist/TheGuard.app "$DEST"
open "$DEST"
echo "TheGuard is running. Look for the shield in your menu bar."
