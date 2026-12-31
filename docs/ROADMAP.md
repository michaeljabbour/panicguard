# TheGuard roadmap

[Public downloads](https://github.com/michaeljabbour/theguard/releases/latest) · [Version history](../CHANGELOG.md) · [User guide](GUIDE.md) · [Agent setup](AGENTS.md)

The checkmarks below mean the feature is implemented. Each section groups completed work by release. Future work has no promised date.

## Shipped through 0.5.0

The [0.5.0 release](https://github.com/michaeljabbour/theguard/releases/tag/v0.5.0) includes Mac and Linux downloads. Windows users can build from source. See [platform differences](../portable/README.md).

### Keep the computer responsive

- [x] Monitor memory pressure, CPU, graphics activity and heat where the system reports them.
- [x] Identify runaway apps and pause one during a memory emergency.
- [x] Protect selected apps and let people resume paused work.
- [x] Ask before quitting with work still paused.
- [x] Group related apps and sort them by memory, CPU or GPU use.
- [x] Show the last hour of an app’s memory use from its row.
- [x] Scrub through three days of system history and replay a slowdown.
- [x] Bound local record storage and preserve the day’s access history across restarts.

### See who is using the system

- [x] Report microphone, camera and supported screen access.
- [x] Identify recognized AI apps in access notices and the daily record.
- [x] Show Mac apps allowed to follow keyboard input.
- [x] Flag a Mac screen capture that persists after the recording app exits.
- [x] Keep earlier notices available after the immediate alert is gone.

### Share resources across agents

- [x] Expose local status, reports and resource requests through MCP and the command line.
- [x] Let cooperating agents claim, renew and release memory.
- [x] Keep a configurable memory reserve for the person using the computer.
- [x] Queue requests for the same declared tool, such as a simulator.
- [x] Schedule turns by bid or arrival order, with limits on bidding.
- [x] Compare actual process-family memory use with the amount claimed.
- [x] Reduce or hold work under pressure and release expired claims.
- [x] Show decisions and let people change the rules, review recent outcomes and override a turn.
- [x] Control whether agents may pause an unused app, must ask first or cannot pause one.

### Make everyday controls easy to reach

- [x] Represent memory, work and pauses with interactive strings in four finishes.
- [x] Support keyboard navigation, context menus and reduced motion.
- [x] Offer recorded alerts and optional spoken emergency notices.
- [x] Guide first launch and offer login startup.
- [x] Detect published updates and notify the user.
- [x] Draft issues, review what will be shared and track GitHub replies.

## Shipped in 0.5.1

[Download 0.5.1 for Mac or Linux](https://github.com/michaeljabbour/theguard/releases/tag/v0.5.1). If you use 0.5.0, install this update manually once to get one-click updates for future releases.

### AI pressure and local models

- [x] Put AI pressure in the Mac menu with compact and side-by-side layouts.
- [x] Open Agents on an overview with live apps, memory, claims and recent decisions.
- [x] Distinguish a small fraction of whole-Mac CPU use from zero and show memory separately.
- [x] Show reported context usage by session and highlight the highest recent percentage. Mark missing data unavailable.
- [x] Flag reported approvals, repeated failures, rate limits and possible stalls. Ten minutes without progress is a reason to investigate, not proof of a hang.
- [x] Surface surviving helpers after a participating agent exits and let users mark expected work.
- [x] Offer Claude Code and Codex hook setup at Mac first launch, with refresh and removal in Settings. Clients retain their own approval controls.
- [x] Support Amplifier and generic event adapters, plus resource-only MCP registration for existing clients.
- [x] Show local model residency through Ollama and runtime counters from llama.cpp when their optional collectors are running.

### Menu, sound and reporting

- [x] Count distinct apps with detected live access in the Mac status item. Separate current access, keyboard permissions and earlier activity.
- [x] Open thermal details by clicking the heat reading.
- [x] Play quieter strings in pointer order and move playback off the UI thread.
- [x] Open the issue form beside the menu, preserve drafts if the browser fails and require review of optional seven-day summaries.
- [x] Aggregate recognized app usage, hardware and resource samples without attaching raw logs or arbitrary app names.
- [x] Limit automatic release checks to once per 24 hours across restarts.
- [x] Offer one-click installation of verified, published updates in supported builds.

## Shipped in 0.5.4

[Download 0.5.4 for Mac or Linux](https://github.com/michaeljabbour/theguard/releases/tag/v0.5.4) · [Connect your agents](AGENTS.md#connect)

- [x] Offer resource-only MCP registration during Mac onboarding and let existing users inspect or remove matching entries.
- [x] Switch between Small and Large from the Mac menu and keep the choice across launches.
- [x] Separate configured profiles, live MCP sessions and tool scope under Agents → Connections. Show active connections in the AI flyout.
- [x] Recheck process identity before emergency pauses on Mac and keep the Never pause picker consistent with installed paths.
- [x] Refuse agent tools when sharing is off and restore bidding points on a rolling hour.
- [x] Load the Amplifier hook from the integrations directory and report usage, compaction and end of turn.
- [x] Export readings on Windows and Linux with app names hidden by default. Wait for 15 seconds of calm before reporting recovery.
- [x] Keep portable recovery records when a program cannot resume or a saved record needs review.
- [x] Reuse Cargo builds and run focused checks for documentation and website pull requests.

## 0.6.1: people running many agents

[Latest stable downloads](https://github.com/michaeljabbour/theguard/releases/latest) · [See what changed](../CHANGELOG.md)

Mac, Windows and Linux have all of these unless noted. Windows builds from source while signing is pending.

- [x] Put who needs you first in the menu, in the console and on the icon.
- [x] Show context and subscription limits, with reset times, in the menu and on Now.
- [x] Warn when agents edit the same files, without collecting file contents.
- [x] Explain who is using the simulator, an emulator or the GPU without having reserved it.
- [x] Find MCP servers running more than once and estimate the memory in extra copies.
- [x] Tell a struggling provider from one failing session by comparing sessions.
- [x] Measure build output, caches, logs and worktrees on request, and say what grew.
- [x] Trace programs and their growth back to the session that started them.
- [x] Show open ports, their owners and ports held twice.
- [x] Summarize what happened in a period: turns, waits, errors and, on Mac, leftover helpers.
- [x] Name the session that changed most before a slowdown.
- [x] Open Connections from Now, the menu and Settings.
- [x] Authorize or disconnect individual clients, usage sources and session hooks. Import local quota files and preserve custom profiles.
- [x] Check for updates from the menu at any time, and see the download's progress.
- [x] Register Antigravity separately from Gemini CLI and optionally add coordination guidance.
- [x] Distinguish live connections, participation and recent renewals on Mac.
- [x] Show subscription windows, freshness, forecasts and history separately from context on Mac.
- [x] Support quota advice, optional bid reductions, deferral and owner-selected alternatives.
- [x] Classify repeated Mac startup failures and explain Blender Metal crashes.
- [x] Separate a released claim from reported success, failure, cancellation and expiration.

## 0.6.2: fewer missed moments

- [x] Read the reports of Claude Code 2.1.345 and later, so approvals, failures and finished turns show again.
- [x] Keep connected agents working while TheGuard updates.
- [x] Keep subscription limits in the history, and say when one was used up and how many sessions it held up.
- [x] Open the waiting session's window with a click on Mac, Windows and Linux, where the desktop allows it.
- [x] Say emergencies in short sentences, one thing at a time.
- [x] Make touched strings on Mac sound like a harp, nylon or steel.
- [x] Let agents claim files without memory, and warn two sessions of one app on the same files.
- [x] Run a command under a claim on Windows and Linux, as on Mac.
- [x] Update the Linux agent scripts along with the program.
- [x] Check limits by themselves on Windows and Linux when allowed, with the same bid forecasts as on Mac.
- [x] Check a computer on request for what slows agents down, without identifying it.

## 0.6.3: the whole computer in view

- [x] Look inside Docker: each container, the memory of its virtual machine, and the disk it holds.
- [x] Watch agents bid for the computer live.
- [x] Show when an app used the camera or screen in the time record, for a week.
- [x] Tell one crashed app apart from the whole computer going down.
- [x] Put agents that wait for you ahead of "Your Mac is fine", and use the same names everywhere.
- [x] Give the computer a page of its own that looks by itself, with four more checks and what the machine is made of.
- [x] Connect the AI tools found on a computer by default, and ask once after an update.

## 0.6.4: agents that take part, and are left to work

- [x] Never pause an agent's work for its bid or its claim. Only nearly running out of memory does, and the notice stays until you choose.
- [x] Teach connected agents when to ask for a turn, with a skill beside the connection.
- [x] Check and repair every agent connection with one button.
- [x] Read Copilot's plan limits for seats an organization pays for, and find Antigravity's own command.
- [x] Put connections, permissions and usage sources in one place in Settings on a Mac, and show the computer as gauges.
- [x] Hand a crash to an agent to investigate, with the report and what the computer was doing.
- [x] Look for a new version when TheGuard is opened.

## Release and validation work

- [x] Verify reload, approval and competing claims in Claude Code, Codex, Gemini CLI, Qwen Code, OpenCode and Copilot CLI. `scripts/check-clients.py` repeats this on Linux with the real clients and a stand-in for the model.
- [ ] Verify the same in Cursor, Antigravity and Amplifier, and on Mac and Windows.
- [ ] Test the full update and restart from a prior installation on every supported platform.
- [ ] Complete Windows signing before offering a Windows binary on the homepage.
- [x] Offer a Homebrew cask, from [a tap of its own](https://github.com/michaeljabbour/homebrew-tap).
- [ ] Gather opt-in reports from a wider range of computers, especially machines with 8 GB of memory.

## Longer-term milestones

**Before 1.0** — Investigate Linux screen-use coverage, Windows notification icons, translations, a VoiceOver review with daily users and usability testing of pause and resume.

**1.0** — Validate pressure limits against real emergency cases that people choose to share.

**Out of scope** — Required accounts, background analytics, memory cleaning and automatically quitting apps. See [privacy and network behavior](PRIVACY.md).
