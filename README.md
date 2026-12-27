# TheGuard

**See what's using your computer, and who's watching or listening. Pause anything that gets out of hand.**

![The menu](docs/menu.png)

A small menu for Mac, Windows and Linux. It names the app in plain words, pauses a runaway one before it takes the computer down, and tells you when an app uses your camera, microphone or screen, with AI apps marked.

- **No account, and nothing about you leaves your computer** unless you press Ask, which hands app names, readings and crash reports to the AI tool you choose. Once a day it asks GitHub for the newest version number, and you can turn that off. On a Mac it asks for no permissions.
- Red, amber or green for every app, by shape as well as colour, with a pause button beside it.
- AI agents can check on the computer, and must ask before they pause anything.
- Uses the menus and alerts each system already has. No browser inside.

| | Mac | Windows | Linux |
|---|---|---|---|
| Apps, status, pause and resume | Yes | Yes | Yes |
| Pauses the biggest app in an emergency | Yes | Yes | Yes |
| Camera and microphone use | Yes | Yes | Yes |
| Screen use | Yes | Yes, for apps Windows records | Not yet |
| Agents can look, and ask | Yes | Yes | Yes |
| Crash reports | Explained | Listed | Listed |
| Graphics use, heat | Yes | Not yet | On most hardware |
| Live view, timeline, sounds | Yes | Not yet | Not yet |

## Install

**Mac.** Needs macOS 14 or later and Xcode or its command line tools.

```sh
git clone https://github.com/michaeljabbour/theguard.git && cd theguard
./scripts/install.sh
```

`./scripts/uninstall.sh` removes everything.

## What it does

| When | It |
|---|---|
| Memory is filling so fast it will run out within 90 seconds | Tells you which app is growing |
| Memory stays low for 15 seconds | Tells you which app is using the most |
| **Memory is nearly gone for 8 seconds** | **Pauses the app that's growing, or the biggest, and asks what to do** |
| Memory has recovered | Tells you it's safe to resume |
| The processor is flat out for a minute, or graphics for five | Tells you who, and that it isn't dangerous |
| The Mac is overheating | Tells you, and who is working it hardest |
| The Mac crashed since last time | Tells you when, what was running, and whether memory was the cause |
| An app uses your camera, microphone or screen for the first time | Tells you which one |
| Screen recording is stuck on an app that has quit | Offers to reset it |

**Pausing isn't free.** An app keeps its windows and memory, but the outside world doesn't wait: calls, downloads and connections can drop, and anything relying on that app waits too. That's why it happens by itself only when the alternative is losing everything.

It never pauses macOS, terminals, video calls, security tools, or any app you add to the list. It never quits anything unless you ask, twice. If TheGuard quits, everything it paused resumes. If it is killed outright, that happens the next time it opens.

![The menu](docs/menu.png)

## For AI agents

![An agent asking](docs/agent.png)

An agent can check how busy your Mac is before starting a build, and ask to pause something. You see which agent is asking and why, and you decide. It works the other way too: **Ask** opens Claude Code, Codex, Gemini, Copilot or another agent you have, with what TheGuard knows. See [how to connect one](docs/AGENTS.md).

## Windows and Linux

```sh
cd portable && cargo build --release
./target/release/theguard --guard
```

It sits in the tray. Without `--guard` it prints the same facts and exits. Linux needs a desktop with tray icons; on GNOME that means the AppIndicator extension. TheGuard pauses apps on Windows with a long-standing but undocumented system call, which some security software may question.

## Who's watching

![The live view](docs/live.png)

TheGuard doesn't guess. It reads what the system itself records. The menu always shows who is using the microphone, camera and screen now, or who used each one last today, with a count behind it. On a Mac it also lists the apps that can follow your keyboard and mouse. The first time an app uses the camera, microphone or screen, you're told.

It can't see an app that gets around the system's own records. On Windows that includes older ways of reading the screen; on Linux, apps that reach the camera through PipeWire show as "An app". When it can't tell, it says so.


## The console

![The console](docs/console.png)

All of the memory is 256 lines. The long ones are in use, grouped by app at true scale, and the large number is what's left. Reports and settings are in the same window.

macOS leaves dozens of reports behind, and most are notes about busy programs, not crashes. The console draws the week as a line that breaks on the day of a crash, explains each report in plain words, and keeps the technical text one click away. When your Mac has crashed more than once, it compares the crashes and tells you if they're the same problem. It keeps its own copy of each Mac crash report, because cleaning apps delete the originals.

![An earlier moment](docs/timeline.png)

Click or drag along the time record to see what was running at any moment of the last hour, day or three days, or press Replay to watch it in ten seconds. If something stood out, such as an app that keeps growing, it is named beside Replay.

## What it costs

With the menu closed, about a hundredth of one percent of a processor core in our test, and a few small writes a minute. It looks every five seconds, and the system wakes it when memory gets tight. Closing the menu throws it away, so there's nothing left to update.

## The flight recorder

TheGuard keeps about six weeks of readings, so that after a crash it can tell you what led up to it: memory, pressure, swap, processor, graphics, heat, the biggest ten apps, and what TheGuard did.

**It stays on your Mac.** It records app names and numbers, never file names, window titles or paths, in files only you can read. Everything TheGuard keeps fits in 100 MB: 60 for readings, 20 for crash reports, 15 for what agents asked for and 5 for logs. The oldest goes first, and removing the app removes all of it. To help with a bug report, `--export` prints it with the app names removed.

## What it can't do

**It can't prevent every crash.** Many kernel panics are bugs in macOS or a driver, and arrive with no warning. TheGuard helps with the kind that builds up: an app using memory until nothing else can run.

It also can't pause apps owned by another user, or Safari tabs, which macOS runs as its own.

## Try it

```sh
PG=~/Applications/TheGuard.app/Contents/MacOS/TheGuard
$PG --status      # one reading in the terminal
$PG --report 24   # what this Mac has been doing for the last day
$PG --demo all    # every alert, made up, with sound
```

See [how it's designed](docs/DESIGN.md), [why it's Swift and not Rust](docs/WHY-SWIFT.md), [what's next](docs/ROADMAP.md) and [how to help](CONTRIBUTING.md). MIT licensed.
