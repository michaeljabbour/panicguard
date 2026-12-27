#!/bin/bash
# Removes TheGuard and everything it saved. Anything it paused is resumed first.
set -uo pipefail
APP="$HOME/Applications/TheGuard.app"
[ -d "$APP" ] && "$APP/Contents/MacOS/TheGuard" --open-at-login off
pkill -TERM -f "$APP/Contents/MacOS/TheGuard"
for _ in $(seq 1 40); do pgrep -f "$APP/Contents/MacOS/TheGuard" >/dev/null || break; sleep 0.5; done
# If it crashed earlier, something may still be paused. The record is only deleted once that's been let go.
if [ -x "$APP/Contents/MacOS/TheGuard" ]; then "$APP/Contents/MacOS/TheGuard" --resume-all || { echo "Couldn't check for paused apps, so nothing was removed."; exit 1; }; fi
rm -rf "$APP" "$HOME/Library/Application Support/TheGuard"
defaults delete io.github.michaeljabbour.theguard 2>/dev/null
echo "TheGuard is gone."
