"""Local quota snapshots. Only refresh subcommands contact provider CLIs."""
import argparse
import contextlib
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import tempfile
import time

ROOT = Path.home() / ".theguard-health"
SOURCES = ("Claude", "Codex", "Antigravity", "Gemini", "Copilot")
SLOTS = ("default", "personal", "work")
MAX = 1024 * 1024


def number(n, high=10**12):
    return type(n) in (float, int) and 0 <= n <= high and math.isfinite(n)


def epoch(n):
    if isinstance(n, str):
        try:
            d = datetime.fromisoformat(n.replace("Z", "+00:00"))
            if d.tzinfo:
                n = d.timestamp()
        except (ValueError, OverflowError, OSError):
            return None
    return int(n) if number(n, 4102444800) and n else None


def bucket(key):
    # Avoid storing arbitrary model names, labels or account identifiers.
    key = str(key).lower()
    if re.fullmatch(r"(?:codex|gemini|claude|gpt|partner|default|code_review|copilot|credits|spend)(?:[-_](?:weekly|daily|5h|7d|pro|flash|spark|review|models|hourly|monthly)){0,3}", key):
        return key
    return "pool-" + hashlib.sha256(key.encode()).hexdigest()[:10]


def normalize(source, data, now, slot="default"):
    if source == "Antigravity":
        # Accept structured CLI envelopes as well as the direct status-line map.
        command = data.get("command") if isinstance(data, dict) else None
        groups = (command.get("data") or {}).get("groups") if isinstance(command, dict) else None
        if isinstance(groups, list):        # what `agy usage --json` prints
            data = {"buckets": [w for g in groups if isinstance(g, dict) for w in g.get("buckets") or []]}
        elif isinstance(data, dict) and not {"quota","quotas","buckets"}.intersection(data):
            data = data.get("result", data.get("response", data))
            if isinstance(data, str):
                try:
                    data = json.loads(data)
                except ValueError:
                    return []
        if isinstance(data, list):
            data = {"buckets": data}
    if source not in SOURCES or slot not in SLOTS or not isinstance(data, dict):
        return []
    result = {}

    def add(key, window, remaining, reset=None, amount=None, spent=None):
        if not number(window, 525600) or not any((number(remaining, 100), number(amount), number(spent))):
            return
        if reset is not None and epoch(reset) is None:
            return
        reset = epoch(reset)
        if reset and reset <= now:
            return
        key = bucket(key)
        row = dict(provider=source, slot=slot, bucket=key, minutes=int(window), seen=now)
        for k, v in (("remaining", remaining), ("reset", reset), ("amount", amount), ("spent", spent)):
            if number(v, 100 if k == "remaining" else 10**12):
                row[k] = v
        result[key, int(window)] = row

    if source == "Claude":
        limits = data.get("rate_limits") or {}
        for name, minutes in (("five_hour", 300), ("seven_day", 10080), ("spend_limit", 0)):
            w = limits.get(name) or {}
            used = w.get("used_percentage")
            if number(used, 100):
                add("spend" if not minutes else "claude", minutes, 100-used, w.get("resets_at"))
    elif source == "Codex":
        payload = data.get("params") or data.get("result") or data
        one = payload.get("rateLimits") or {}
        groups = payload.get("rateLimitsByLimitId") or {one.get("limitId") or "codex": one}
        for key, group in groups.items():
            for name in ("primary", "secondary"):
                w = (group or {}).get(name) or {}
                used = w.get("usedPercent")
                if number(used, 100):
                    add(key, w.get("windowDurationMins") or 0, 100-used, w.get("resetsAt"))
    elif source == "Copilot" and "quota_snapshots" in data:
        # The plan itself, whoever pays for it. Parts without a limit have nothing to count.
        for name, w in (data["quota_snapshots"] or {}).items():
            if isinstance(w, dict) and not w.get("unlimited") and number(w.get("entitlement")) and w["entitlement"]:
                left = w.get("percent_remaining")
                add("copilot" if name == "premium_interactions" else name, 0,
                    max(0, left) if type(left) in (int, float) else None, data.get("quota_reset_date_utc"), w.get("remaining"))
    elif source == "Copilot" and "usageItems" in data:
        # Gross consumption alone cannot establish a plan balance.
        rows = [i.get("grossQuantity") for i in data["usageItems"]
                if i.get("unitType") == "ai-credits" and i.get("product") == "Copilot AI Credits"]
        if rows and all(number(n) for n in rows):
            add("credits", 0, None, spent=sum(rows))
    else:
        pools = data.get("quota") or data.get("quotas") or data.get("buckets") or {}
        if isinstance(pools, list):
            pools = {w.get("bucketId") or w.get("bucket_id") or w.get("id") or w.get("modelId") or str(i): w
                     for i, w in enumerate(pools) if isinstance(w, dict)}
        for key, w in pools.items():
            if not isinstance(w, dict) or w.get("disabled"):
                continue
            fraction = w.get("remaining_fraction", w.get("remainingFraction"))
            remaining = fraction*100 if number(fraction, 1) else w.get("remaining_percent")
            reset = w.get("reset_time") or w.get("resetTime")
            if not reset and number(w.get("reset_in_seconds")):
                reset = now + w["reset_in_seconds"]
            if isinstance(reset, str) and reset.startswith("1970-01-01"):
                reset = None                     # not known, because nothing has been used yet
            minutes = w.get("minutes", 10080 if key.endswith(("-weekly", "-7d")) else
                            300 if key.endswith("-5h") else 1440 if key.endswith("-daily") else 0)
            # A group can have both a weekly and a five-hour window.
            group = re.sub(r"-(weekly|daily|5h|7d)$", "", key) if minutes else key
            group = "partner" if group == "3p" else group
            amount = w.get("remaining_amount", w.get("remainingAmount"))
            # A positive count gives no denominator. Zero remaining is exhausted.
            if remaining is None and number(amount) and amount == 0:
                remaining = 0
            add(group, minutes, remaining, reset, amount)
    return list(result.values())[:48]


def save(root, rows, now):
    if not rows:
        return
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    path = root / "budgets.db"
    if root.is_symlink() or path.is_symlink():
        raise ValueError("unsafe location")
    with contextlib.closing(sqlite3.connect(path, timeout=1)) as db:
        db.execute("BEGIN IMMEDIATE")
        db.execute("CREATE TABLE IF NOT EXISTS samples (pool TEXT, seen INTEGER, data TEXT, PRIMARY KEY(pool,seen))")
        db.execute("DELETE FROM samples WHERE seen < ? OR seen > ?", (now-604800, now+60))
        for r in rows:
            key = "/".join(str(r[k]) for k in ("provider", "slot", "bucket", "minutes"))
            db.execute("DELETE FROM samples WHERE pool=? AND seen BETWEEN ? AND ?", (key, now//300*300, now))
            db.execute("INSERT INTO samples VALUES(?,?,?)", (key, now, json.dumps(r)))
        db.execute("DELETE FROM samples WHERE rowid IN (SELECT rowid FROM samples ORDER BY seen DESC LIMIT -1 OFFSET 16384)")
        export = {}
        for key, stamp, raw in db.execute("SELECT pool, seen, data FROM samples ORDER BY seen DESC"):
            if key not in export:
                if len(export) >= 96:
                    continue
                export[key] = json.loads(raw)
                export[key]["history"] = []
            top = export[key]
            if stamp < top["seen"] and len(top["history"]) < 24 and "remaining" in top:
                old = json.loads(raw)
                if old.get("reset") != top.get("reset") or "remaining" not in old:
                    continue
                history = top["history"]
                if stamp <= (history[-1][0] if history else top["seen"])-600:
                    history.append([stamp, old["remaining"]])
        with tempfile.NamedTemporaryFile(mode="w", dir=root, delete=False) as f:
            json.dump(list(export.values()), f, allow_nan=False)
        try:
            os.replace(f.name, root / "budgets.json")
            db.commit()
        finally:
            Path(f.name).unlink(missing_ok=True)


def ingest(source, payload, root=None, slot="default"):
    now = int(time.time())
    rows = normalize(source, payload, now, slot)
    save(root or ROOT, rows, now)
    return len(rows)


def places():
    home = Path.home()
    yield from (home/".local/bin", home/".gemini/bin", home/".antigravity/bin", Path("/opt/homebrew/bin"), Path("/usr/local/bin"))
    if sys.platform != "darwin":
        # Opened at login, a program sees less of PATH than a terminal does.
        yield from (Path(p) for p in os.environ.get("PATH", "").split(os.pathsep) if os.path.isabs(p))
        yield from (home/".npm-global/bin", home/".volta/bin", home/".bun/bin")
        yield from sorted(home.glob(".nvm/versions/node/*/bin"), key=lambda p: p.stat().st_mtime, reverse=True)


def executable(name):
    names = [name + ".exe", name + ".cmd"] if os.name == "nt" else [name]
    for base in places():
        for file in (base / n for n in names):
            if file.is_file() and os.access(file, os.X_OK):
                return str(file)
    raise FileNotFoundError(name)


def beside(program):
    # A client installed with Node needs the node that sits next to it.
    return dict(os.environ, GH_PROMPT_DISABLED="1",
                PATH=os.pathsep.join((str(Path(program).parent), os.environ.get("PATH", os.defpath))))


def codex():
    # One private stdio child. Never attach to or terminate an existing server.
    import queue
    import threading
    replies = queue.Queue(4)
    program = executable("codex")
    with subprocess.Popen([program, "app-server", "--listen", "stdio://"], env=beside(program),
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, cwd=Path.home()) as child:
        def read():
            try:
                for _ in range(128):
                    raw = child.stdout.readline(MAX+1)
                    if not raw or len(raw) > MAX:
                        break
                    msg = json.loads(raw)
                    if msg.get("id") in (1, 2) and "method" not in msg:
                        replies.put_nowait(msg)
                        if msg["id"] == 2:
                            return
            except (OSError, ValueError, AttributeError, queue.Full):
                pass

        def send(request):
            child.stdin.write((json.dumps(dict(jsonrpc="2.0", **request))+"\n").encode())
            child.stdin.flush()
            if "id" in request:
                try:
                    r = replies.get(timeout=8)
                except queue.Empty:
                    raise TimeoutError()
                if r.get("id") != request["id"] or not isinstance(r.get("result"), dict):
                    raise ValueError("unavailable")
                return r["result"]

        try:
            threading.Thread(target=read, daemon=True).start()
            send(dict(id=1, method="initialize", params=dict(clientInfo=dict(name="theguard", version="0.6.4"), capabilities={})))
            send(dict(method="initialized"))
            return send(dict(id=2, method="account/rateLimits/read"))
        finally:
            child.stdin.close()
            try:
                child.wait(timeout=1)
            except subprocess.TimeoutExpired:
                child.kill()


class Unlimited(ValueError):
    """The plan has nothing to run out of, or its owner keeps the numbers."""


class Scope(ValueError):
    """The GitHub sign-in works but wasn't given the permission billing needs."""


def fetch(source):
    if source == "Codex":
        return codex()
    args = [executable("agy"), "usage", "--json"] if source == "Antigravity" else [
        executable("gh"), "api", "--hostname", "github.com",
        "/users/{owner}/settings/billing/ai_credit/usage"]
    if source == "Copilot":
        # What Copilot's own clients read. GitHub doesn't document it, so anything unexpected falls through to the billing report,
        # which only knows a plan that the person pays for themselves.
        try:
            plan = json.loads(subprocess.run([args[0], "api", "--hostname", "github.com", "/copilot_internal/user"], cwd=Path.home(),
                                             timeout=8, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                             env=beside(args[0])).stdout[:MAX])
            if normalize(source, plan, int(time.time())):
                return plan
        except (ValueError, TypeError, AttributeError, subprocess.SubprocessError):
            pass
        # gh's {owner} refers to a repository, never the account we want.
        login = subprocess.check_output([args[0], "api", "--hostname", "github.com", "user", "--jq", ".login"],
                                        stderr=subprocess.DEVNULL, timeout=8, cwd=Path.home()).decode().strip()
        if not re.fullmatch("[a-zA-Z0-9_-]{1,100}", login):
            raise ValueError("account")
        args[-1] = args[-1].replace("{owner}", login) + datetime.now(timezone.utc).strftime("?year=%Y&month=%m")
    # agy usually takes 3 to 7 seconds, and sometimes over 12.
    done = subprocess.run(args, cwd=Path.home(), timeout=30 if source == "Antigravity" else 12, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, env=beside(args[0]))
    if done.returncode:
        # GitHub answers 404 when the permission is missing, and only gh's own words tell that apart.
        if source == "Copilot" and b'needs the "user" scope' in done.stderr[:MAX]:
            raise Scope
        raise subprocess.CalledProcessError(done.returncode, "client")
    raw = done.stdout
    report = json.loads(raw) if len(raw) <= MAX else {}
    if source == "Copilot" and report.get("usageItems") == []:
        raise Unlimited
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", choices=SOURCES)
    parser.add_argument("--refresh", action="store_true", help="contact a signed-in provider via its installed CLI")
    parser.add_argument("--slot", choices=SLOTS, default="default")
    args = parser.parse_args()
    try:
        if args.refresh and args.source not in ("Codex", "Antigravity", "Copilot"):
            parser.error("use a forwarded usage report for this provider")
        payload = fetch(args.source) if args.refresh else json.loads(sys.stdin.buffer.read(MAX+1))
        count = ingest(args.source, payload, slot=args.slot)
        print("Updated" if count else "No supported quota reported")
        return 0 if count else 1
    except FileNotFoundError:
        print("CLI unavailable")
    except Unlimited:
        print("Signed in. GitHub reports no Copilot limit or use for this account.")
    except Scope:
        print("Needs permission. Run: gh auth refresh -h github.com -s user")
    except subprocess.TimeoutExpired:
        print("Took too long to answer. Any earlier reading is kept.")
    except (OSError, ValueError, TypeError, AttributeError, RecursionError, sqlite3.Error, subprocess.SubprocessError):
        print("Unavailable. Check sign-in and permissions.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
