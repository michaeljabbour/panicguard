#!/bin/bash
# Installs and updates a test copy in a folder of its own, with its own name for settings. Your copy isn't touched.
#   --remove   also checks uninstall.sh on that test copy. This deletes the test copy's settings and asks macOS to drop its login item.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
T="$(mktemp -d /tmp/theguard-install.XXXXXX)"; T="$(cd "$T" && pwd -P)"; export THEGUARD_FOLDER="$T/data" THEGUARD_KNOWS_USE=1 BUNDLE_ID="io.github.michaeljabbour.theguard.check$$"
D="$T/Apps with a space"; APP="$D/TheGuard.app"; BIN="$APP/Contents/MacOS/TheGuard"; bad=0; pids=()
# shellcheck disable=SC2154
trap 'for p in "${pids[@]:-}"; do [ -n "$p" ] && kill -KILL "$p" 2>/dev/null; done; rm -rf "$T"' EXIT
say() { if [ "$2" = yes ]; then echo "ok    $1"; else echo "FAIL  $1"; bad=1; fi; }
is() { if "${@:2}"; then say "$1" yes; else say "$1" no; fi; }
not() { ! "$@"; }
says() { grep -q -- "$1" "$T/out"; }
install() { ./scripts/install.sh --to "$D" "$@" > "$T/out" 2>&1; }
left() { [ -z "$(find "$D" -maxdepth 1 -name '.TheGuard*')" ]; }
same() { [ "$(stat -f %i "$APP")" = "$1" ]; }
frozen() { [[ "$(ps -o state= -p "$S")" == T* ]]; }
gone() { for _ in $(seq 1 30); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.1; done; return 1; }
start() { "$BIN" -autoPause NO -privacy never -updates NO -captureCheck NO -sounds NO -agentsPause tell -welcomed YES >/dev/null 2>&1 & P=$!; disown; pids+=("$P"); for _ in $(seq 1 80); do [ -S "$THEGUARD_FOLDER/control.sock" ] && break; sleep 0.1; done; sleep 0.3; for _ in 1 2 3 4 5; do "$BIN" --pause Dummy >/dev/null; sleep 0.4; frozen && break; done; }
printf '#include <unistd.h>\n#include <signal.h>\nint main(int c,char**v){if(c>1)signal(SIGTERM,SIG_IGN);for(;;)sleep(1);}' > "$T/d.c"; cc -o "$T/Dummy" "$T/d.c" || exit 1
"$T/Dummy" & S=$!; disown; pids+=("$S")

install --no-open; is "new: installs" test -x "$BIN"; is "new: says where" says "TheGuard is in"; is "new: plain steps without a terminal" says "^Copying$"; is "new: nothing left over" left
start; is "update: the old copy is open and holding an app" frozen; one="$(stat -f %i "$APP")"
SWIFT_FLAGS=--no-such-flag install --no-open; is "failed build: says so" says "couldn't be installed"; is "failed build: the old copy is untouched" same "$one"; is "failed build: and still running" kill -0 "$P"; is "failed build: nothing left over" left
./scripts/install.sh --to "$D" --no-open > "$T/out" 2>&1 & I=$!; sleep 1; kill -TERM "$I"; wait "$I" 2>/dev/null; is "stopped halfway: the old copy is untouched" same "$one"; is "stopped halfway: nothing left over" left; is "stopped halfway: says so" says "Nothing was changed"
install --no-open; is "update: a new copy is in place" not same "$one"; is "update: the old one closed" gone "$P"; is "update: nothing stays paused" not frozen; is "update: nothing left over" left
one="$(stat -f %i "$APP")"; bash -c 'exec -a "$0" "$1" stubborn' "$BIN" "$T/Dummy" & R=$!; disown; pids+=("$R"); sleep 0.3
install --no-open; is "won't close: says what to do" says "Quit it from its menu"; is "won't close: the old copy is untouched" same "$one"; is "won't close: isn't forced" kill -0 "$R"; kill -KILL "$R"
mkdir "$T/shut"; chmod 500 "$T/shut"; ./scripts/install.sh --to "$T/shut" --no-open > "$T/out" 2>&1; is "no permission: says so" says "can't write"
script -q "$T/tty" ./scripts/install.sh --to "$D" --no-open </dev/null >/dev/null 2>&1; if grep -q '~^~^' "$T/tty" && grep -q -- '---' "$T/tty"; then say "terminal: one line that fills" yes; else say "terminal: one line that fills" no; fi

if [ "${1:-}" = --remove ]; then
  remove() { HOME="$T/home" ./scripts/uninstall.sh --from "$D" > "$T/out" 2>&1; }
  mkdir -p "$T/home/Library/Caches/$BUNDLE_ID"
  start; kill -KILL "$P"; gone "$P"; is "remove: an app was left held" frozen
  mv "$APP" "$T/away.app"; remove; is "remove: with the app gone and something held, it won't" says "Nothing was removed"; is "remove: and the record is kept" test -s "$THEGUARD_FOLDER/paused.json"; mv "$T/away.app" "$APP"
  start; remove; is "remove: closes it" gone "$P"; is "remove: nothing stays paused" not frozen; is "remove: the app is gone" test ! -e "$APP"
  is "remove: its data is gone" test ! -e "$THEGUARD_FOLDER"; is "remove: its caches are gone" test ! -e "$T/home/Library/Caches/$BUNDLE_ID"; is "remove: its settings are gone" not defaults read "$BUNDLE_ID"
fi
[ $bad = 0 ] && echo "Installing passed."; exit $bad
