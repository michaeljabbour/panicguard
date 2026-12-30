#!/bin/bash
# Checks arriving, quitting and coming back with the real program, in a folder of its own. It holds only a small program it starts itself.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
swift build >/dev/null || exit 1
G="$(swift build --show-bin-path)/TheGuard"; T="$(mktemp -d /tmp/theguard-check.XXXXXX)"; export THEGUARD_FOLDER="$T/f" THEGUARD_KNOWS_USE=1; bad=0; pids=()
# shellcheck disable=SC2154
trap 'for p in "${pids[@]:-}"; do [ -n "$p" ] && kill -KILL "$p" 2>/dev/null; done; rm -rf "$T"' EXIT
say() { if [ "$2" = yes ]; then echo "ok    $1"; else echo "FAIL  $1"; bad=1; fi; }
# The shell mustn’t report what we end ourselves.
set +m
gone() { for _ in $(seq 1 "$2"); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.1; done; return 1; }
# These are only for this run. The person's own settings aren't read or changed.
Q=(-autoPause NO -privacy never -updates NO -captureCheck NO -sounds NO -speak NO -agentsPause tell -welcomed YES -ranVersion 999)

printf '#include <unistd.h>\nint main(){for(;;)sleep(1);}' > "$T/d.c"; cc -o "$T/Dummy" "$T/d.c" || exit 1
cat > "$T/see.swift" <<'S'
import AppKit
let pid = Int32(CommandLine.arguments[2])!
if CommandLine.arguments[1] == "quit" { print(NSRunningApplication(processIdentifier: pid)?.terminate() ?? false) } else {
    let w = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
    let mine = w.filter { $0["kCGWindowOwnerPID"] as? Int32 == pid && ($0["kCGWindowBounds"] as! [String: Double])["Height"]! > 60 }      // taller than the menu bar
    print(mine.count); if !mine.isEmpty { FileHandle.standardError.write(Data("      \(mine.map { $0["kCGWindowBounds"]! })\n".utf8)) }
}
S
swiftc -o "$T/see" "$T/see.swift" || exit 1
"$T/Dummy" & D=$!; pids+=("$D")
frozen() { [[ "$(ps -o state= -p "$D")" == T* ]]; }
start() { "$G" "${Q[@]}" "$@" >"$T/log" 2>&1 & P=$!; pids+=("$P"); for _ in $(seq 1 50); do [ -S "$THEGUARD_FOLDER/control.sock" ] && return; sleep 0.1; done; }
hold() { for _ in 1 2 3 4 5; do "$G" --pause Dummy >/dev/null; sleep 0.4; frozen && break; done; if frozen; then say "$1: an app is held" yes; else say "$1: an app is held" no; fi; }
free() { if frozen; then say "$1" no; kill -CONT "$D"; else say "$1" yes; fi; }

"$G" --check-coming welcome || bad=1
start --as-login; sleep 2; say "login: no window opens" "$([ "$("$T/see" count "$P")" = 0 ] && echo yes)"
hold signal; kill -TERM "$P"; say "signal: goes at once" "$(gone "$P" 20 && echo yes)"; free "signal: nothing stays held"
start; hold "quit from outside"; "$T/see" quit "$P" >/dev/null; say "quit from outside: goes without asking" "$(gone "$P" 30 && echo yes)"; free "quit from outside: nothing stays held"
start; hold killed; kill -KILL "$P"; past="$(grep -o '"text"' "$THEGUARD_FOLDER/events.json" | wc -l)"; gone "$P" 20; if frozen; then say "killed: it was left held" yes; else say "killed: it was left held" no; fi
start; sleep 1; free "killed: the next start lets go first"; say "killed: and says so, once" "$([ "$(grep -o 'Dummy is running again' "$THEGUARD_FOLDER/events.json" | wc -l | tr -d ' ')" = 1 ] && echo yes)"
say "killed: what was written down before is still there" "$([ "$(grep -o '"text"' "$THEGUARD_FOLDER/events.json" | wc -l)" -gt "$past" ] && echo yes)"
say "killed: with one card" "$([ "$("$T/see" count "$P")" = 1 ] && echo yes)"; kill -TERM "$P"; gone "$P" 20
start --check-coming stuck; hold stuck; sleep 6; kill -TERM "$P"; say "stuck: still goes" "$(gone "$P" 80 && echo yes)"; free "stuck: and lets go"
for how in signal quit farewell; do
  "$G" --check-coming "$how" > "$T/out" 2>&1 & P=$!; pids+=("$P"); for _ in $(seq 1 200); do grep -q going "$T/out" && break; kill -0 "$P" 2>/dev/null || break; sleep 0.1; done
  grep -v going "$T/out"; grep -q FAIL "$T/out" && bad=1; say "$how: leaves within a second and a half" "$(grep -q going "$T/out" && gone "$P" 15 && echo yes)"
done
[ $bad = 0 ] && echo "Coming and going passed."; exit $bad
