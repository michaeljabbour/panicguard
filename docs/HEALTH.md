# Agent health

Open **Console → Agents → Sessions**. TheGuard measures participating process families through [agent sharing](AGENTS.md). Separate, optional adapters report what a session is doing. The two lists stay separate because several sessions can run in one app. A shared model can serve many sessions. Adding their memory figures together can count the same memory twice.

On Mac, expand a surviving helper to inspect its PID, memory, processor use and elapsed time since the agent closed. **Expected until exit** hides it until the process exits or TheGuard restarts. **Hide for now** lasts for the current view. TheGuard remembers up to 256 observed helpers in memory and checks process identity on each sample. Windows and Linux show surviving work grouped by agent. Work started outside the observed tree, including jobs inside a container, may be missed.

See [Subscription usage](USAGE.md) for billing windows, reset times, optional provider refreshes and quota-aware bidding.

## Reading the signals

- A claim renewal reserves resources. Only separate harness events provide evidence of progress. Completing a tool can count as progress even if its result was unhelpful.
- A possible stall means at least ten minutes without reported progress during an open operation. It can also be a long build. Approvals and throttling have their own states. After 15 minutes without updates the session becomes stale. Model observations become stale after 45 seconds. Sleep and disconnected adapters can produce gaps.
- Three reported failures or retries in a row flag a session for review. Success resets the counter. TheGuard does not inspect tool arguments to decide if calls are identical.
- Context figures are estimates from the most recent usage report. Cumulative tokens measure traffic. The reported context budget may end at the harness's compaction threshold, before the full window. The growth rate uses the last two timed samples. Compaction clears the old estimate.
- Health observations never trigger a pause, a termination, a bid or a model unload. The existing memory emergency and sharing rules still apply.

## Subscription limits

Claude Code's status line reports how much of the five-hour and weekly limits is used and when each resets. It does so on Pro, Max and Ultra plans, after the first answer in a session. TheGuard shows the newest figure any session sent. When a reset time passes, the figure is dropped until a new one arrives.

A limit turns amber at 75%, or earlier when it is being used well ahead of time. Codex, Antigravity, Copilot and Gemini need [a usage source](USAGE.md). API keys have no limit to show. While a session reports, limits are kept with the session history. **History** then says when one was used up, when it started again, and how many sessions were rate limited meanwhile. An earlier moment on **Now** shows the limits as they were.

## Workload

**Agents → Workload** looks again every few seconds while it is open, and not otherwise.

- **Workers by session** follows each program up to the session that started it. A program whose parent has exited, or that runs in a container, can be missed.
- **Shared tools** compares who is using the simulator (on Mac) or an emulator, and the graphics processor, with who reserved it through TheGuard.
- **MCP servers** are recognized by the package or script in their command. The memory in extra copies is what running each only once would save. That is an estimate, because sessions can't always share a server.
- **Open ports** lists programs of yours that listen. A port held twice means which program answers depends on the address.
- **Containers** lists what runs in Docker. Memory is counted as `docker stats` does, without files it only keeps at hand. Processor use needs two looks, so it appears after a few seconds. "Same folder as" means the container was set up in, or uses, the folder of that session. It doesn't prove the session started it. TheGuard never starts, stops or changes a container.
  - On Mac it asks Docker Desktop, OrbStack, Colima and Rancher Desktop, on Windows Docker Desktop, and on Linux Docker while it runs. Podman and engines on other computers aren't read.
  - On Mac and Windows containers run in a virtual machine, which can hold far more memory than they use. On Windows it is shared with WSL. On Linux there is no such machine, except with Docker Desktop, whose machine isn't measured.
- **Disk use** is measured only when you press the button. It covers build output, caches, logs, containers, local models, agent records and the worktrees of your open sessions, and compares with the last time. TheGuard never deletes any of it.
- **This computer** is checked only when you press the button, or run `--check`. It shows what can slow agents or stop them: battery power and power saving, limits on processors and, on Linux, on memory, low disk space, a virtual machine, and whether a proxy is set. Anything the system doesn't say is shown as unknown. [What it leaves alone](PRIVACY.md#this-computer).

## Looking back at a slowdown

**Console → History** lists slowdowns: memory pressure, or a processor flat out for two minutes or more. Each names the session that changed most in the ten minutes before. The change is measured. That it was the cause is a guess.

Open **Console → Now**, choose **Week** and click the slow moment. The sessions button beside the time record then lists each session at that moment: what it was doing, its reported tokens, and the memory of its program with everything it started. This works on Mac, Windows and Linux. A session needs one of the adapters below.

- TheGuard looks once a minute while it runs. A moment shows the last look before it, up to two and a half minutes earlier. Nothing is filled in for times when TheGuard was closed.
- Sessions that share one program share its memory. They say so, and their figures shouldn't be added together. A session started by another is counted once, for itself.
- Memory is unknown when the program can't be identified. That includes Claude Code and Codex on Windows, and anything sent with `--stream`. A helper whose parent has exited can be missed.
- On Windows and Linux, no reading is taken while memory pressure is critical, so a long emergency leaves a gap.

## Mac setup

Leave **Add local activity hooks to Claude Code and Codex** selected on first launch, or use **Connections → AI sources** and choose **Connect** beside Claude Code or Codex sessions, then **Allow reports**. The app adds event handlers to existing CLI profiles and preserves other hooks. It adds a context status line only when Claude Code has none. A custom status line needs to forward its usage data as described below. Setup needs a local Python 3.9 or newer. Use Refresh after installing a new client and Disconnect to remove matching entries.

Review new hooks in your clients, then start a session. Codex offers Settings → Hooks or `/hooks`. Its model events can report input counts without a context window. TheGuard shows the count without inferring a percentage. The desktop app and CLI may expose different events. Resource negotiation is configured separately.

The context bar shows the highest recent session percentage. A reported percentage takes precedence over the estimate from last input and window size. The bar is plain below 75%, amber from 75% and red from 90%. Completed sessions and samples older than 15 minutes are excluded. These are display thresholds. An unavailable value never counts as zero.

## Linux setup

The [Linux download](../portable/DOWNLOAD.md) includes the adapters from 0.6.1. From the unpacked folder or a checkout, with Python 3.9 or later:

```sh
python3 integrations/setup_sessions.py
```

It adds the same hooks to Claude Code and Codex as the Mac app does, and names each client it found. Add `--remove` to take matching entries out. Restart the client, review the new hooks, then start a session.

## Connecting a harness manually

Use Python 3.10 or later from this checkout or the unpacked Linux download. The scripts use the standard library except when loaded as an Amplifier module. Paths in generated commands refer to that folder. Keep it in place.

### Claude Code and Codex

Run the command for your harness to **print** a settings fragment. Merge its event arrays with existing hooks. Preserve other commands and review the new hooks in your harness.

```sh
python3 integrations/health.py Claude --config
python3 integrations/health.py Codex --config
```

Claude Code reads [hooks](https://code.claude.com/docs/en/hooks) from its settings. For context and quota, also pass a copy of the [status line](https://code.claude.com/docs/en/statusline) JSON on standard input to `python3 /absolute/path/to/integrations/health.py Claude`. Keep your current status line renderer. The collector produces no display output.

Codex reads [hooks](https://developers.openai.com/codex/hooks/) from `~/.codex/hooks.json` or the configured Codex home. For a custom [app-server client](https://developers.openai.com/codex/app-server/), another option is to pipe a copy of matching thread, turn and item notifications as JSON lines into `python3 integrations/health.py Codex --stream`. Use hooks or the app-server stream for a session, not both, to avoid duplicate counts. Only clients that supply both last input and window size can show remaining tokens. Events and fields vary by harness version.

### OpenTelemetry

Claude Code and Codex can also send [OpenTelemetry](https://opentelemetry.io/) events. They add the model, tokens and estimated cost of each session. A small receiver reads them on this computer. It is off until you start it, and [Privacy](PRIVACY.md#the-telemetry-receiver) says what it keeps.

1. Print the settings for your client and merge them into its own. They hold a private key, so don't share or commit them.

   ```sh
   python3 integrations/otel.py --config Claude   # ~/.claude/settings.json
   python3 integrations/otel.py --config Codex    # ~/.codex/config.toml
   ```

2. Start the receiver and leave it running. Control-C stops it. Clients carry on without it, but what they send meanwhile is lost.

   ```sh
   python3 integrations/otel.py
   ```

3. Start a new session in the client.

Add `--port` to both commands if 4318 is taken. If you already send logs to another collector, these settings replace it. In the Mac app, the script is at `TheGuard.app/Contents/Resources/otel.py`.

- **Cost is the client's own estimate**, not a bill. Claude Code reports it with each request. Codex looks it up from OpenAI every two and a half minutes while it is open, for accounts that can see it. A short Codex session, or one with another provider, shows tokens without a cost.
- Tokens add up from when the receiver first hears a session. Claude Code's count is input, including cached input, with output shown beside it. Codex's count includes output.
- These events don't say when a turn ends, so a finished session shows as working until it goes stale. Add the hooks above to see approvals and finished turns. A session that uses both is counted once, and a number from the hooks or status line wins.
- Only log events as JSON over HTTP are read. Metrics, traces, protobuf and gRPC are refused.

### Amplifier

Point Amplifier at the `integrations` folder of this checkout or the unpacked Linux download. Amplifier installs the module from there, so nothing needs installing first. The module is the `amplifier_module_hooks_theguard` package in that folder.

```sh
amplifier module add hooks-theguard --source /absolute/path/to/theguard/integrations --global
```

Or add it to a bundle of your own:

```yaml
hooks:
  - module: hooks-theguard
    source: file:///absolute/path/to/theguard/integrations
```

Start a new session afterwards. The hook listens for session start and resume, turn, tool, model, approval, budget and compaction events. Model calls during a turn give the context used, and the context manager's budget gives the window. One background writer records events in order, so a turn never waits on the disk. It always returns continue. Run `python3 -B -m unittest discover -s integrations` in an environment with amplifier-core to load it through Amplifier's own loader.

### Local inference

```sh
python3 integrations/health.py Ollama --watch
python3 integrations/health.py llama.cpp --watch
```

Run only the collectors you need. Omit `--watch` for one sample or press Control-C to end polling. Every 15 seconds they read [Ollama's running models](https://docs.ollama.com/api/ps) at 127.0.0.1:11434 or [llama.cpp server metrics](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md) at 127.0.0.1:8080 with metrics enabled. No model is loaded by the check. Ollama reports residency, context configuration, GPU bytes and expiry. A model in memory may still be serving requests. llama.cpp can report throughput, active requests, queue depth and cache use when exported.

### Other clients

Send a line per event to `python3 integrations/health.py Generic`. This works with any harness that can forward structured events, including custom MCP clients. Connecting the regular TheGuard MCP tools alone does not enable session telemetry.

```json
{"session_id":"build-1","event":"tool"}
{"session_id":"build-1","event":"usage","used":32000,"window":128000,"tokens":64000}
{"session_id":"build-1","event":"progress","tps":41,"first_ms":270,"load_ms":130,"requests":1,"queue":0,"kv":25}
```

Events include ready, working, tool, progress, approval, denied, limited, failure, retry, compact, usage, heartbeat, done and closed. Optional numbers include percent, cached tokens (`cached`), estimated USD (`cost`), output tokens (`output`), throughput in tokens per second (`tps`), first token and load times in milliseconds, and KV cache percentage. Missing metrics stay unknown. Put the process ID of your harness in `pid` in every event to have its memory measured.

## Privacy and removal

The adapter processes hook input locally. It saves only a shortened hash of the session ID, event state, timestamps, counters, numeric metrics, the source, the harness's process ID, the name of the folder it works in and optional sanitized model name. The folder's name is kept, never its path. It never searches transcripts. The local SQLite file and atomic JSON snapshot live in `~/.theguard-health`. The next write removes records older than a day and limits the list to 128. The console hides expired records even after collection stops. Remove the hooks and telemetry settings, stop polling and the receiver, and delete that dedicated folder to clear the data. Deleting it also deletes the receiver's key, so clients need new settings afterwards.

The running app keeps a longer history in its own folder, in at most 10 MB. [Privacy](PRIVACY.md#session-reporting-on-mac) says what it holds and how to remove it.
