#!/bin/bash
# Removes TheGuard and everything it saved. Anything it paused is resumed first.
#   --from <folder>   where the app is, if not in an Applications folder
set -uo pipefail
FROM=""; case "${1:-}" in "") ;; --from) [ -d "${2:-}" ] || { echo "There's no folder at ${2:-that name}." >&2; exit 2; }; FROM="$(cd "$2" && pwd)" ;; *) echo "Usage: uninstall.sh [--from <folder>]" >&2; exit 2 ;; esac
stop() { echo "$1 Nothing was removed." >&2; exit 1; }

APPS=(); for d in ${FROM:+"$FROM"}; do APPS=("$d/TheGuard.app"); done
[ -n "$FROM" ] || APPS=("$HOME/Applications/TheGuard.app" "/Applications/TheGuard.app")
export THEGUARD_FOLDER="${THEGUARD_FOLDER:-$HOME/Library/Application Support/TheGuard}"      # so the app and this agree on what is removed
case "$THEGUARD_FOLDER" in /*/*) ;; *) stop "THEGUARD_FOLDER is $THEGUARD_FOLDER, which can't be right." ;; esac
ID=io.github.michaeljabbour.theguard; FOUND=""
running() { ps -axo pid=,args= | awk -v b="$1/Contents/MacOS/TheGuard" '{ p = $1; sub(/^ *[0-9]+ /, ""); if (index($0, b) == 1) print p }'; }

for APP in "${APPS[@]}"; do
  BIN="$APP/Contents/MacOS/TheGuard"; [ -x "$BIN" ] || continue
  FOUND=yes; ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist" 2>/dev/null || echo "$ID")"
  running "$APP" | xargs kill -TERM 2>/dev/null
  for _ in $(seq 1 100); do [ -z "$(running "$APP")" ] && break; sleep 0.1; done
  [ -z "$(running "$APP")" ] || stop "TheGuard is still open. Quit it from its menu, then try again."
  # If it crashed earlier, something may still be paused. The record is only deleted once that's been let go.
  "$BIN" --resume-all || stop "Couldn't check for paused apps."
  "$BIN" --open-at-login off >/dev/null 2>&1 || true          # it says no when it was never on
done
if [ -z "$FOUND" ] && [ -s "$THEGUARD_FOLDER/paused.json" ] && [ "$(tr -d '[:space:]' < "$THEGUARD_FOLDER/paused.json")" != "[]" ]; then
  stop "The app is gone, but it may have left something paused. Run ./scripts/install.sh, then this again."
fi
for APP in "${APPS[@]}"; do [ -d "$APP" ] && { rm -rf "$APP" || stop "$APP couldn't be removed."; }; done
rm -rf "$THEGUARD_FOLDER"
defaults delete "$ID" >/dev/null 2>&1
if [ -n "$ID" ]; then for d in Caches HTTPStorages "Saved Application State"; do rm -rf "$HOME/Library/$d/$ID" "$HOME/Library/$d/$ID.savedState"; done; rm -f "$HOME/Library/Preferences/$ID.plist"; fi
echo "TheGuard is gone."
