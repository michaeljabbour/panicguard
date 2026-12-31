# How it's built

Two programs share one design. The Mac app is Swift and SwiftUI with no dependencies. Windows and Linux share a Rust program in [`portable/`](../portable/README.md). They speak the same words, keep the same rules, and answer agents in the same shape.

## Where everything is

```text
Sources/TheGuardCore/   The Mac's rules. No windows, so everything here can be tested
  Watching/             Reading the Mac: sensors, programs, who is using the camera
  Rescue/               When to speak or step in, and how to pause and let go
  Agents/               Claims, turns, families of programs, the rubric, the drill, MCP
  Feedback/             Writing a report, reading GitHub's answer
  Record/               What is kept on disk, crash reports, new versions
  Look/                 Words, finishes, how lines move, what a right-click offers
Sources/TheGuard/       The Mac app
  App/                  Starting, quitting, first run, settings, sound, the command line
  Menu/                 The menu, its keyboard, and every right-click
  Notices/              One notice at a time, and Earlier today
  Console/              Now, Reports and Settings
  Agents/               The Agents tab, and turns in the running app
  Feedback/             The Feedback panel
  Look/                 Drawing lines, finishes, icons
  Checks/               Made-up data for pictures, and checks that drive the real windows
Tests/                  One folder for each of the two
portable/               Windows and Linux
sounds/                 The recordings, for all three systems
scripts/                Build, install, remove, check, release
site/                   The homepage
docs/                   What you're reading
.github/                Tests and releases, and the three feedback forms
```

Start with `App/Watch.swift`. It holds what the app knows now, and everything on screen reads from it.

## What happens every few seconds

1. `Sensors` reads memory, processor, graphics and heat. Every five seconds, or every second when things are tense or someone is looking.
2. `Policy` decides whether anything is worth saying. It has no side effects, so each rule has a test.
3. `Watch` acts on that: a notice, or in an emergency, a pause.
4. `Desk` measures each agent and everything it started, and compares that with what it claimed.
5. `Recorder` writes the reading down.

macOS also wakes the app the moment memory gets tight.

## How a notice gets on screen

`Watch.show` makes an `AlertItem`. Its kind decides its rank (emergency, question or news), its sound and whether it leaves by itself. Its key decides whether it's the same thing as one already there. `Watch.board` puts them in order, and `AlertStack` draws the first as a card and the rest as lines. To add a kind, add it to `AlertItem.Kind`, and the compiler asks for the rest.

## How feedback travels

`FeedbackNote` makes GitHub's address from what the person wrote and chose. `FeedbackDesk` opens it, and `FeedbackBook` remembers it by its code. Later `GitHub` reads the project's issues, and the book finds the ones that carry its codes. An agent's report arrives over the same private line as its other requests, and waits in the book until a person reads it.

## The rules that keep it safe

Change these only with great care. Each has tests that fail without it.

- **What is paused is written down first.** If that fails, nothing is paused. Whatever happens to TheGuard, that record lets everything go.
- **A program is known by its number and its start time,** so a number that was used again is never touched.
- **Watching and choosing have a lane of their own.** Nothing on it writes to disk or starts another program. On the Mac the pause itself then runs on the main thread, because it writes down what it pauses first.
- **Who is asking comes from the system,** never from what an agent says about itself.
- **No agent** can quit an app, change a setting, resume what an emergency paused, or send a report.
- **No bid** can use the memory kept free.
- **GitHub** hosts public release checks, user-requested downloads and issue tracking. Local agent metrics never enter the updater or feedback requests.

## How it's checked

| Run | What it proves |
|---|---|
| `swift test` | The rules, the menu, notices and feedback |
| `TheGuard --rehearse <folder>` | Every notice in its real window, then a real rescue of a throwaway program |
| `TheGuard --check-menu`, `--check-console`, `--check-agents` | The real windows, pressed as VoiceOver would. The screen has to be unlocked. With `CI` set, the agents check also brings a window to the front and uses the keyboard |
| `TheGuard --check-memory` | What TheGuard itself takes at rest, with its windows open, and after they close |
| `TheGuard --drill` | Every known way round the agents' rules, with real programs |
| `TheGuard --snapshot <folder>` | A picture of every screen in every finish |
| `scripts/check-coming.sh` | First run, quitting, and coming back after being killed |
| `scripts/check-install.sh` | Installing and updating, in a folder of its own |
| `cargo test` in `portable/` | Windows and Linux |

`THEGUARD_FOLDER` points TheGuard's files somewhere else, so a check never touches your own. It must be a full path. On the Mac it doesn't move settings: build with `BUNDLE_ID` set, as `scripts/check-install.sh` does, so a test copy keeps its settings apart too. On Windows and Linux the settings are in that folder. Beside it, `THEGUARD_KNOWS_USE=1` lets a test copy act at once instead of asking through its first ten minutes, so the checks can hold a program with no one to answer. Without `THEGUARD_FOLDER` it does nothing.
