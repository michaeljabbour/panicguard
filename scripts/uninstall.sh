#!/bin/bash
# Removes PanicGuard and everything it saved. Anything it paused is resumed first.
set -uo pipefail
APP="$HOME/Applications/PanicGuard.app"
[ -d "$APP" ] && "$APP/Contents/MacOS/PanicGuard" --open-at-login off
pkill -TERM -f "$APP/Contents/MacOS/PanicGuard" && sleep 1
rm -rf "$APP" "$HOME/Library/Application Support/PanicGuard"
defaults delete io.github.michaeljabbour.panicguard 2>/dev/null
echo "PanicGuard is gone."
