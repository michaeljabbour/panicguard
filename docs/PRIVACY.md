# Privacy

TheGuard has no account, no analytics and no server. Monitoring runs locally. Optional provider checks, GitHub checks, feedback and the agent you choose for Ask have separate data flows described below.

## Subscription data

The optional collector stores numerical balances, usage amounts, provider and local slot labels, quota groups and timestamps in `~/.theguard-health/budgets.db` and `budgets.json`. Unknown group labels are hashed. It keeps up to seven days or 16,384 samples, pruning on new reports. Disable the sources and remove these two files to clear that history. The snapshots are excluded from issue summaries. The collector does not store prompts, original responses, credentials or user account names.

The file picker passes the selected JSON report to the local collector. Importing a file does not turn on remote checks. Refresh uses the provider’s installed CLI with its existing authentication. The CLI may contact its service and keep its own logs. Automatic refresh is opt-in per provider on every system, at most once every 30 minutes, independent of GitHub release checks. For Copilot, the GitHub CLI asks GitHub for your Copilot plan and its limits, and TheGuard keeps only the allowance, what is left and the reset. Claude status line and forwarded reports require no extra provider requests from TheGuard.

Connected clients get coarse quota and reset information while quota advice and agent sharing are on. Both start on, and either can be turned off. The optional Antigravity rule is a separate plain text file in the client's global rules folder. Recent startup classifications use local macOS diagnostics. The resource-only server can report a repeated failure warning for a requested tool when advice is enabled. It never returns stack traces.

## When it uses the internet

TheGuard checks public project information on GitHub and downloads an update when you request it. GitHub and its download servers see your internet address.

| Asks | When | To stop it |
|---|---|---|
| Is there a new version? | Every few hours, and when you open the menu or the console. At most once an hour. Versions up to 0.6.3: at most once every 24 hours | Settings, General, Look for new versions |
| Download a release | When you choose Install and restart | Skip the update |
| What came of my reports, and what has been reported already? | When you open Feedback, and once a day while a report of yours is open | Don't open Feedback. Without an open report it never asks by itself |

Optional [agent health adapters](HEALTH.md) store local counters and session state in `~/.theguard-health`. Model collectors contact only loopback addresses. An optional [telemetry receiver](#the-telemetry-receiver) listens on this computer only while you run it. The app does not send this data to GitHub.

What you type in Feedback is compared with other reports' titles on your own computer. It isn't sent while you write.

## What you can send

- **Feedback.** TheGuard only opens GitHub's own page, filled in. You read it and press the button there. It's public. It has what you wrote, a short code, and your version and system unless you switch them off. If you switch on the last hour, it adds twelve lines of memory, processor and graphics use, without app names.
- **Optional seven-day summary.** Off by default. It uses available samples to summarize memory, CPU and available GPU readings, hardware categories and the share of memory top-ten samples containing each recognized app. Other names are grouped as Other. It excludes raw logs, dates, paths, account names, serial numbers and prompts. Hardware and app combinations can still be identifying. Review the preview and your own text before continuing. The GitHub account that posts the issue is public.
- **Ask.** This opens an AI agent you already have, with app names, readings and crash reports. If that agent uses an online model, they go to its maker.

## What it keeps

On a Mac, in `~/Library/Application Support/TheGuard`, readable only by you. It never records window titles or what you type. The names of folders are kept in two places, marked below.

| File | Holds |
|---|---|
| `flight.jsonl` and `flight.*` | About six weeks of readings, the ten biggest apps by name, and what TheGuard did |
| `crashes` | Its own copy of Mac crash reports, because cleaning apps delete the originals |
| `today.json`, `access.json`, `met.json` | Which apps used the camera, microphone or screen, and when, for the last seven days; which are using them now; and which have been seen before |
| `events.json` | Earlier today, and a little before |
| `feedback.json` | Your reports, and what came of them |
| `paused.json` | What is paused now, so it can always be let go |
| `decisions.jsonl`, `record.jsonl` | What agents asked for and what they really used |
| `sessions.jsonl` and `sessions.*` | Once a minute, for each agent session reporting through an adapter: a shortened hash of its ID, the client, the name of the folder it works in, its state, the model name of a local runtime, token counts and the memory of its program. Beside them, how much of each subscription limit was used and when it starts again. Two weeks or more with five sessions at ten hours a day |
| `disk.json` | Only after you press Measure under Computer → Disk use: names of project folders, worktrees, caches, logs, container engines and local models with their sizes, to say what grew |
| `rubric.json`, `seal.json` | The rules for agents, and a seal that notices if something else changes them |
| `ask` | The question for an agent you asked. Deleted after half an hour |
| `last-crash.txt` | The name of the last crash report it told you about, so each is told once |
| `control.sock`, `guard.lock` | How programs reach the running app, and what keeps a second copy from starting. They hold nothing |

It all fits in 110 MB: 60 for readings, 20 for crash reports, 15 for agents, 10 for sessions and 5 for the rest. The oldest goes first. `./scripts/uninstall.sh` removes the app’s own records. Optional adapters have [separate removal steps](HEALTH.md#privacy-and-removal).

## What other programs can see

Programs that run as you can ask TheGuard for the same readings you see, and agents can write a report for you to read. They can't see a report you haven't sent, change a setting, or send anything. The connection is a file only you can open. Nothing listens on the network unless you start the telemetry receiver.

### The telemetry receiver

The [OpenTelemetry receiver](HEALTH.md#opentelemetry) is a separate command. The app never starts it, and it isn't running unless you ran it. While it runs:

- It listens on 127.0.0.1, port 4318. Other computers can't reach it. Programs on this computer can, so it refuses anything without a key. The key is in `~/.theguard-health/otel-key`, readable only by you, and in the client settings you paste it into. Programs that run as you can read both.
- It takes log events from Claude Code and Codex. It keeps the model name, token counts, estimated cost, context size, activity state, times and a shortened hash of the session ID.
- It discards everything else as it arrives. Codex sends tool arguments and tool output, and either client can send your account, email or, if you allow it, prompts. None of it is saved, logged or sent on.

Press Control-C to stop it, and the port closes.

An agent can name the files it is changing, to be warned when another agent is on them. TheGuard keeps those paths in memory while the claim lasts, and never writes them down or shows them to another agent.

### Workload, ports and disk use

While **Agents → Workload** is open, TheGuard reads the list of your running programs and their commands. While the **Computer** page shows open ports, it reads which programs listen on them. From a command it takes only the name of an MCP server. Anything that looks like a key, an address or an option is passed over. None of this is saved or sent, except the sizes in `disk.json`.

### Containers

While the **Computer** page is open, when you press **Measure** under **Computer → Disk use**, when a container engine is the reason for a memory notice, when you run `--containers`, or every few seconds while an agent has a memory claim or runs `docker`, TheGuard asks Docker or a similar engine on this computer what it is running. It uses the engine's own private connection, the one the `docker` command uses, and only ever sends requests that read.

- **Shown:** names of containers, projects and images, their state, memory, limits and processor use, and how much the engine keeps on the disk.
- **Compared, then forgotten:** the folders a container was set up in or uses, to find the agent session in the same folder. They are never shown.
- **Passed over:** the engine's answer also holds commands, labels, addresses and settings. TheGuard doesn't use them. It never asks for a container's environment, logs or files.
- **Kept:** nothing, except the sizes in `disk.json` and what a notice said. An engine on another computer is never asked, even if `DOCKER_HOST` names one.

### This computer

The **Computer** page shows what this computer is made of and what about it can slow agents down. TheGuard looks by itself every half minute while its console is open. On Windows and Linux, any open window of TheGuard counts. On Mac, turn off **Check automatically while the console is open** for manual checks with **Check again**. On Windows and Linux, the controls are **Look by itself** and **Look again**. Containers are the exception: they are listed whenever the page itself is open. `--check` prints the same. No agent tool offers it, though a program that can run commands as you can run `--check` too.

- **Checked:** battery and power saving, how many processors may be used, any memory limit on Linux, free disk space, whether it is a virtual machine where that can be told, whether a proxy is set, whether the hosts file sends a known AI provider elsewhere, whether the clock is right, whether an agent runs through Intel translation, and the time since the last restart.
- **Shown:** model, system version, processor, graphics, memory, heat, and the battery's charge and wear, where the system says.
- **Never read:** serial numbers or any other identifier, accounts, language or region, installed security software, and how much you type or move the mouse. A proxy's address is never shown or kept. From the hosts file only the names of AI providers are taken, not where they are sent.
- **The clock** is compared with the time in GitHub's answer to the daily look for a new version. Nothing extra is asked for. With that look turned off, the clock isn't compared.
- **Kept:** nothing. It stays in memory until TheGuard closes, and it is never sent.

### Resource registration

While its console is open, TheGuard looks for the AI tools on this computer and whether each has a TheGuard entry, at most every ten minutes. On Mac it also looks when you open **Settings → AI tools** or refresh the list. On Windows and Linux this needs Python 3.9 or later. The inventory returns client names, status and tool scope. Profile contents, command arguments, environment variables and credentials stay out of that summary.

After an MCP handshake, the server creates an empty file in the user’s private temporary directory under `theguard-mcp`. Its name contains the process ID, process start time, a recognized client label or “Unknown client”, and the tool scope. The server removes it when input closes. The view checks process identity and clears stale markers after an abrupt exit. These markers are local display hints. They grant no permissions and are excluded from issue reports.

The [MCP helper](AGENTS.md#connect) reads supported client configuration files locally. Applying changes adds the executable path and resource-only command to each profile, and a short skill file to the client's own skills folder. The skill holds the same path and general instructions, nothing about you. At first launch this is a switch that starts on, and nothing changes before you choose **Start**. If you had TheGuard before, it asks once, naming the tools it found. **No thanks** is remembered. **Settings → AI tools** connects or disconnects each one later. Review and removal operate locally. Client trust and approval settings stay under the client’s control. A connected agent can send resource requests and receive decisions. The resource-only tools exclude app controls and history. A client using a cloud model can pass tool results to its provider.

### Session reporting on Mac

The setup switch adds local event handlers to detected Claude Code and Codex profiles. Claude Code also gets a context status line if it has none. The collector receives the client event locally, extracts counters, timestamps, activity states, subscription use, the name of the folder the session works in and a hashed session identifier, and discards the original payload. It never opens transcripts. It also saves the process ID of the client, so TheGuard can measure its memory. Recent session data lives in `~/.theguard-health` and is pruned on subsequent events.

While TheGuard runs, it copies the latest state of each session into its own `sessions.jsonl` once a minute, on Mac, Windows and Linux. That is how the console shows sessions beside an earlier moment. The copy holds the name of the session's folder, such as "website", and no prompts, full paths, command arguments or process IDs. Agents can't read it through TheGuard's tools, and it is left out of exports, Ask and weekly issue diagnostics.

Disconnect in Settings → AI agents to remove the installed handlers. The history already kept stays until newer sessions replace it, or until you uninstall or delete the `sessions` files.
