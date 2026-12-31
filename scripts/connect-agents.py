#!/usr/bin/env python3
"""Connect the AI tools on this computer to TheGuard: its resource-only server in each one's settings, and a skill that says when to ask. Python 3.9+."""
import argparse
from datetime import datetime, timedelta
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile
if sys.version_info < (3, 9):
    print("Python 3.9 or newer required", file=sys.stderr)
    sys.exit(11)
try:
    import tomllib
except ImportError:
    tomllib = None

HOME = Path.home()
CONFIG = Path(os.getenv("XDG_CONFIG_HOME", HOME / ".config"))
FILES = {
    "Claude Code": HOME / ".claude.json",
    "Codex": Path(os.getenv("CODEX_HOME", HOME / ".codex")) / "config.toml",
    "Amplifier": HOME / ".amplifier/mcp.json",
    "Antigravity": HOME / ".gemini/config/mcp_config.json",
    "Gemini CLI": HOME / ".gemini/settings.json",
    "Qwen Code": HOME / ".qwen/settings.json",
    "Cursor": HOME / ".cursor/mcp.json",
    "Copilot CLI": HOME / ".copilot/mcp-config.json",
    "OpenCode": CONFIG / "opencode/opencode.json",
}
# Tools that work without a settings file until somebody needs one. Their folder shows that they are here.
# Not Gemini CLI, which shares its folder with Antigravity, nor Claude Code, which always writes its own.
STARTS_EMPTY = ("Codex", "Amplifier", "Antigravity", "Qwen Code", "Cursor", "Copilot CLI", "OpenCode")
# A tool reads its settings when it starts, but finds a new skill while it is open. Most of them share one folder.
SHARED = HOME / ".agents/skills"
SKILLS = {"Claude Code": HOME / ".claude/skills", "Cursor": HOME / ".cursor/skills",
          **{n: SHARED for n in ("Codex", "Antigravity", "Gemini CLI", "Qwen Code", "Copilot CLI", "OpenCode")}}


def installed():
    """The Mac app, or the program this script was unpacked with, or the one on PATH."""
    if sys.platform == "darwin":
        return HOME / "Applications/TheGuard.app/Contents/MacOS/TheGuard"
    # The app hands this script over on standard input, where there is no file to sit beside.
    here = globals().get("__file__")
    beside = Path(here).resolve().parents[1] / "theguard" if here and here != "<stdin>" else None
    return beside if beside and beside.is_file() else shutil.which("theguard")


def unique_object(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError("duplicate keys")
    return obj


def codex_section(binary):
    return '\n[mcp_servers.theguard]\ncommand = ' + json.dumps(binary, ensure_ascii=False) + '\nargs = ["--mcp-resources"]\n'


def codex_table(text):
    """Our table in Codex's settings, told without a TOML reader: its text, the command as written, the command, the arguments and whether it is off.
    None if there isn't exactly one plain table, or its command and arguments aren't in the form TheGuard writes."""
    found = re.findall(r"(?m)^\[mcp_servers\.theguard\][ \t\r]*(?:\n(?!\[).*)*", text)
    if len(found) != 1 or "'''" in text or '"""' in text:
        return None
    commands = re.findall(r"(?m)^command[ \t]*=[ \t]*(\"(?:[^\"\\\n]|\\.)*\"|'[^'\n]*')[ \t\r]*$", found[0])
    args = re.findall(r"(?m)^args[ \t]*=[ \t]*\[[ \t]*[\"'](--mcp(?:-resources)?)[\"'][ \t]*\][ \t\r]*$", found[0])
    if len(commands) != 1 or len(args) != 1:
        return None
    try:
        command = commands[0][1:-1] if commands[0][0] == "'" else json.loads(commands[0])
    except ValueError:
        return None
    return found[0], commands[0], command, args, bool(re.search(r"(?m)^enabled[ \t]*=[ \t]*false\b", found[0]))


def plain_codex(text, binary):
    """What can be told without a TOML reader, which Python has from 3.11: the Mac's own is 3.9.
    True: exactly our section, once. False: nothing of ours, and a section can be added. None: anything else, left alone."""
    table = codex_table(text)
    # Anything more in the table, or a table under it, is somebody's own. Taking out our lines alone would leave it to the table above.
    if table and text.count(codex_section(binary)) == 1 and table[0].strip() == codex_section(binary).strip() and not re.search(r"""(?i)["'.\s]theguard["']?\s*\.""", text):
        return True
    # An inline table or a dotted key would clash with a section of the same name.
    if "theguard" in text.lower() or re.search(r"""^\s*["']?mcp_servers["']?\s*[=.]""", text, re.M):
        return None
    return False


def modify(name, text, binary, remove=False):
    entry = {"command": binary, "args": ["--mcp-resources"]}
    if name == "Codex":
        section = codex_section(binary)
        if tomllib is None:
            state = plain_codex(text, binary)
            if state is None or state != remove:
                return text, bool(state)
            return (text.replace(section, "", 1), False) if remove else (text + section, True)
        original = tomllib.loads(text)
        current = original.get("mcp_servers", {}).get("theguard")
        if remove and current == entry and section in text:
            result = text.replace(section, "", 1)
        elif not remove and current is None:
            result = text + section
        else:
            return text, current == entry
        # Preserve unrelated TOML, even when the same text occurs inside a string.
        if remove:
            del original["mcp_servers"]["theguard"]
        else:
            original.setdefault("mcp_servers", {})["theguard"] = entry
        parsed = tomllib.loads(result)
        if remove and not original["mcp_servers"] and "mcp_servers" not in parsed:
            del original["mcp_servers"]
        if parsed != original:
            raise ValueError("ambiguous TOML section")
        return result, not remove
    doc = json.loads("{}" if name == "Antigravity" and not text.strip() else text, object_pairs_hook=unique_object)
    if name == "OpenCode":
        mcp = doc.setdefault("mcp", {})
        servers = mcp.get("servers", mcp)
        entry = {"type": "local", "command": [binary, "--mcp-resources"]}
    else:
        servers = doc.setdefault("mcpServers", {})
        if name == "Copilot CLI":
            entry.update(type="local", tools=["claim", "renew", "release"])
    if "theguard" in servers:
        if servers["theguard"] != entry:
            return text, False
        if not remove:
            return text, True
        del servers["theguard"]
    elif remove:
        return text, False
    else:
        servers["theguard"] = entry
    return json.dumps(doc, ensure_ascii=False, indent=2, allow_nan=False) + "\n", not remove



def inventory(name, text, binary):
    """Only fixed labels may leave the parser. Never run or probe configured commands."""
    if name == "Codex" and tomllib is None:
        table = codex_table(text)
        if table is None:
            return {"status": "Ready" if plain_codex(text, binary) is False else "Custom entry"}
        if table[4]:
            return {"status": "Disabled"}
        return {"status": "Registered", "scope": "Resources" if table[3] == ["--mcp-resources"] else "Full tools"} if table[2] == binary else {"status": "Other command"}
    if name == "Codex":
        servers = tomllib.loads(text).get("mcp_servers", {})
    else:
        doc = json.loads("{}" if name == "Antigravity" and not text.strip() else text, object_pairs_hook=unique_object)
        if name == "OpenCode":
            mcp = doc.get("mcp", {})
            servers = mcp.get("servers", mcp)
        else:
            servers = doc.get("mcpServers", {})
    if not isinstance(servers, dict):
        raise ValueError("invalid server list")
    if "theguard" not in servers:
        return {"status": "Ready"}
    entry = servers["theguard"]
    if not isinstance(entry, dict):
        return {"status": "Custom entry"}
    if entry.get("enabled") is False or entry.get("disabled") is True:
        return {"status": "Disabled"}
    command, args = entry.get("command"), entry.get("args")
    if name == "OpenCode" and isinstance(command, list) and command:
        command, args = command[0], command[1:]
    if (not isinstance(command, str) or args not in (["--mcp"], ["--mcp-resources"])
            or entry.get("type") not in (None, "stdio", "local") or "url" in entry):
        return {"status": "Custom entry"}
    if command != binary:
        return {"status": "Other command"}
    return {"status": "Registered", "scope": "Resources" if args == ["--mcp-resources"] else "Full tools"}


def ours(command):
    return isinstance(command, str) and re.split(r"[\\/]", command)[-1].lower() in ("theguard", "theguard.exe")


def moved(name, text, binary):
    """The settings with an entry that names another copy of TheGuard pointed at this one, or None if that isn't what is there.
    Whatever else the entry says stays: its scope, and what the person approved."""
    if name != "Codex":
        doc = json.loads(text, object_pairs_hook=unique_object)
        servers = doc["mcp"].get("servers", doc["mcp"]) if name == "OpenCode" else doc["mcpServers"]
        entry = servers["theguard"]
        if isinstance(entry["command"], list):
            if not ours(entry["command"][0]):
                return None
            entry["command"][0] = binary
        elif ours(entry["command"]):
            entry["command"] = binary
        else:
            return None
        return json.dumps(doc, ensure_ascii=False, indent=2, allow_nan=False) + "\n"
    table = codex_table(text)
    if table is None or not ours(table[2]):
        return None
    new = text.replace(table[0], table[0].replace(table[1], json.dumps(binary, ensure_ascii=False), 1), 1)
    if tomllib is not None:
        expected = tomllib.loads(text)
        expected["mcp_servers"]["theguard"]["command"] = binary
        if tomllib.loads(new) != expected:
            return None
    return new


# Each one's own command, and where a Mac app or a Windows app of that name would be. A window's PATH is short, so the usual places are looked at too.
COMMANDS = {"Claude Code": ("claude",), "Codex": ("codex",), "Amplifier": ("amplifier",), "Antigravity": ("agy", "antigravity"), "Gemini CLI": ("gemini",),
            "Qwen Code": ("qwen",), "Cursor": ("cursor", "cursor-agent"), "Copilot CLI": ("copilot",), "OpenCode": ("opencode",)}
APPS = {"Claude Code": "Claude", "Codex": "Codex", "Antigravity": "Antigravity", "Cursor": "Cursor", "OpenCode": "OpenCode"}
PLACES = (".local/bin", "bin", ".npm-global/bin", ".bun/bin", ".cargo/bin", ".volta/bin", ".nodenv/shims", ".asdf/shims", ".claude/local", ".gemini/bin",
          ".gemini/antigravity-cli/bin", ".opencode/bin", ".nvm/versions/node/*/bin", ".local/share/fnm/node-versions/*/installation/bin", "AppData/Roaming/npm")


def found(name):
    """Whether the tool itself is anywhere it is usually installed. Nothing is started."""
    folders = [str(x) for p in PLACES for x in HOME.glob(p)] + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", os.getenv("PATH", "")]
    if any(shutil.which(c, path=os.pathsep.join(folders)) for c in COMMANDS[name]):
        return True
    app = APPS.get(name)
    return bool(app) and any(x.exists() for x in (Path("/Applications") / (app + ".app"), HOME / "Applications" / (app + ".app"), HOME / "AppData/Local/Programs" / app))


def records():
    """TheGuard's own folder, where its server writes down which tool loaded its tools."""
    own = os.getenv("THEGUARD_FOLDER", "")
    if os.path.isabs(own):
        return Path(own)
    if sys.platform == "darwin":
        return HOME / "Library/Application Support/TheGuard"
    if os.name == "nt":
        return Path(os.getenv("LOCALAPPDATA", HOME / "AppData/Local")) / "theguard"
    return Path(os.getenv("XDG_STATE_HOME") or HOME / ".local/state") / "theguard"


def seen(name, binary):
    """When this tool last loaded the tools of this copy of TheGuard, in words, or None. A settings file alone is no proof."""
    try:
        with (records() / "seen" / (name + ".json")).open("rb") as src:
            note = json.loads(src.read(4096))
        at = datetime.fromtimestamp(note["at"])
        if os.path.realpath(note["program"]) != os.path.realpath(binary) or at > datetime.now() + timedelta(minutes=5):
            return None
        now = datetime.now()
        return ("today" if at.date() == now.date() else f"{at.day} {at:%b}" + ("" if at.year == now.year else f" {at.year}")) + f" at {at:%H:%M}"
    except (OSError, ValueError, LookupError, TypeError, OverflowError):
        return None


def forget(name):
    """What was seen belongs to a connection that is gone."""
    try:
        (records() / "seen" / (name + ".json")).unlink()
    except OSError:
        pass


NEEDED = {"claim", "renew", "release"}


def lists(value):
    return value if isinstance(value, list) else []


def matches(pattern, tool):
    """The clients' own wildcards: only * and ? are special."""
    return re.fullmatch(re.escape(str(pattern)).replace(r"\*", ".*").replace(r"\?", "."), tool, re.S) is not None


def blocked(name, text):
    """Whether the tool's own settings keep TheGuard's tools from its agents although the entry is right. The ways that are known, in the person's own settings."""
    if name == "Codex":
        if tomllib is None:
            table = codex_table(text)
            return bool(table and re.search(r"(?m)^(?:enabled|disabled)_tools[ \t]*=", table[0]))
        doc = tomllib.loads(text)
        entry = doc["mcp_servers"]["theguard"]
    else:
        doc = json.loads(text)
        servers = doc.get("mcp", {}).get("servers", doc.get("mcp", {})) if name == "OpenCode" else doc["mcpServers"]
        entry = servers["theguard"]
    for key in ("tools", "includeTools", "enabled_tools"):
        # An agent that can claim but not renew loses its turn, so it needs all three.
        if isinstance(entry.get(key), list) and "*" not in entry[key] and not NEEDED <= set(map(str, entry[key])):
            return True
    if NEEDED & set(map(str, lists(entry.get("excludeTools")) + lists(entry.get("disabled_tools")))):
        return True
    if name in ("Gemini CLI", "Qwen Code"):
        mcp = doc.get("mcp") if isinstance(doc.get("mcp"), dict) else {}
        return "theguard" in lists(mcp.get("excluded")) or isinstance(mcp.get("allowed"), list) and "theguard" not in mcp["allowed"]
    if name == "OpenCode":
        if doc.get("permission") == "deny":
            return True
        # The last rule that matches a tool decides, and the older "tools" list comes first.
        rules = {**(doc.get("tools") or {}), **(doc["permission"] if isinstance(doc.get("permission"), dict) else {})}
        last = [[list(v.values())[-1] if isinstance(v, dict) and v else v for k, v in rules.items() if matches(k, "theguard_" + t)][-1:] for t in NEEDED]
        return any(x and x[0] in (False, "deny") for x in last)
    if name == "Claude Code":
        path = HOME / ".claude/settings.json"
        more = json.loads(path.read_text("utf-8")) if path.is_file() else {}
        deny = lists((more.get("permissions") or {}).get("deny"))
        return any(r == "mcp__theguard" or matches(r, "mcp__theguard__" + t) for r in deny for t in NEEDED) or any(isinstance(s, dict) and s.get("serverName") == "theguard" for s in lists(more.get("deniedMcpServers")))
    return False


def state(name, text, binary):
    row = inventory(name, text, binary)
    return {"status": "Disabled"} if row["status"] == "Registered" and blocked(name, text) else row


def turned_off_somewhere(name, text):
    """Claude Code can turn a server off for one project only."""
    if name != "Claude Code":
        return False
    projects = json.loads(text).get("projects")
    return isinstance(projects, dict) and any(isinstance(p, dict) and isinstance(p.get("disabledMcpServers"), list) and "theguard" in p["disabledMcpServers"] for p in projects.values())


def answers(binary):
    """(whether TheGuard works, and that in words). Asks its server the way a tool would, and then the running app, without making a claim.
    Only this program is run, never a command from a settings file."""
    def run(argument, given=b""):
        return subprocess.run([binary, argument], input=given, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=15, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    ask = [{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "TheGuard check", "version": "1"}}},
           {"jsonrpc": "2.0", "method": "notifications/initialized"}, {"jsonrpc": "2.0", "id": 2, "method": "tools/list"}]
    off = "Sharing is off, so agents can\u2019t take turns. Turn it on in Settings, then check again."
    try:
        replies = [json.loads(x) for x in run("--mcp-resources", "".join(json.dumps(x) + "\n" for x in ask).encode()).stdout.decode().splitlines() if x.strip()]
        tools = next(x for x in replies if x.get("id") == 2)["result"]["tools"]
        if not tools:
            return False, off
        if not {"claim", "renew", "release"} <= {t["name"] for t in tools}:
            return False, "Some of TheGuard\u2019s tools are missing. Install it again, then check again."
        turns = run("--turns")
        if turns.returncode == 0:
            return True, "TheGuard is running and answered a test request."
        status = json.loads(turns.stdout.decode()).get("status")
        if status == "off":
            return False, off
        if status == "not_running":
            return False, "TheGuard isn\u2019t running, so agents can\u2019t take turns. Open it, then check again."
    except (OSError, ValueError, LookupError, TypeError, AttributeError, StopIteration, subprocess.SubprocessError):
        pass
    return False, "TheGuard didn\u2019t answer a test request. Quit and reopen it, or install it again, then check again."


WAITS = "Set up, but can\u2019t take turns until that is put right"
ORDER = (WAITS, "Repaired", "Last connected", "Set up, but not seen connecting yet", "Set up, but the app wasn\u2019t found", "Not connected", "Turned off in the app",
         "Set up by hand, so left alone", "Your own skill was kept", "The skill can\u2019t be written", "Settings can\u2019t be read or changed")


def repair(binary):
    """(whether all is well, and what was found). Looks at every tool, and puts right what TheGuard wrote. A tool that isn't connected, was turned off or was set up by hand stays so.
    Says when a tool last connected only if TheGuard's server saw it."""
    well, server = answers(binary)
    result, folders = {}, []

    def say(what, name):
        result.setdefault(what, []).append(name)
    for name, path in FILES.items():
        try:
            if path.is_symlink() or not path.is_absolute() or name == "Antigravity" and (path.parent.is_symlink() or path.parent.parent.is_symlink()):
                raise ValueError("linked")
            if absent(name, path):
                say("Not connected", name)
                continue
            if not path.is_file():
                continue
            if path.stat().st_size > 8 * 1024 * 1024:
                raise ValueError("profile too large")
            old = path.read_bytes()
            text, fixed = old.decode(), False
            status = state(name, text, binary)["status"]
            if status == "Other command":
                new = moved(name, text, binary)
                if new is not None and new != text:
                    replace(path, old, new)
                    forget(name)
                    fixed, status = True, state(name, new, binary)["status"]
            if status != "Registered":
                say({"Ready": "Not connected", "Disabled": "Turned off in the app"}.get(status, "Set up by hand, so left alone"), name)
                continue
            partly = "off in some projects" if turned_off_somewhere(name, text) else ""
        except (ValueError, LookupError, AttributeError, TypeError, OSError, RecursionError):
            say("Settings can\u2019t be read or changed", name)
            continue
        try:
            before = skill(name, binary)
            after = skill(name, binary, "add")
        except (OSError, ValueError):
            say("The skill can\u2019t be written", name)
            continue
        # Tools share a folder, so the first one's repair is the others' too.
        fixed = fixed or before != after or SKILLS.get(name) in folders
        if before != after:
            folders.append(SKILLS[name])
        if after == "Custom":
            say("Your own skill was kept", name)
        at, here = seen(name, binary), found(name)
        verdict = WAITS if not well else "Repaired" if fixed else "Set up, but the app wasn\u2019t found" if not here else "Last connected" if at else "Set up, but not seen connecting yet"
        when = "" if not at or not well or fixed else at if here else "last connected " + at
        notes = "; ".join(x for x in (when, partly) if x)
        say(verdict, name + (f" ({notes})" if notes else ""))
    lines = [server] + ([k + ": " + ", ".join(result[k]) + "." for k in ORDER if k in result] or ["No supported tool was found. Open one once, then check again."])
    if "Repaired" in result or "Set up, but not seen connecting yet" in result:
        lines.append("Reopen those tools, allow TheGuard if they ask, and check again: a tool has connected once it has asked TheGuard for its tools.")
    return well and not any("can\u2019t" in k for k in result), "\n".join(lines)


def replace(path, old, new):
    if path.is_symlink() or not path.is_file():
        raise ValueError("expected regular file")
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        temp = Path(tmp.name)
        tmp.write(new.encode())
        tmp.flush()
        os.fsync(tmp.fileno())
    try:
        os.chmod(temp, stat.S_IMODE(path.stat().st_mode))
        if path.is_symlink() or path.read_bytes() != old:
            raise ValueError("concurrent edit")
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


SKILL = """---
name: theguard
description: Ask for a turn before heavy local work on this shared computer. Use before a build, a large test run, a render, a local model, a simulator, parallel jobs or anything else that needs more than about 1 GB of memory or several minutes of processor time.
---

# Take a turn with TheGuard

Other agents and a person use this computer too. TheGuard shares out its memory by turns and bids.

Run the heavy command through TheGuard. It waits for a turn, runs the command, keeps the turn alive, gives it back and returns the command's own exit code:

```sh
@COMMAND@ --claim 4000 --minutes 10 --bid 40 --reason "Running the tests" -- npm test
```

- `--claim` is the memory you expect to need, in MB. Estimate honestly.
- `--bid` is 0 to 100: how much it matters now. The highest bid goes first.
- `--uses simulator` names a tool that only one agent can use at a time.
- `--reason` is one short sentence. The person and other agents see it, so leave out private details.
- Allow enough time for the wait. Exit code 75 means that nothing was started: do something lighter, then try again.
- If it says that TheGuard isn't running, the command starts anyway.

If you have TheGuard's own tools `claim`, `renew` and `release`, you can use those instead: start only on `go`, renew every 30 seconds, follow `use_less` and `stop`, and release when done, also after a failure.

Small, quick commands don't need a turn. Never change permissions or settings to get past an approval: let the person decide.
"""
SEAL = "\n<!-- Written by TheGuard, which replaces or removes this file only while it is unchanged: "


def sealed(body):
    return body + SEAL + hashlib.sha256(body.encode()).hexdigest() + " -->\n"


def skill_text(binary):
    # PowerShell needs the ampersand to run a quoted path.
    command = '& "' + binary + '"' if os.name == "nt" else shlex.quote(binary)
    return sealed(SKILL.replace("@COMMAND@", command))


def skill(name, binary, change=None):
    """The state of a tool's skill, or None if it reads none that we know of. `change` is "add" or "remove"."""
    if name not in SKILLS:
        return None
    folder = SKILLS[name] / "theguard"
    path = folder / "SKILL.md"
    if any(x.is_symlink() for x in (path, folder, folder.parent, folder.parent.parent)):
        return "Custom"
    new = skill_text(binary)
    old = None
    if path.exists():
        if not path.is_file() or path.stat().st_size > 64 * 1024:
            return "Custom"
        old = path.read_bytes().decode()
        if sealed(old.split(SEAL)[0]) != old:
            return "Custom"
    elif folder.exists() and any(folder.iterdir()):
        return "Custom"
    if change == "remove":
        if old is not None:
            path.unlink()
            try:
                folder.rmdir()
            except OSError:
                pass
        return "Missing"
    if old == new:
        return "Installed"
    if change != "add":
        return "Missing" if old is None else "Old"
    folder.mkdir(parents=True, exist_ok=True)
    if old is None:
        with path.open("xb") as out:
            out.write(new.encode())
    else:
        replace(path, old.encode(), new)
    return "Installed"


def still_connected(folder, binary, without):
    """Whether another tool that reads the same skill folder has our entry."""
    for name, path in FILES.items():
        try:
            if name != without and SKILLS.get(name) == folder and path.is_file() and inventory(name, path.read_text("utf-8"), binary)["status"] == "Registered":
                return True
        except (ValueError, AttributeError, TypeError, OSError, RecursionError):
            continue
    return False


def absent(name, path):
    """A tool that is here but has no settings file yet."""
    return name in STARTS_EMPTY and path.parent.is_dir() and not path.parent.is_symlink() and not path.exists() and not path.with_suffix(".jsonc").exists()


RULE = """---
trigger: always_on
---
Before a render, build, large test, local model or parallel workload, use TheGuard
when available. Call claim with estimated mb, minutes, bid (0–100) and a
short nonprivate why. For model work billed by Antigravity include provider
"Antigravity" and the matching bucket if known. For local work omit provider.
For Blender include uses ["blender"]. Check compatibility and budget advice.
Preview reserves nothing. On defer wait for fresh quota. Start only on go.
Renew the same claim
every 30 seconds while waiting or working. Respect wait, use_less and stop.
Release even on failure, reporting outcome succeeded, failed or cancelled.
Avoid retrying identical startup failures. Never switch accounts, spend extra
credits or change permissions without the user's approval.
"""


def guidance(profile, remove):
    folder = profile.parent / "rules"
    path = folder / "theguard.md"
    if folder.is_symlink() or path.is_symlink():
        raise ValueError("link")
    if path.exists():
        if not path.is_file() or path.stat().st_size != len(RULE.encode()) or path.read_bytes() != RULE.encode():
            return "Custom rule kept"
        if remove:
            path.unlink()
            return "Rule removed"
    elif not remove:
        folder.mkdir(mode=0o700, exist_ok=True)
        with path.open("x", encoding="utf-8") as out:
            out.write(RULE)
    return "No rule" if remove else "Rule installed"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=installed())
    parser.add_argument("--apply", action="store_true", help="write changes instead of previewing")
    parser.add_argument("--remove", action="store_true", help="remove only matching entries")
    parser.add_argument("--inventory", action="store_true", help="read-only TheGuard profile summary in JSON")
    parser.add_argument("--repair", action="store_true", help="check every connection, put right what TheGuard wrote, and ask TheGuard itself. Exits with 1 if something needs you")
    parser.add_argument("--rule", action="store_true", help="also install the Antigravity global coordination rule")
    parser.add_argument("--client", choices=tuple(FILES), help="limit the operation to one client")
    options = parser.parse_args()
    if options.inventory and (options.apply or options.remove):
        parser.error("Inventory is read-only")
    if options.repair and (options.inventory or options.apply or options.remove or options.client):
        parser.error("Repair goes over every client by itself")
    profiles = []
    if not options.binary or not (options.remove or os.access(options.binary, os.X_OK)):
        parser.error("Install TheGuard first or provide --binary")
    binary = str(options.binary.absolute())
    if options.repair:
        well, words = repair(binary)
        print(words)
        sys.exit(0 if well else 1)
    for name, path in FILES.items():
        if options.client and options.client != name:
            continue
        try:
            if path.is_symlink() or not path.is_absolute():
                raise ValueError("expected regular file")
            if name == "Antigravity" and (path.parent.is_symlink() or path.parent.parent.is_symlink()):
                raise ValueError("linked folder")
            if absent(name, path):
                if options.inventory:
                    profiles.append({"name": name, "status": "Ready"})
                    continue
                if options.remove:
                    continue
                if not options.apply:
                    print(name + " · Ready to register")
                    continue
                with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as out:
                    out.write("" if name == "Codex" else "{}")
            if not path.is_file():
                continue
            if options.inventory:
                with path.open("rb") as src:
                    data = src.read(8 * 1024 * 1024 + 1)
                if len(data) > 8 * 1024 * 1024:
                    raise ValueError("profile too large")
                text = data.decode()
                row = {"name": name, **state(name, text, binary)}
                if row["status"] in ("Registered", "Disabled"):
                    row["managed"] = modify(name, text, binary, True)[0] != text
                if row["status"] == "Registered":
                    at = seen(name, binary)
                    row["proof"] = "App not found" if not found(name) else "Last connected " + at if at else "Not seen connecting yet"
                try:
                    known = skill(name, binary)
                except (ValueError, OSError):
                    known = "Custom"
                if known:
                    row["skill"] = known
                if name == "Antigravity":
                    rule = path.parent / "rules/theguard.md"
                    row["guidance"] = ("Custom" if rule.parent.is_symlink() or rule.is_symlink() else
                                       "Missing" if not rule.exists() else
                                       "Installed" if rule.is_file() and rule.stat().st_size == len(RULE.encode())
                                       and rule.read_bytes() == RULE.encode() else "Custom")
                profiles.append(row)
                continue
            if path.stat().st_size > 8 * 1024 * 1024:
                raise ValueError("profile too large")
            old = path.read_bytes()
            new, connected = modify(name, old.decode(), binary, options.remove)
            if new.encode() == old:
                if options.remove:
                    status = "Unchanged"
                else:
                    # A tool may add to our entry, such as what the person approved. It is still ours to tell when to ask.
                    status = "Registered" if connected or inventory(name, new, binary)["status"] == "Registered" else "Existing entry kept"
            elif options.apply:
                replace(path, old, new)
                forget(name)
                status = "Registered" if connected else "Removed"
            else:
                status = "Ready to register" if connected else "Ready to remove"
            if options.apply and (status == "Removed" and not still_connected(SKILLS.get(name), binary, name) or status == "Registered"):
                try:
                    if skill(name, binary, "remove" if options.remove else "add") == "Custom":
                        print(name + " skill · Yours was kept")
                except (OSError, ValueError):
                    print(name + " skill · Check the skills folder")
            if name == "Antigravity" and options.apply and (options.remove and status == "Removed" or options.rule and connected):
                try:
                    print("Antigravity guidance · " + guidance(path, options.remove))
                except (OSError, ValueError):
                    print("Antigravity guidance · Check rules folder")
        except (ValueError, AttributeError, TypeError, OSError, RecursionError):
            status = "Skipped · check file or permissions"
        if options.inventory:
            profiles.append({"name": name, "status": "Check profile"})
        else:
            print(name + " · " + status)
    if options.inventory:
        print(json.dumps(profiles))
