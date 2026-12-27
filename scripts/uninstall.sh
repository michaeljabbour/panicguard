#!/bin/bash
# Removes TheGuard and everything it saved. Anything it paused is resumed first.
set -uo pipefail
APP="$HOME/Applications/TheGuard.app"
[ -d "$APP" ] && "$APP/Contents/MacOS/TheGuard" --open-at-login off
pkill -TERM -f "$APP/Contents/MacOS/TheGuard" && sleep 1
rm -rf "$APP" "$HOME/Library/Application Support/TheGuard"
defaults delete io.github.michaeljabbour.theguard 2>/dev/null
echo "TheGuard is gone."
