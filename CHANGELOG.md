# Changes

## Unreleased

- On a Mac, each Claude Code session in the Claude app counts by itself, with its own points. Before, all of them and the app were one agent, so a session could be told it used memory that belonged to another session or to the app.

## 0.6.4, December 31, 2026

- Agents are told when to ask for a turn. Connecting a tool also adds a short skill that asks Claude Code, Codex and others to take a turn before heavy work. Each agent still decides whether to follow it. An open Claude Code session picks it up. Tools that are connected already are asked about once.
- **Check and repair** in **Settings → AI tools** goes over every connection at once. It points entries left from another copy of TheGuard at this one, adds a missing or old skill, and asks TheGuard itself for an answer. It says when each tool last connected, and only if TheGuard saw it. On a Mac it also tries out your session activity hooks and replaces those that lead nowhere. What you turned off, left unconnected or set up by hand stays as it is, and it says so for each tool.
- Gemini CLI and Qwen Code are known by name when they connect. On a Mac they were listed as unknown.
- Codex connects with the Python that comes with a Mac's developer tools. Before, it needed Python 3.11.
- Tools that have no settings file yet, such as a new Cursor or Copilot CLI, are found and connected.
- **Copy instructions** stays on the Bids page while agents bid. On a Mac it is also in **Settings → AI tools**.
- The Computer page on a Mac shows memory, disk, processor load and battery as gauges, puts what matters most first, and has separate Hardware and Containers views.
- On a Mac, connections, permissions, usage sources and quota advice are together in **Settings → AI tools**. Agent rules are in **Settings → AI agents**.
- Bidding never pauses work. Before, an agent that used more than it claimed, broke a limit or ran while memory was short could be frozen, with plenty of memory left. Now it is asked to use less, and at most starts nothing new.
- Agents' work is paused only when memory is nearly gone, the largest job first. The notice stays on screen until you choose **Quit it**, **Resume** or **Keep paused**. When memory has recovered it says so, and nothing resumes by itself. If you turned off pausing in an emergency, agents' work isn't paused either. This was tested by pretending that memory ran out, not on a computer that really did.
- Agents now ask you before they pause one of your apps. Before, the default was to pause it and tell you. If you chose an answer in **Settings → AI agents**, it stays.
- **Investigate** opens your agent from a crash, with the question, the crash report and what this computer was doing. On a Mac it is beside each startup failure and in **History → Crash reports**. On Windows and Linux it is in **Crash reports**, and now says which crash you mean.
- **Disk use** and **Ports** moved from Agents → Workload to the Computer page. On a Mac, apps that failed to start are there too, instead of among your agent sessions. On Windows and Linux, Issues open from Sessions and Rules from **Settings → AI agents**, as on a Mac.
- The menu shows which version you have.
- Copilot shows your plan's monthly allowance and what is left, also when an organization pays for your seat.
- Antigravity's own command-line tool is found where Antigravity installs it, and its five-hour and weekly limits are read once you allow it. You don't need a file.
- What is missing for a provider is said in plain words, with a link to install it.
- A new version shows up in the menu sooner. TheGuard looks for one when you open the menu or the console, and every few hours in between, at most once an hour. Before, it could take more than a day. Turning off **Look for new versions** still stops all of it.

## 0.6.3, December 30, 2026

- Watch agents bid. **Bids** is a new page in the console where each agent sits at a table with this computer's memory in the middle, drawn to scale. Chips are the points it has left. A bid is pushed forward and says what it counts for, with what waiting has added. A winner pays the house what the next best bid was and keeps the rest.
- Beside the table: who is next, and what was settled at what price. Click an agent to see why it waits, put it first, ask for less or hold it. Everything shown is what TheGuard has written down, so when nobody bids the table is quiet and says so.
- The old Turns page is now **Bids → Timeline**.
- This computer has its own page, Computer, and a line on Now. It looks by itself while the console is open. You can turn that off.
- It also finds an agent that runs through Intel translation, a wrong clock, a hosts file that sends an AI provider elsewhere, and a computer that hasn't restarted for two weeks.
- It shows much more of the machine: model, system, processor and its cores, work in line, heat, graphics, memory, and how worn the battery is. Nothing is saved or sent, and nothing that identifies you or the computer is read.
- Your AI tools are connected when you start TheGuard for the first time, unless you switch that off. If you update, TheGuard asks once. Windows and Linux can now connect and disconnect them in the app.
- Quota advice and bid adjustment are on by default. What you turned off stays off. On Windows and Linux, an earlier install keeps its saved setting, so turn them on in Settings, Subscriptions.
- Crash reports tells app crashes apart from the computer going down. The week's line breaks only when the whole computer crashed. An app crash is a small dip in a line that holds, and the marks on the time record follow the same rule.
- Each day with a crash says what happened under its name, such as "Mac crashed" or "3 app crashes". Clicking the day, or on Mac the line above it, shows its reports.
- On Mac, a restart nobody asked for that left no crash report now counts as the Mac going down. Before, it was among the routine notes.
- On Mac, an app crash is shown on the day it happened, also when macOS files its report again later. On Windows and Linux, an app that crashed on several days is shown on each of them.
- When agents wait for you, the menu, the console and the icon say so first, instead of "Your Mac is fine". Trouble with the computer and paused apps still come before that.
- After an update, a note says which version you have now. "Up to date" names the version, and goes away after a minute.
- Windows and Linux have a **Check now** button for new versions in Settings, General.
- Every section of Settings on Mac scrolls when the window is short. The last row under Sound and movement was cut off.
- The same things have the same names everywhere: Setup, Issues and Rules under Agents, Send feedback, and four choices for camera and microphone notices (first time, AI apps, every time, never).
- While warnings are snoozed, the menu says until when.
- Token counts are short, such as "48K of 272K". "Copied" changes back after a moment. The first-run choices say what they do for you.
- The Windows program no longer needs Microsoft's C++ runtime to be installed.
- See inside Docker. The **Computer** page lists each running container with its memory, how busy it is, its own limit, and the agent session whose folder it was set up in. It points out a container that keeps restarting, fails its health check or is close to its limit. OrbStack, Colima and Rancher Desktop work too on Mac.
- Docker's virtual machine counts as Docker on Mac. Before, its memory was listed as a part of macOS, so Docker looked small. The Computer page says how much more the machine holds than its containers use.
- Containers an agent starts count towards the memory it claimed. Before, that memory was set aside for the agent and counted as in use as well, so others waited longer than they had to.
- When Docker is why memory runs low, the notice names the container that uses the most.
- **Disk use** includes Docker images, build cache, volumes and stopped containers, Colima and Lima machines, and Ollama and LM Studio models. It says how much no container uses. TheGuard never deletes any of it.
- `--containers` prints the same list, and `--json` with it does so for programs. On Mac, `--check --json` printed the general status instead of the check. It now prints the check.
- The time record shows when an app used your camera or screen, not only the microphone. Point at a mark to see which app. Linux doesn't report who records the screen, and the row says so.
- Those marks stay for a week. Before, they were cleared at midnight, so yesterday always looked empty.
- The time record has some color: sage where an app watched or listened, amber where the processor, graphics, memory or a context was nearly full.
- A thin line shows which moment the time and readings above the record belong to while you point at it. On Mac, they no longer stay on a crash after the pointer has left its mark.
- When GitHub refuses a Copilot check because a permission is missing, TheGuard says which command adds it.

## 0.6.2, December 30, 2026

- Agents that are connected while TheGuard updates keep working. Before, they couldn't claim memory until they were restarted.
- Claude Code sessions show again when they wait for approval, fail or finish. Since Claude Code 2.1.345, TheGuard took each of those reports for a context reading, so a working session could look stuck.
- On Windows and Linux, clicking an agent that waits for you brings its terminal or editor to the front, as on Mac. GNOME and KDE on Wayland don't allow that, so the click opens Agents there.
- History keeps your subscription limits. It says when one was used up, when it started again, and how many sessions were rate limited meanwhile. Pick an earlier moment on Now to see the limits as they were.
- The voice speaks in short sentences: what happened, what TheGuard did, and what to do. Marshall and Kimberly have five phrasings of each, so it doesn't repeat itself.
- The voice says one thing at a time. Several alarms at once become one message, a repeat is shorter, and after three in half an hour it leaves it to the sound.
- The voice stays quiet while your camera or microphone is in use, and ends its sentence and stops when you pause or resume something.
- Strings on Mac sound like a harp, or like nylon or steel guitar strings: choose in Settings, Sound and movement. Every line in a view has its own note, a harder pull is brighter, and a sweep no longer repeats one note on a fixed beat.
- Touched strings stay quiet while an alert or a voice is playing.
- Agents can claim files without claiming memory. The answer is go at once, and anyone else on the same files is warned.
- Two sessions of one app on the same files are now warned about each other, when each has its own MCP connection.
- `--claim`, `--renew`, `--release` and `--turns` work on Windows and Linux as they do on Mac. A long command waits for room, keeps its claim and gives it back.
- Installing an update on Linux also updates the agent scripts beside the program. This starts with updates made from 0.6.2.
- Agents can reach TheGuard again right after an update on Windows. Before, the new version could start while the old one still held the connection, and agents were told it was not running.
- Agents → Workload can check this computer for what slows agents down: battery power, limits, low disk space, a virtual machine or a proxy. It runs only when you ask. Nothing is saved or sent, and nothing that identifies you or the computer is read.
- Windows and Linux can check your Codex, Antigravity and Copilot limits by themselves, every 30 minutes. It is off until you allow each one in Settings, Subscriptions, and needs Python 3.9 or later.
- On Windows and Linux a bid is also halved when a limit is about to run out before it resets. You choose how much of a limit to keep back and which providers agents may suggest instead, as on Mac.
- Install on Mac with Homebrew: `brew install --cask michaeljabbour/tap/theguard`.

## 0.6.1, December 30, 2026

- The menu, the console and the icon now start with agents that wait for you. The icon shows both signs: agents waiting, and apps using your microphone, camera or screen.
- See context and subscription limits in the menu and on Now, with reset times. [Claude, Codex, Antigravity, Copilot and Gemini](docs/USAGE.md) each report different things.
- Small and Large are redesigned on Mac. Large is one layout with context, limits and sessions beside the apps.
- Sessions carry the name of their folder instead of a code. Only the folder's name is kept, on this computer.
- Reports is now History. It says what sessions did, how long they waited for you, and which session changed most before a slowdown. Crash reports are inside.
- Agents has a Workload page: programs by session, the simulator and graphics processor, repeated MCP servers, open ports, and disk use when you ask.
- Agents can name the worktree and files they will change when they claim. Two agents on the same files in one worktree are both warned, and nothing is blocked. Agents in separate worktrees are left alone.
- Pick a moment from the last week in the console and see what each reporting agent session was doing then, with its tokens and memory. This works on Mac, Windows and Linux.
- Session history stays on this computer in at most 10 MB, without prompts. All records now fit in 110 MB, up from 100 MB.
- An optional receiver takes OpenTelemetry events from Claude Code and Codex, and shows each session's model, tokens and estimated cost under Agents. It listens on this computer only, only while you run it, and only to clients with your key. Prompts, replies and tool details are discarded.
- The Linux download includes the scripts that connect AI agents, so registration and session hooks no longer need a copy of the repository.
- Session setup finds a new Claude Code profile that has no settings file yet.
- Connect one agent or usage source at a time from the menu, Now or Settings. Review access and disconnect each independently.
- Check for updates directly from the menu, including when no update is pending. See download progress in the menu and Settings. Slow transfers can continue for up to 20 minutes.
- Enable optional quota-aware bidding and preview a resource request before starting work.
- Register Antigravity and see which Mac clients have requested and renewed turns.
- Identify repeated startup crashes on Mac, including Blender failures during Metal initialization.
- Report command outcomes and distinguish released reservations from successful runs.

## 0.5.4, December 28, 2026

- Switch between Small and Large on Mac to keep AI pressure beside the app list. Open Agents → Connections to compare registered clients with live MCP sessions and tool access.
- Register resource bidding on first launch or from Settings → AI agents. Reload clients to use the new tools. Existing client approvals stay under your control.
- The Amplifier hook now reports resumed sessions, usage, budgets, compaction and completed turns. Context estimates depend on what the client reports.
- Mac emergency pauses recheck process start times and installed paths. Sharing off blocks every agent tool. Bidding points return on a rolling hour.
- Windows and Linux export readings without app names by default, wait for 15 seconds of calm before reporting recovery, and preserve pause records if cleanup needs attention.
- Documentation and website pull requests use focused checks. Main and releases retain full platform tests.

## 0.5.1, December 28, 2026

- The Mac status item counts active apps. Expand system access for live use, permissions and earlier activity.
- The AI panel shows fractional CPU usage and recent context pressure when reported. First launch can set up local Claude Code and Codex hooks.
- Pointer sweeps follow crossing order at up to 120 frames per second. Quieter strings play off the main thread.
- Automatic update checks are limited to one per 24 hours across restarts.
- AI pressure opens in the Mac menu. Agents opens on Overview with live usage.
- Mac users can choose a side-by-side AI panel in General settings.
- Click Cool or another heat reading for thermal details.
- Reports open beside the menu and offer an optional seven-day summary for review. If the browser fails to open, the app keeps your draft.
- Resource-only MCP connections let agents discover turn-taking without app controls.
- Agent health shows surviving helpers and optional session and local model reports.
- Install verified stable releases from the menu, notice or settings.
- The homepage includes a hands-on agent health example.

## 0.5.0, December 2026

**New**
- Every app is a line: thickness is memory, movement is work, and felt holds it still. Four finishes.
- The console, with a record of the last three days that you can drag through or replay.
- AI agents take turns. They claim memory, wait, and give way when it runs short. TheGuard measures what each really uses.
- One notice at a time, with the rest as lines under it, and Earlier today for what you missed.
- Feedback: written in the app, sent by you on GitHub, and followed in the app. Agents can write one for you to read.
- Six recorded sounds and a choice of three recorded voices. The system's speech engine is gone.
- First run, a question before quitting while something is paused, and an installer that never leaves half an app.
- On the Mac, a right-click starts with the facts about what you clicked, and a small speaker in the menu turns the sound of the lines on.
- Windows and Linux have the panel, console, notices, sounds, feedback and the same rules for agents.

**Changed**
- On Windows, double-clicking TheGuard starts it in the tray.
- On the Mac it needs far less memory: about 25 MB until you open a window, and under 100 at its busiest. It used to reach 370.
- Its records now fit in 100 MB of disk.
- The day's list of who listened is no longer dropped when TheGuard starts.
- Agents can pause an app you haven't used for ten minutes, and tell you. You can make them ask first, or never.

## 0.4

The day's microphone, camera and screen use, apps that can follow the keyboard, app groups, a console that points out what stood out, and word of new versions.

## 0.1

As PanicGuard: pauses a runaway app before it takes the Mac down.
