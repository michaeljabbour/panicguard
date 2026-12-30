# TheGuard for Windows and Linux

One Rust program with the same words, rules and look as the Mac app. The [guide](../docs/GUIDE.md) describes how to use it; this page says what differs.

On Linux, the [release download](DOWNLOAD.md) needs no build. From 0.6.1 it includes the scripts that connect AI agents.

## Build and run

```sh
cargo build --release
./target/release/theguard --guard     # on Windows: .\target\release\theguard.exe --guard
```

It sits in the tray. On GNOME that needs the AppIndicator extension. The first time, four short pages show what it does, and nothing is switched on until you press Start.

To remove it, quit it from the tray and run `theguard --forget`. Delete the program only after the command succeeds.

If a program is still paused or the recovery record cannot be checked, TheGuard keeps its files. Check the folder shown in the error. A file named `paused.unreadable.*.json` is a damaged record that TheGuard saved earlier. Make sure affected programs are running again or have closed, then move that saved copy somewhere private outside the folder and retry.

## What differs from the Mac

| | Windows | Linux |
|---|---|---|
| How an app is paused | Every process of it is suspended | Every process of it is stopped with a signal |
| Who used the camera or microphone | From Windows' own record, including while TheGuard was closed | Only while TheGuard is looking |
| Who recorded the screen | Yes, for apps Windows records | Not yet. The time record says so in its Screen row |
| Graphics use, heat | Not yet | On most hardware |
| Sound | Built in | Needs `pw-play`, `paplay` or `aplay`. Without one it stays quiet |
| Crash reports | Listed, not explained | Listed, not explained |
| Checking your limits | In Settings, Subscriptions. Needs Python | In Settings, Subscriptions. Needs Python |
| Where it keeps things | `%LOCALAPPDATA%\theguard` | `~/.local/state/theguard` |

**If a window can't open**, because there is no display or the graphics driver won't start, everything still works from the tray menu, and notices go to the desktop's own notifications.

## Where everything is

```text
src/
  main.rs       The command line, reading the computer, pausing and letting go
  guard.rs      The part that stays running: looks, warns, answers, rescues
  desk.rs       The tray, what is in front, opening at login, the desktop's notifications
  notices.rs    What there is to say, in order, and until when
  feedback.rs   Writing a report, reading GitHub's answer
  sound.rs      The recordings, and playing them
  privacy.rs    Who is using the camera, microphone or screen; today.rs keeps the day's list
  claims.rs     Who holds what; turns.rs decides who is next, family.rs who belongs to whom
  run.rs        --claim, --renew and --release: a command run under a claim
  check.rs      What this computer is made of, and what about it can slow agents
  tools.rs      The AI tools here, and connecting them with ../scripts/connect-agents.py
  rubric.rs     What counts as trouble, read from rubric.json
  drill.rs      Every known way round the rules, tried with real programs
  line.rs       The private line agents and the command line use
  keep.rs       What is kept on disk; record.rs is the minute-by-minute record
  sessions.rs   What each agent session was doing, once a minute beside that record
  insight.rs    Who waits, limits, slowdowns, and what the sessions have running
  budgets.rs    Limits that were reported, asking for them when allowed, and what they do to a bid
  reports.rs    Crash reports; updates.rs finds the newest version and installs it, with the scripts beside it on Linux
  state.rs      What a window shows, and what a person can do there
  ui/           The windows. Each is a program of its own, started by the guard
tests/          The real program against real processes, desktop.py, a stand-in Linux desktop, download.py, the Linux download by itself, and update.rs, a whole update and restart
DOWNLOAD.md     The README inside the Linux download, packed by ../scripts/package-linux.sh
```

A window that crashes can't take the guard with it, and a closed one costs nothing.

## Test it

```sh
cargo test --release --locked --features unattended
```

| Also | What it does |
|---|---|
| `theguard --drill` | Checks that every alarm still rings |
| `dbus-run-session -- python3 tests/desktop.py target/release/theguard` | On Linux, reads the real tray menu and answers the real question |
| `../scripts/package-linux.sh 0.0.0 target/release/theguard <folder>`, then `python3 tests/download.py <the .tar.gz>` | On Linux, sets up agents from the unpacked download alone |
| `cargo run --release --features pictures -- --snapshot <folder>` | Draws every screen, without a display |

Two features exist only for tests. **`unattended`** lets them pause without a person to ask. **`pictures`** adds an invented computer. Neither belongs in a released build. Set `THEGUARD_FOLDER` to keep a test away from your own settings.
