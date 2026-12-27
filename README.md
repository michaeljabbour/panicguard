# PanicGuard

**Pauses a runaway app before it takes your Mac down with it.**

![Blender is paused](docs/paused.png)

When one app eats all your memory, a Mac can freeze so hard that you can't quit the thing causing it. PanicGuard sits in the menu bar, names the app responsible in plain words, and at the last moment pauses it. Nothing in the app is lost. You decide whether to resume it or quit it.

- **No permissions, no account, no network, no dependencies.**
- Red, amber or green for every app, with a pause button beside it.
- AI agents can check on your Mac, and must ask before they pause anything.
- About 2,500 lines of Swift, with tests for the rules that decide when to act.

## Install

Needs macOS 14 or later and Xcode or its command line tools.

```sh
git clone https://github.com/michaeljabbour/panicguard.git && cd panicguard
./scripts/install.sh
```

`./scripts/uninstall.sh` removes everything.

## What it does

| When | It |
|---|---|
| Memory is filling so fast it will run out within 90 seconds | Tells you which app is growing |
| Memory stays low for 15 seconds | Tells you which app is using the most |
| **Memory is nearly gone for 8 seconds** | **Pauses the biggest app and asks what to do** |
| Memory has recovered | Tells you it's safe to resume |
| The processor is flat out for a minute, or graphics for five | Tells you who, and that it isn't dangerous |
| The Mac is overheating | Tells you, and who is working it hardest |
| The Mac crashed since last time | Tells you when, what was running, and whether memory was the cause |
| Screen recording is stuck on an app that has quit | Offers to reset it |

It never pauses macOS, terminals, video calls, security tools, or any app you add to the list. It never quits anything unless you ask, twice. If PanicGuard quits, everything it paused resumes. If it is killed outright, that happens the next time it opens.

![The menu](docs/menu.png)

## For AI agents

![An agent asking](docs/agent.png)

An agent can check how busy your Mac is before starting a build, and ask to pause something. You see which agent is asking and why, and you decide. See [how to connect one](docs/AGENTS.md).

## Windows and Linux

`portable/` is a small engine for both, with the same data format: see what's using the computer, pause and resume from the command line, and let agents look. It has no menu, alerts or automatic pausing yet. Build it with `cargo build --release` in that folder.

## The console

![The console](docs/console.png)

macOS leaves dozens of reports behind, and most of them are notes about busy programs, not crashes. The console sorts them, explains each in plain words, and shows the full text. A second tab charts the last few days. Open it from the menu, or run `--reports` for the same thing in a terminal.

## The flight recorder

PanicGuard keeps a few days of readings, so that after a crash it can tell you what led up to it: memory, pressure, swap, processor, graphics, heat, the biggest five apps, and what PanicGuard did.

**It stays on your Mac.** There is no network code in this project. It records app names and numbers, never file names, window titles or paths, in a file only you can read, limited to about 8 MB. To help with a bug report, `--export` prints it with the app names removed.

## What it can't do

**It can't prevent every crash.** Many kernel panics are bugs in macOS or a driver, and arrive with no warning. PanicGuard helps with the kind that builds up: an app using memory until nothing else can run.

It also can't pause apps owned by another user, or Safari tabs, which macOS runs as its own.

## Try it

```sh
PG=~/Applications/PanicGuard.app/Contents/MacOS/PanicGuard
$PG --status      # one reading in the terminal
$PG --report 24   # what this Mac has been doing for the last day
$PG --demo all    # every alert, made up, with sound
```

See [how it's designed](docs/DESIGN.md), [why it's Swift and not Rust](docs/WHY-SWIFT.md), [what's next](docs/ROADMAP.md) and [how to help](CONTRIBUTING.md). MIT licensed.
