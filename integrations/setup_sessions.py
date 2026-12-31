"""Install local session hooks in existing CLI profiles. Never grant trust."""
import argparse
import json
import os
from pathlib import Path
import re
import shlex
import stat
import subprocess
import sys
import tempfile

# Isolated Python omits the script directory from its import path.
import runpy
hook_config = runpy.run_path(str(Path(__file__).resolve().with_name("health.py")))["hook_config"]


def unique(items):
    if len(dict(items)) != len(items):
        raise ValueError("duplicate keys")
    return dict(items)


def updated(text, source, collector, remove=False):
    doc = json.loads(text, object_pairs_hook=unique)
    hooks = doc.setdefault("hooks", {})
    command = shlex.join([sys.executable, "-I", "-B", str(collector), source])
    changed = False
    for event in hook_config(source)["hooks"]:
        entry = {"hooks": [{"type": "command", "command": command, "timeout": 3}]}
        groups = hooks.get(event, [])
        if not isinstance(groups, list):
            raise ValueError("invalid event")
        if remove and entry in groups:
            groups.remove(entry)
            if not groups:
                del hooks[event]
            changed = True
        elif not remove and entry not in groups:
            if any("health.py" in str(h.get("command", "")) for g in groups for h in g.get("hooks", [])):
                continue
            hooks.setdefault(event, []).append(entry)
            changed = True
    if source == "Claude":
        status = {"type": "command", "command": command + " --status-line"}
        if remove and doc.get("statusLine") == status:
            del doc["statusLine"]
            changed = True
        elif not remove and "statusLine" not in doc:
            doc["statusLine"] = status
            changed = True
    return json.dumps(doc, ensure_ascii=False, indent=2) + "\n" if changed else text


def repaired(text, source, collector):
    """Handlers that TheGuard wrote for a copy or a Python that is gone are taken out, and the present ones put in. None if none of ours are there."""
    doc = json.loads(text, object_pairs_hook=unique)
    present, found = shlex.join([sys.executable, "-I", "-B", str(collector), source]), False

    def kind(command):
        try:
            words = shlex.split(command)
        except (ValueError, AttributeError, TypeError):
            return None
        if words[-1:] == ["--status-line"]:
            words.pop()
        if len(words) != 5 or words[1:3] != ["-I", "-B"] or Path(words[3]).name != "health.py" or words[4] != source:
            return None
        # Our own file with another Python can't be vouched for, so it gets the one that runs this.
        return "ours" if shlex.join(words) == present or words[3] != str(collector) and Path(words[0]).is_file() and Path(words[3]).is_file() else "gone"
    hooks = doc.get("hooks", {})
    for event, groups in list(hooks.items()):
        kinds = [kind(g["hooks"][0].get("command")) if len(g.get("hooks", [])) == 1 else None for g in groups]
        found = found or any(kinds)
        hooks[event] = [g for g, k in zip(groups, kinds) if k != "gone"]
        if not hooks[event] and "gone" in kinds:
            del hooks[event]
    if source == "Claude" and isinstance(doc.get("statusLine"), dict) and kind(doc["statusLine"].get("command")) == "gone":
        del doc["statusLine"]
    if not found:
        return None
    return updated(json.dumps(doc, ensure_ascii=False, indent=2) + "\n", source, collector) if doc != json.loads(text) else updated(text, source, collector)


def profile(path):
    if path.parent.is_symlink() or path.is_symlink() or (path.exists() and
            (not path.is_file() or path.stat().st_size > 8 * 1024 * 1024)):
        raise ValueError("not a regular file")
    return path.read_bytes() if path.exists() else None


def inventory(path, source):
    data = profile(path)
    text = (b"{}" if data is None else data).decode()
    collector = Path(__file__).resolve().with_name("health.py")
    active = updated(text, source, collector, True) != text
    changed = updated(text, source, collector) != text
    row = {"name": source, "managed": active,
           "status": ("Partial" if changed else "Configured") if active else ("Ready" if changed else "Custom")}
    if source == "Claude":
        doc = json.loads(text)
        row["customStatus"] = "statusLine" in doc and "statusLine" in json.loads(updated(text, source, collector, True))
    return row


def records(source, collector):
    """Whether a handler does its work: the same command, given one invented event in a home of its own."""
    with tempfile.TemporaryDirectory(prefix="theguard-hook-") as home:
        event = {"hook_event_name": "SessionStart", "session_id": "theguard-check", "cwd": home}
        try:
            run = subprocess.run([sys.executable, "-I", "-B", str(collector), source], input=json.dumps(event).encode(), env={**os.environ, "HOME": home, "USERPROFILE": home},
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
        except (OSError, subprocess.SubprocessError):
            return False
        return run.returncode == 0 and (Path(home) / ".theguard-health/health.json").is_file()


def hooks_off(path):
    """Codex runs no hooks at all when its own settings turn that feature off."""
    text = path.read_text("utf-8") if path.is_file() else ""
    table = re.search(r"(?ms)^[ \t]*\[[ \t]*features[ \t]*\][^\n]*\n(.*?)(?=^[ \t]*\[|\Z)", text)
    return bool(table and re.search(r"(?m)^[ \t]*hooks[ \t]*=[ \t]*false\b", table[1]) or re.search(r"(?m)^[ \t]*features[ \t]*\.[ \t]*hooks[ \t]*=[ \t]*false\b", text))


def elsewhere(text, source, collector):
    """Whether a handler belongs to another copy of TheGuard, which this one can't answer for."""
    commands = [str(h.get("command", "")) for groups in json.loads(text).get("hooks", {}).values() for g in groups for h in g.get("hooks", [])]
    return any("health.py" in c and str(collector) not in "".join(shlex.split(c)) for c in commands)


def configure(path, source, remove=False, repair=False):
    old = profile(path)
    text = old.decode() if old is not None else "{}"
    collector = Path(__file__).resolve().with_name("health.py")
    new = repaired(text, source, collector) if repair else updated(text, source, collector, remove)
    if new is None or new == text:
        return new is not None
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as fp:
        temp = Path(fp.name)
        fp.write(new.encode())
    try:
        if old is None:
            os.link(temp, path)
        else:
            os.chmod(temp, stat.S_IMODE(path.stat().st_mode))
            if path.is_symlink() or path.read_bytes() != old:
                raise ValueError("concurrent edit")
            os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--client", choices=("Claude", "Codex"))
    parser.add_argument("--inventory", action="store_true")
    parser.add_argument("--remove", action="store_true")
    parser.add_argument("--repair", action="store_true")
    opts = parser.parse_args()
    rows, trouble = [], False
    home = Path.home()
    claude = Path(os.getenv("CLAUDE_CONFIG_DIR", home / ".claude"))
    # A new Claude Code profile has no settings.json until a setting changes. Its state file shows that it's in use.
    state = (claude if "CLAUDE_CONFIG_DIR" in os.environ else home) / ".claude.json"
    clients = {"Claude": (claude, "settings.json", state),
               "Codex": (Path(os.getenv("CODEX_HOME", home / ".codex")), "hooks.json", "config.toml")}
    for name, (folder, target, marker) in clients.items():
        if opts.client and name != opts.client:
            continue
        if not folder.is_absolute() or not folder.is_dir() or not ((folder / marker).is_file() or (folder / target).is_file()):
            continue
        try:
            if opts.inventory:
                rows.append(inventory(folder / target, name))
                continue
            if opts.repair:
                before, collector = profile(folder / target), Path(__file__).resolve().with_name("health.py")
                if configure(folder / target, name, repair=True) is not False:
                    after = profile(folder / target)
                    off = json.loads(after).get("disableAllHooks") is True or name == "Codex" and hooks_off(folder / "config.toml")
                    word = (" off" if off else " elsewhere" if elsewhere(after.decode(), name, collector) else " broken" if not records(name, collector) else " tested" if after == before else " repaired")
                    print(name + word)
                    trouble = trouble or word in (" elsewhere", " broken")
                continue
            configure(folder / target, name, opts.remove)
            print(name)
        except (OSError, ValueError, TypeError, AttributeError, RecursionError):
            if opts.inventory:
                rows.append({"name":name, "status":"Check profile"})
            else:
                print(name + " skipped")
                trouble = trouble or opts.repair
    if opts.inventory:
        print(json.dumps(rows))
    sys.exit(trouble)
