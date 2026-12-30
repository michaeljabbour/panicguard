"""Opt-in local telemetry. No transcript reads, command arguments, full paths or response text."""
import hashlib
import http.client
import json
import math
import os
from pathlib import Path
import re
import sqlite3
import sys
import tempfile
import time

ROOT = Path.home() / ".theguard-health"
SHELLS = ("sh", "bash", "zsh", "dash", "fish", "ksh", "tcsh", "csh", "env", "login")
EVENTS = {
    "SessionStart": "ready", "UserPromptSubmit": "working", "PreToolUse": "tool",
    "PostToolUse": "progress", "PostToolUseFailure": "failure", "PermissionRequest": "approval",
    "PermissionDenied": "denied", "PostCompact": "compact", "Stop": "done", "SessionEnd": "closed",
    "session:start": "ready", "session:end": "closed", "prompt:submit": "working",
    "prompt:complete": "done", "tool:pre": "tool", "tool:post": "progress",
    "tool:error": "failure", "provider:retry": "retry", "provider:throttle": "limited",
    "provider:error": "failure", "provider:response": "progress", "approval:required": "approval",
    "approval:granted": "working", "approval:denied": "denied", "context:post_compact": "compact",
    "session:resume": "ready", "orchestrator:complete": "done", "llm:response": "progress",
    "context:compaction": "compact", "context:budget": "usage",
    "turn/started": "working", "turn/completed": "done", "thread/closed": "closed",
    "thread/tokenUsage/updated": "usage", "serverRequest/resolved": "working",
}
SOURCES = ("Claude", "Codex", "Amplifier", "Generic", "Ollama", "llama.cpp")
METRICS = ("window", "used", "percent", "tokens", "output", "cached", "cost", "vram",
           "bytes", "expiry", "tps", "first_ms", "queue", "requests", "kv", "load_ms")


def number(x):
    return type(x) in (int, float) and 0 <= x <= 10**16 and math.isfinite(x)


def folder(data):
    """The name of the folder a session works in, never where that folder is. None when it isn't given."""
    space = data.get("workspace")
    path = (space.get("project_dir") if isinstance(space, dict) else None) or data.get("cwd")
    if not isinstance(path, str) or not path.strip("/\\ "):
        return None
    path = path.rstrip("/\\")
    # The home folder is named after the person, so it is never written down.
    if os.path.normcase(path) == os.path.normcase(str(Path.home())):
        return "Home folder"
    name = re.split(r"[/\\]", path)[-1]
    return "".join(c for c in name if c.isprintable())[:48].strip() or None


def parent(pid):
    """(parent's number, names it goes by) for one process, or None. Never its arguments."""
    try:
        if sys.platform == "linux":
            text = Path(f"/proc/{pid}/stat").read_text()
            name, rest = text[text.index("(") + 1:].rsplit(")", 1)
            try:
                path = os.readlink(f"/proc/{pid}/exe")
            except OSError:
                path = ""
            return int(rest.split()[1]), (name, *path.split("/")[-3:])
        if sys.platform == "darwin":
            import ctypes
            lib = ctypes.CDLL("/usr/lib/libproc.dylib")
            info = ctypes.create_string_buffer(136)  # struct proc_bsdinfo, PROC_PIDTBSDINFO
            if lib.proc_pidinfo(pid, 3, ctypes.c_uint64(0), info, 136) != 136:
                return None
            path = ctypes.create_string_buffer(4096)
            lib.proc_pidpath(pid, path, 4096)
            name = info.raw[48:64].split(b"\0")[0].decode(errors="replace")
            return int.from_bytes(info.raw[16:20], sys.byteorder), (name, *path.value.decode(errors="replace").split("/")[-3:])
    except (OSError, ValueError, IndexError):
        pass
    return None


def harness(source, look=parent, start=None):
    """The process number of the client that ran this hook, so TheGuard can measure it. None when unsure."""
    pid, first = os.getppid() if start is None else start, None
    for _ in range(8):
        found = look(pid) if pid > 1 else None
        if not found:
            break
        up, names = found
        # The client by its own name, however many shells or launchers are in between.
        if any(source.lower() in n.lower() for n in names):
            return pid
        if first is None and names[0].lstrip("-") not in SHELLS and not names[0].lower().startswith("python"):
            first = pid
        pid = up
    return first


def decode(source, data, pid=None):
    if (source == "Claude" and data.get("rate_limits")) or (
            source == "Codex" and data.get("method") == "account/rateLimits/updated"):
        # The app starts this script with -I. Load only the sibling shipped with it.
        import runpy
        try:
            runpy.run_path(str(Path(__file__).with_name("budgets.py")))["ingest"](source, data, ROOT)
        except (ValueError, TypeError, AttributeError, OSError, sqlite3.Error):
            pass
    sid = data.get("session_id")
    event = EVENTS.get(data.get("hook_event_name", data.get("event")))
    metrics = {}
    if source == "Codex" and "hook_event_name" in data:
        if data.get("agent_id"):
            sid = str(sid) + "/" + str(data["agent_id"])
        if data["hook_event_name"] == "PostModelRequest":
            event = {"completed": "progress", "failed": "failure", "cancelled": "done"}.get(data.get("status"))
            usage = data.get("token_usage") or {}
            metrics = dict(used=usage.get("input_tokens"), cached=usage.get("cached_input_tokens"))
    elif source == "Claude":
        c = data.get("context_window") or {}
        if c:
            # The status line says nothing about what happened, whatever it calls itself. Newer clients also send
            # the window's size with their hooks, and there the event is what counts.
            if data.get("hook_event_name") not in EVENTS:
                event = "usage"
            usage = c.get("current_usage") or {}
            metrics = dict(window=c.get("context_window_size"), percent=c.get("used_percentage"),
                           tokens=c.get("total_input_tokens"), cached=usage.get("cache_read_input_tokens"),
                           cost=(data.get("cost") or {}).get("total_cost_usd"))
            if usage:
                metrics["used"] = sum(usage.get(k) or 0 for k in
                                      ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
    elif source == "Codex":
        p, method = data.get("params") or {}, data.get("method", "")
        sid, event = p.get("threadId"), EVENTS.get(method)
        if method.endswith("/requestApproval") or method.endswith("/requestUserInput"):
            event = "approval"
        if method in ("item/started", "item/completed"):
            item = p.get("item") or {}
            if method == "item/started":
                event = "tool" if item.get("type") == "commandExecution" else "working"
            elif item.get("type") == "contextCompaction":
                event = "compact"
            elif item.get("status") == "failed" or item.get("exitCode") not in (None, 0):
                event = "failure"
            else:
                event = "progress"
        if method == "turn/completed" and (p.get("turn") or {}).get("status") == "failed":
            event = "failure"
        u = p.get("tokenUsage") or {}
        last = u.get("last") or {}
        metrics = dict(window=u.get("modelContextWindow"), used=last.get("inputTokens"),
                       tokens=(u.get("total") or {}).get("totalTokens"), cached=last.get("cachedInputTokens"))
    elif source in ("Generic", "Amplifier"):
        metrics = data
        if source == "Generic":
            event = data.get("event")
            pid = data.get("pid")
    if isinstance(sid, str) and sid and event in set(EVENTS.values()) | {"heartbeat"}:
        record(source, sid, event, metrics, pid=pid, place=folder(data))


def reduce_event(row, event, metrics, now):
    if event == "ready":
        row.clear()
    row.pop("quota", None)
    row["seen"] = now
    row.setdefault("progress", now)
    row.setdefault("state", "unknown")
    if event in ("progress", "done", "compact", "ready"):
        row.update(progress=now, failures=0)
    if event in ("failure", "retry"):
        row["failures"] = row.get("failures", 0) + 1
    if event == "compact":
        row["compact_times"] = (row.get("compact_times", []) + [now])[-128:]
        row["compactions"] = row.get("compactions", 0) + 1
        for k in ("percent", "used", "growth"):
            row.pop(k, None)
    was = row["state"]
    if event not in ("usage", "heartbeat"):
        row["state"] = "working" if event in ("progress", "compact") else event
    if row["state"] != was or "since" not in row:
        row["since"] = now
    if event == "tool" or (event == "working" and "started" not in row):
        row["started"] = now
    elif event not in ("usage", "heartbeat", "working"):
        row.pop("started", None)
    if event in ("progress", "done"):
        row["baseline"] = metrics.get("tokens", row.get("tokens"))
    if number(metrics.get("tokens")) and number(row.get("baseline")):
        row["since_success"] = max(0, metrics["tokens"] - row["baseline"])
    if number(metrics.get("used")) or number(metrics.get("percent")):
        row["context_seen"] = now
        if not number(metrics.get("percent")):
            row.pop("percent", None)
    if number(metrics.get("used")):
        elapsed = now - row.get("sample", now)
        if elapsed > 0 and "used" in row:
            row["growth"] = round((metrics["used"] - row["used"]) * 60 / elapsed)
        row["sample"] = now
    row.update({k: metrics[k] for k in METRICS if number(metrics.get(k))})
    return row


def merge(row, event, metrics, add, now):
    """One session can report through hooks, OpenTelemetry (add is then a dict) or both, and is counted once.

    Hooks see more of the session, so where they report a state or a number it stands. OpenTelemetry reports each
    request apart, so its numbers are summed here."""
    sums = row.get("sums", {})
    if add is None:
        hooks = row.get("hooks") or event not in ("usage", "heartbeat")
        told = set() if event == "ready" else set(row.get("told", []))
        told.update(k for k in METRICS if number(metrics.get(k)))
    else:
        hooks, told = row.get("hooks"), set(row.get("told", []))
        for k, v in add.items():
            if number(v):
                sums[k] = sums.get(k, 0) + v
        metrics = {k: v for k, v in {**metrics, **{k: sums[k] for k in add if k in sums}}.items() if k not in told}
        if "percent" in told:
            metrics.pop("used", None)
        if hooks:
            event = "usage"
    row = reduce_event(row, event, metrics, now)
    for k, v in (("sums", sums), ("told", sorted(told)), ("hooks", hooks)):
        if v:
            row[k] = v
    return row


def record(source, sid, event, metrics, model=None, pid=None, add=None, place=None):
    assert source in SOURCES
    ROOT.mkdir(mode=0o700, exist_ok=True)
    key = hashlib.sha256((source + ":" + sid).encode()).hexdigest()[:16]
    now = int(time.time())
    # Serialize concurrent hook writers. Native readers see only the atomic export.
    db = sqlite3.connect(ROOT / "sessions.db", timeout=1)
    try:
        db.execute("BEGIN IMMEDIATE")
        db.execute("CREATE TABLE IF NOT EXISTS sessions (id TEXT PRIMARY KEY, seen INTEGER, data TEXT)")
        db.execute("DELETE FROM sessions WHERE seen < ? OR seen > ?", (now - 86400, now + 60))
        old = db.execute("SELECT data FROM sessions WHERE id=?", (key,)).fetchone()
        was = json.loads(old[0]) if old else {}
        place = place or was.get("folder")
        row = merge(was, event, metrics, add, now)
        if source == "Ollama" and event == "loaded" and old and json.loads(old[0])["state"] == "unloaded":
            row["reloads"] = row.get("reloads", 0) + 1
        row.update(source=source, id=key)
        # Only as true as the hook that gave it: a number can be used again after its process ends.
        # Telemetry never says which process it is, so it leaves the last answer and its time alone.
        if add is None:
            row.pop("pid", None)
            row.pop("pid_seen", None)
        if type(pid) is int and 1 < pid < 2**31:
            row.update(pid=pid, pid_seen=now)
        if place:
            row["folder"] = place
        if model:
            row["model"] = re.sub("[^a-zA-Z0-9_.:/-]", "", model)[:64]
        db.execute("INSERT OR REPLACE INTO sessions VALUES (?,?,?)", (key, now, json.dumps(row)))
        db.execute("DELETE FROM sessions WHERE id IN (SELECT id FROM sessions ORDER BY seen DESC LIMIT -1 OFFSET 128)")
        rows = [json.loads(x[0]) for x in db.execute("SELECT data FROM sessions ORDER BY seen DESC")]
        with tempfile.NamedTemporaryFile(mode="w", dir=ROOT, delete=False) as f:
            json.dump(rows, f)
        try:
            os.replace(f.name, ROOT / "health.json")
        finally:
            Path(f.name).unlink(missing_ok=True)
        db.commit()
    finally:
        db.close()


def ollama(previous, report=False):
    conn = http.client.HTTPConnection("127.0.0.1", 11434, timeout=2)
    try:
        conn.request("GET", "/api/ps")
        resp = conn.getresponse()
        if resp.status != 200:
            raise ValueError()
        models = json.loads(resp.read(262144))["models"]
    except (OSError, http.client.HTTPException, ValueError, KeyError):
        record("Ollama", "runtime", "unavailable", {})
        return previous
    finally:
        conn.close()
    from datetime import datetime
    loaded = set()
    for m in models[:32]:
        name = m["name"]
        loaded.add(name)
        expiry = m.get("expires_at")
        metrics = dict(window=m.get("context_length"), bytes=m.get("size"), vram=m.get("size_vram"))
        if expiry:
            try:
                metrics["expiry"] = int(datetime.fromisoformat(expiry.replace("Z", "+00:00")).timestamp())
            except (ValueError, OverflowError, OSError):
                pass
        record("Ollama", name, "loaded", metrics, name)
    for name in previous - loaded:
        record("Ollama", name, "unloaded", {}, name)
    record("Ollama", "runtime", "online" if loaded else "empty", {})
    if report:
        print("Updated")
    return loaded


def llama(report=False):
    conn = http.client.HTTPConnection("127.0.0.1", 8080, timeout=2)
    fields = {"predicted_tokens_seconds": "tps", "requests_processing": "requests",
              "requests_deferred": "queue", "kv_cache_usage_ratio": "kv"}
    try:
        conn.request("GET", "/metrics")
        resp = conn.getresponse()
        if resp.status != 200:
            raise ValueError()
        metrics = {}
        for line in resp.read(262144).decode().splitlines():
            pair = line.split()
            if len(pair) == 2 and pair[0].startswith("llamacpp:"):
                key = fields.get(pair[0].split(":")[1])
                if key:
                    metrics[key] = float(pair[1]) * (100 if key == "kv" else 1)
        record("llama.cpp", "runtime", "serving" if metrics else "unavailable", metrics)
        if metrics and report:
            print("Updated")
    except (OSError, http.client.HTTPException, ValueError):
        record("llama.cpp", "runtime", "unavailable", {})
    finally:
        conn.close()


def hook_config(source):
    import shlex
    import subprocess
    names = ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse",
             "PostToolUse", "PermissionRequest", "PostCompact", "Stop"]
    names.extend(["PostToolUseFailure", "PermissionDenied"] if source == "Claude" else ["PostModelRequest"])
    args = [sys.executable, str(Path(__file__).resolve()), source]
    command = subprocess.list2cmdline(args) if os.name == "nt" else shlex.join(args)
    return {"hooks": {k: [{"hooks": [{"type": "command", "command": command, "timeout": 3}]}] for k in names}}


def amplifier(event, data, sid, turn):
    """One Amplifier event as a state and its numbers. turn holds the sessions with a turn under way."""
    state = EVENTS.get(event)
    if event == "prompt:submit":
        turn.add(sid)
        turn.discard((sid, "failed"))
    elif state in ("ready", "done", "closed"):
        turn.discard(sid)
    # Hooks such as session naming call the model after the turn. Those calls are not this context.
    if event == "llm:response" and (sid not in turn or data.get("status") != "ok"):
        return None, {}
    # A model failure is told once: the end of a turn it already failed only ends it.
    if event == "provider:error":
        turn.add((sid, "failed"))
    if event == "orchestrator:complete" and data.get("status") == "error" and (sid, "failed") not in turn:
        state = "failure"
    metrics = {k: data[k] for k in METRICS if number(data.get(k))}
    usage = data.get("usage")
    if isinstance(usage, dict) and number(usage.get("input_tokens")):
        # Input already counts cache reads. A first cache write is billed apart but fills the window.
        write = usage.get("cache_write_tokens")
        metrics["used"] = usage["input_tokens"] + (write if number(write) else 0)
        if number(usage.get("cache_read_tokens")):
            metrics["cached"] = usage["cache_read_tokens"]
    if number(data.get("context_window")):
        metrics["window"] = data["context_window"]
    return state, metrics


async def mount(coordinator, config=None):
    """Amplifier hook module. Never change, interrupt or hold up the event."""
    from amplifier_core import HookResult
    from concurrent.futures import ThreadPoolExecutor
    import threading

    # One writer thread keeps events in order, so the turn never waits on the disk.
    pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="theguard-health")
    room = threading.BoundedSemaphore(64)
    turn = set()

    def write(sid, state, metrics):
        try:
            record("Amplifier", sid, state, metrics, pid=os.getpid())
        except Exception:
            pass
        finally:
            room.release()

    async def receive(event, data):
        try:
            sid = data.get("session_id") or coordinator.session_id
            state, metrics = amplifier(event, data, sid, turn)
            # A full backlog drops the event rather than slow the agent.
            if isinstance(sid, str) and sid and state and room.acquire(blocking=False):
                try:
                    pool.submit(write, sid, state, metrics)
                except Exception:
                    room.release()
        except Exception:
            pass
        return HookResult(action="continue")

    undo = [coordinator.hooks.register(k, receive, name="theguard-health:" + k) for k in EVENTS if ":" in k]

    def cleanup():
        for remove in undo:
            try:
                remove()
            except Exception:
                pass
        pool.shutdown(wait=True)

    # Waits for what is already queued. For tests.
    cleanup.flush = lambda: pool.submit(lambda: None).result()
    return cleanup


if __name__ == "__main__":
    source = sys.argv[1] if len(sys.argv) > 1 else ""
    if source in ("Claude", "Codex") and "--config" in sys.argv:
        print(json.dumps(hook_config(source), indent=2))
    elif source in ("Ollama", "llama.cpp"):
        previous = set()
        while True:
            if source == "Ollama":
                previous = ollama(previous, "--check" in sys.argv)
            else:
                llama("--check" in sys.argv)
            if "--watch" not in sys.argv:
                break
            time.sleep(15)
    elif source in SOURCES:
        if source in ("Claude", "Codex") and "--stream" not in sys.argv:
            try:
                payload = json.load(sys.stdin)
                decode(source, payload, harness(source))
                if source == "Claude" and "--status-line" in sys.argv:
                    percent = (payload.get("context_window") or {}).get("used_percentage")
                    print(f"Context {percent:.0f}%" if number(percent) else "Context pending")
            except (ValueError, TypeError, AttributeError, OSError, sqlite3.Error):
                pass
        else:
            for line in sys.stdin:
                try:
                    decode(source, json.loads(line))
                except (ValueError, TypeError, AttributeError, OSError, sqlite3.Error):
                    continue
    else:
        sys.exit("Choose Claude, Amplifier, Codex, Generic or Ollama [--watch]")
