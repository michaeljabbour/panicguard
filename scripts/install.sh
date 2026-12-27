#!/bin/bash
# Builds TheGuard and puts it in ~/Applications. No admin password needed.
#   --to <folder>   put it somewhere else     --no-open   don't start it
# The copy you have stays, and keeps running, until the new one is built and checked.
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; DIR="$HOME/Applications"; OPEN=yes
while [ $# -gt 0 ]; do case "$1" in
  --to) [ -n "${2:-}" ] || { echo "Say which folder after --to." >&2; exit 2; }; mkdir -p "$2" 2>/dev/null; DIR="$(cd "$2" 2>/dev/null && pwd)" || { echo "There's no folder at $2, and it couldn't be made." >&2; exit 2; }; shift 2 ;;
  --no-open) OPEN=""; shift ;;
  *) echo "Usage: install.sh [--to <folder>] [--no-open]" >&2; exit 2 ;;
esac; done
DEST="$DIR/TheGuard.app"; BIN="$DEST/Contents/MacOS/TheGuard"; NEW=""; OLD=""; JOB=""; STOPPED=""; LOG="$(mktemp -t theguard-install)"

# One line that fills. Without a terminal that can redraw a line, each step is written once.
FANCY=""; [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] && FANCY=yes
LAST=""
line() {      # how full, from 0 to 100, and what is happening
  if [ -z "$FANCY" ]; then [ "$2" = "$LAST" ] || echo "$2"; LAST="$2"; return; fi
  local n=$(( $1 * 24 / 100 )) s="" i
  for ((i = 0; i < 24; i++)); do if [ $i -ge $n ]; then s="$s-"; elif [ $((i % 2)) = 0 ]; then s="$s~"; else s="$s^"; fi; done
  printf '\r%s %-24s' "$s" "$2"
}
clear_line() { [ -n "$FANCY" ] && printf '\r%-52s\r' ""; }
running() { ps -axo pid=,args= | awk -v b="$BIN" '{ p = $1; sub(/^ *[0-9]+ /, ""); if (index($0, b) == 1 && index($0, " --mcp") == 0) print p }'; }      # an agent's own connection is left alone

tidy() {
  [ -n "$JOB" ] && { pkill -TERM -P "$JOB"; kill "$JOB"; } 2>/dev/null
  [ -n "$OLD" ] && [ -d "$OLD" ] && [ ! -d "$DEST" ] && mv "$OLD" "$DEST"
  [ -n "$NEW" ] && rm -rf "$NEW"
  [ -n "$STOPPED" ] && [ -n "$OPEN" ] && [ -d "$DEST" ] && open "$DEST"
  rm -f "$LOG"
}
trap tidy EXIT; trap 'clear_line; echo "Stopped. Nothing was changed."; exit 130' INT TERM HUP
stop() { clear_line; echo "TheGuard couldn't be installed. $1" >&2; [ -d "$DEST" ] || [ -d "${OLD:-/nowhere}" ] && echo "The copy you had is still there." >&2; exit 1; }
room() { local k; k="$(df -k "$1" 2>/dev/null | awk 'NR == 2 { print $4 }')"; [ -z "$k" ] || [ "$k" -ge "$2" ]; }

xcrun --find swift >/dev/null 2>&1 || stop "It needs Apple's command line tools. Run: xcode-select --install"
room "$HERE" 512000 || stop "There isn't enough space to build it. Free up 500 MB and try again."

line 2 Building
"$HERE/scripts/build-app.sh" > "$LOG" 2>&1 & JOB=$!
while kill -0 "$JOB" 2>/dev/null; do
  p="$(tr '\r' '\n' < "$LOG" | sed -nE 's/^\[([0-9]+) ?\/ ?([0-9]+)\].*/\1 \2/p' | tail -1)"
  [ -n "$p" ] && line $(( 2 + 68 * ${p% *} / (${p#* } > 0 ? ${p#* } : 1) )) Building
  sleep 0.2
done
wait "$JOB" || { JOB=""; KEEP="${TMPDIR:-/tmp}/theguard-install.log"; cp "$LOG" "$KEEP"; clear_line; grep -E 'error:|rror' "$LOG" | sort -u | head -3 >&2; stop "The build didn't finish. The whole story is in $KEEP"; }
JOB=""

line 74 Copying
mkdir -p "$DIR" 2>/dev/null; [ -w "$DIR" ] || stop "You can't write to $DIR. Choose another folder with --to."
size="$(du -sk "$HERE/dist/TheGuard.app" | cut -f1)"; room "$DIR" $((size * 2)) || stop "There isn't enough space. It needs $((size / 1024 + 1)) MB."
# shellcheck disable=SC2015
NEW="$(mktemp -d "$DIR/.TheGuard.new.XXXXXX")" && ditto "$HERE/dist/TheGuard.app" "$NEW/TheGuard.app" || stop "It couldn't be copied to $DIR."
line 82 "Checking the signature"
# shellcheck disable=SC2015
codesign --verify --strict "$NEW/TheGuard.app" 2>/dev/null && "$NEW/TheGuard.app/Contents/MacOS/TheGuard" --help >/dev/null 2>&1 || stop "The new copy didn't pass its check. Run this again."

# Asked nicely, it lets go of anything it holds. It is never forced, because that would leave apps paused.
if [ -n "$(running)" ]; then
  line 88 "Closing the old one"; STOPPED=yes; running | xargs kill -TERM 2>/dev/null
  for _ in $(seq 1 100); do [ -z "$(running)" ] && break; sleep 0.1; done
  [ -z "$(running)" ] || { STOPPED=""; stop "The copy that's open didn't close. Quit it from its menu, then try again."; }
fi
line 94 "Putting it in place"
if [ -d "$DEST" ]; then OLD="$NEW/old.app"; mv "$DEST" "$OLD" || stop "The old copy couldn't be moved."; fi
mv "$NEW/TheGuard.app" "$DEST" || stop "It couldn't be put in place."
STOPPED=""; trap "exit 130" INT TERM HUP
if [ -z "$OPEN" ]; then line 100 Done; [ -n "$FANCY" ] && echo; echo "TheGuard is in $DIR."; exit 0; fi
line 98 Opening
open "$DEST" 2>/dev/null; for _ in $(seq 1 50); do [ -n "$(running)" ] && break; sleep 0.1; done; sleep 0.5
line 100 Done; [ -n "$FANCY" ] && echo
if [ -n "$(running)" ]; then echo "TheGuard is running. Look for the line in your menu bar."; else echo "TheGuard is in $DIR, but it isn't open. If another copy is running, quit that one, then open this."; exit 1; fi
