#!/bin/bash
# Installs the cask the way a person would, opens it, removes it, and sees that nothing is left. For a Mac that can be thrown away.
set -euo pipefail
[ -n "${CI:-}" ] || { echo "This installs and removes TheGuard. Run it on GitHub, not on your own Mac." >&2; exit 2; }
NAME=michaeljabbour/tap/theguard; APP=/Applications/TheGuard.app; ID=io.github.michaeljabbour.theguard
running() { pgrep -f "TheGuard.app/Contents/MacOS/TheGuard" >/dev/null; }
wait_for() { for _ in $(seq 60); do "$@" && return; sleep 0.5; done; echo "Timed out: $*" >&2; return 1; }
gone() { ! running; }

TAP="$(brew --repository)/Library/Taps/michaeljabbour/homebrew-tap"
mkdir -p "$TAP"; cp -R Casks "$TAP/"; [ -d "$TAP/.git" ] || git -C "$TAP" init -q
brew trust --cask "$NAME"
brew style "$NAME"
brew audit --cask --strict --online "$NAME"
brew livecheck --cask "$NAME"

brew install --cask "$NAME"
codesign --verify --deep --strict "$APP"; spctl --assess --type execute --verbose=2 "$APP"
[ "$(defaults read "$APP/Contents/Info" CFBundleShortVersionString)" = "$(brew info --cask --json=v2 "$NAME" | jq -r '.casks[0].version')" ]
# macOS asks a person once whether to open a download. Nobody is here to answer, so this answers yes.
xattr -p com.apple.quarantine "$APP" || true
xattr -dr com.apple.quarantine "$APP"
open "$APP"; wait_for running
brew uninstall --cask "$NAME"
wait_for gone; [ ! -e "$APP" ]
brew install --cask "$NAME"
brew uninstall --cask --zap "$NAME"
[ ! -e "$HOME/Library/Application Support/TheGuard" ] && [ ! -e "$HOME/Library/Preferences/$ID.plist" ]
echo "The cask installs, opens, and leaves nothing behind."
