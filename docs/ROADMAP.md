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

## 0.5.4

[Latest stable downloads](https://github.com/michaeljabbour/theguard/releases/latest) · [Connect your agents](AGENTS.md#connect)

- [x] Offer resource-only MCP registration during Mac onboarding and let existing users inspect or remove matching entries.
- [x] Switch between Small and Large from the Mac menu and keep the choice across launches.
- [x] Separate configured profiles, live MCP sessions and tool scope under Agents → Connections. Show active connections in the AI flyout.
- [x] Recheck process identity before emergency pauses on Mac and keep the Never pause picker consistent with installed paths.
- [x] Refuse agent tools when sharing is off and restore bidding points on a rolling hour.
- [x] Load the Amplifier hook from the integrations directory and report usage, compaction and end of turn.
- [x] Export readings on Windows and Linux with app names hidden by default. Wait for 15 seconds of calm before reporting recovery.
- [x] Keep portable recovery records when a program cannot resume or a saved record needs review.
- [x] Reuse Cargo builds and run focused checks for documentation and website pull requests.

## 0.6.0 release candidate

- [x] Open Connections from Now, the small or large menu and Settings.
- [x] Authorize or disconnect individual clients, usage sources and session hooks. Import local quota files and preserve custom profiles.
- [x] Show current AI activity in Now and the compact menu. Keep manual update checks visible.

- [x] Register Antigravity separately from Gemini CLI and optionally add coordination guidance.
- [x] Distinguish live connections, participation and recent renewals on Mac.
- [x] Show subscription windows, freshness, forecasts and history separately from context on Mac.
- [x] Support quota advice, optional bid reductions, deferral and owner-selected alternatives.
- [x] Classify repeated Mac startup failures and explain Blender Metal crashes.
- [x] Separate a released claim from reported success, failure, cancellation and expiration.

## Release and validation work

- [ ] Verify client reload, approval and competing claims across supported clients.

- [ ] Test the full update and restart from a prior installation on every supported platform.
- [ ] Complete Windows signing before offering a Windows binary on the homepage.
- [ ] Offer a Homebrew cask.
- [ ] Gather opt-in reports from a wider range of computers, especially machines with 8 GB of memory.

## Exploring for people running many agents

| Next question | What works already | What remains |
| --- | --- | --- |
| Which approval should I handle first? | The overview counts reported approvals. | Build a queue that opens the right session. |
| Are agents editing the same files? | Work is grouped by process family. | Detect workspace collisions without collecting file contents. |
| Who is blocking the simulator or GPU? | Agents can reserve declared tools. | Explain contention from work outside those reservations. |
| Do I need all these MCP servers? | Surviving helpers are visible. | Identify redundant servers and estimate reclaimable memory. |
| Is the provider struggling? | A session can report retries and throttling. | Correlate failures across sessions using the same provider. |
| What is filling the disk? | TheGuard bounds its own history. | Track growth in build output, caches, logs and worktrees. |
| Which agent launched these workers? | Process families show grouped resource use. | Trace growth back to the spawning session. |
| Why will my server not start? | Local process activity is visible. | Identify port conflicts and the owning process. |
| What happened overnight? | The console keeps a system record and recent decisions. | Summarize completions, blocked work, errors and leftover helpers. |
| What triggered the slowdown? | System history and session reports are available separately. | Align session events with the system timeline. |

## Longer-term milestones

**0.6** — Investigate Linux screen-use coverage, Windows notification icons, translations, a VoiceOver review with daily users and usability testing of pause and resume.

**1.0** — Validate pressure limits against real emergency cases that people choose to share.

**Out of scope** — Required accounts, background analytics, memory cleaning and automatically quitting apps. See [privacy and network behavior](PRIVACY.md).
