# TheGuard

**See what's using your computer, and who's watching. A steady hand on a busy machine.**

![The menu](docs/pictures/menu.png)

TheGuard is a small menu for Mac, Windows and Linux. [Try it in your browser](https://michaeljabbour.github.io/theguard/).

- **It keeps a runaway app from taking the computer down.** It names the app in plain words, and pauses it when memory is nearly gone. Pausing can be undone.
- **It tells you who's watching.** You're told when an app uses your camera, microphone or screen, with AI apps marked.
- **It makes AI agents take turns.** They claim memory before heavy work instead of all starting at once.
- **It keeps to itself.** No TheGuard account. Monitoring is local. Optional subscription refreshes use your signed-in provider tools. [What it keeps and what it asks the internet](docs/PRIVACY.md).

## Release status

**[Latest downloads](https://github.com/michaeljabbour/theguard/releases/latest)** for Mac and Linux. Windows builds from source while signing is pending. [Release history](CHANGELOG.md) · [Roadmap](docs/ROADMAP.md)

**0.6.4** never pauses an agent for its bid, gives connected agents a skill that says when to ask for a turn, reads Copilot and Antigravity limits through their own command-line tools once you allow it, and hands a crash to an agent to investigate. **0.6.3** looks inside Docker, gives the computer a page of its own, shows agents bidding live and adds camera and screen use to the time record. **0.6.2** fixed missed Claude Code approvals and agents losing their connection after an update. It also kept subscription limits in the history and gave the voice shorter sentences. **0.6.1** started the menu and console with the agents that need you, then context and subscription limits, and added History, a Workload page, warnings when agents edit the same files, and optional token and cost figures. [Connections](docs/AGENTS.md#connect) adds one agent or usage source at a time, with [usage and forecasts](docs/USAGE.md) for several providers. [See what changed](CHANGELOG.md).

**0.5.4** added Small and Large menus on Mac. Open **Settings → AI tools** to see which clients have TheGuard configured, which are connected now and what tools they can use. [Session reporting](docs/HEALTH.md) adds context usage and approval requests when clients report them.

## Install

Downloads are on [the homepage](https://michaeljabbour.github.io/theguard/#install) as each version comes out.

**Mac with Homebrew.** Needs macOS 14 or later. TheGuard still updates itself, and `brew upgrade` works too.

```sh
brew install --cask michaeljabbour/tap/theguard
```

**Mac from source.** Needs macOS 14 or later, and Xcode or its command line tools.

```sh
git clone https://github.com/michaeljabbour/theguard.git && cd theguard
./scripts/install.sh
```

Four small panels show what it does and what it will do by itself. Nothing is switched on at login until you press Start. `./scripts/uninstall.sh` removes the Mac app and its records. [Remove optional adapters separately](docs/HEALTH.md#privacy-and-removal).

**Linux download.** From 0.6.1, the archive also holds what AI agents need to connect. Unpack it somewhere it can stay and run `./theguard --guard`. [Its instructions](portable/DOWNLOAD.md) cover setup, moving and removal.

**Windows and Linux from source.** Needs Rust.

```sh
git clone https://github.com/michaeljabbour/theguard.git && cd theguard/portable
cargo build --release
./target/release/theguard --guard
```

It sits in the tray. On GNOME that needs the AppIndicator extension. [More about Windows and Linux](portable/README.md).

## How to read it

Every app is a line. **Thicker** holds more memory. **Moving** is working. A **bead** is watching or listening. **Felt**, the only green, means it's paused. Color and a shape appear only when something needs you.

Click an app to see its last hour, or use the button beside it to pause it. Right-click anything for the rest. The [guide](docs/GUIDE.md) covers all of it.

## What it does by itself

| When | It |
|---|---|
| Memory is filling so fast it will run out within 90 seconds (half an hour on Windows and Linux) | Tells you which app is growing, and offers to pause it |
| Memory stays low for 15 seconds | Tells you which app is using the most |
| **Memory is nearly gone for 8 seconds** | **Pauses the app that's growing, or the biggest, and asks what to do** |
| Memory has recovered | Tells you it's safe to resume |
| The processor is flat out for a minute, or graphics for five, on a Mac | Tells you who, and that it isn't dangerous |
| The Mac is overheating | Tells you, and who is working it hardest |
| The Mac crashed since last time | Tells you when, what was running, and whether memory was the cause |
| An app uses your camera, microphone or screen for the first time | Tells you which one |

**Pausing isn't free.** An app keeps its windows and memory, but the outside world doesn't wait: calls, downloads and connections can drop. That's why it happens by itself only when the alternative is losing everything.

It never pauses the system, terminals, video calls, security tools, or any app you add to the list. It never quits anything unless you ask, twice. When TheGuard quits, everything it paused resumes. If it is killed outright, that happens the next time it opens, and it says so.

## One notice at a time

![Notices](docs/pictures/notices.png)

The most important one is open, and the rest wait under it as lines: emergencies, then questions, then news. News leaves after 14 seconds unless you point at it. Questions stay. **Earlier today**, on the icon's right-click menu, has everything you missed.

## Tell us, and hear back

![Feedback](docs/pictures/feedback.png)

Choose **Send feedback** from the menu, press **Feedback** in the console, or right-click any notice. You see exactly what goes, then send it yourself on GitHub, where anyone can read it. TheGuard finds your report again by a short code and shows what came of it, including replies.

## Updates

Choose **Install and restart** when a new stable GitHub release appears. TheGuard checks every few hours and when you open it, at most once an hour, when enabled. Updating restarts monitoring and resumes held apps. Older builds that open the release page need one manual upgrade first.

## For AI agents

**[Register MCP for resource bidding](docs/AGENTS.md#connect)** once per client profile. On Mac, use the first-launch option or **Settings → AI tools**. Reopen sessions that are already open, and review the approval prompts. Session reporting and resource registration are independent.

Open **Agents → Sessions** to see what each agent is doing, how full its context is and what is left of your subscription. **Workload** shows what they started. [Connect local adapters](docs/HEALTH.md) for approvals, context estimates, retry counts, possible stalls and local model use.

![Agents overview with sample memory use, context pressure and approvals](docs/pictures/agents-overview.png)

An agent says how much memory its work needs, and starts when there's room. If several want it, the highest bid goes first, and nobody waits forever. A share is always kept free for you, and no bid can buy it. TheGuard measures what each agent really uses, whatever it says. When memory runs short, agents give way before your apps do.

With the full MCP toolset, an agent may ask to pause an app you aren't using. You decide each time, and one click undoes it. You can let them do it and only be told, or never allow it. No agent can quit an app, change a setting or send a report. [How to connect one](docs/AGENTS.md).

It works the other way too: **Ask** opens Claude Code, Codex, Gemini, Copilot or another agent you have, with what TheGuard knows. When an app crashes, **Investigate** opens your agent with the crash report and what this computer was doing at the time.

## The console

![The console](docs/pictures/console.png)

All of the memory is 256 lines, grouped by app at true scale, and the large number is what's left. Drag along the time record to see what was running at any moment of the last week. Crash reports are explained in plain words. Agents and settings are in the same window.

## What works where

| | Mac | Windows | Linux |
|---|---|---|---|
| Apps, status, pause and resume | Yes | Yes | Yes |
| Pauses the biggest app in an emergency | Yes | Yes | Yes |
| Camera and microphone use | Yes | Yes | Yes |
| Screen use | Yes | Yes, for apps Windows records | Not yet |
| Agents can look, take turns and pause | Yes | Yes | Yes |
| Notices, feedback, sounds and voice | Yes | Yes | Yes |
| The console and its time record | Yes | Yes | Yes |
| Crash reports | Explained | Listed | Listed |
| Graphics use, heat | Yes | Not yet | On most hardware |
| Warns when the processor, graphics or heat stays high | Yes | Not yet | Not yet |

## What it can't do

**It can't prevent every crash.** Many are bugs in the system or a driver, and arrive with no warning. TheGuard helps with the kind that builds up: an app using memory until nothing else can run.

It can't see an app that gets around the system's own records of who is watching, and it can't pause apps owned by another user, or single browser tabs.

## Find your way around

| To | Read |
|---|---|
| Use it, or run it from a terminal | [Guide](docs/GUIDE.md) |
| Know what it keeps and what it sends | [Privacy](docs/PRIVACY.md) |
| Connect an AI agent | [For AI agents](docs/AGENTS.md) |
| Change it | [Contributing](CONTRIBUTING.md), then [how it's built](docs/ARCHITECTURE.md) |
| Report a security problem | [Security](SECURITY.md) |
| See what changed, or what's next | [Changes](CHANGELOG.md), [roadmap](docs/ROADMAP.md) |

[All the documentation](docs/README.md) is one page away. The code is MIT licensed. The [recordings](sounds/README.md) are not.
