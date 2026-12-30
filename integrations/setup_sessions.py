"""Install local session hooks in existing CLI profiles. Never grant trust."""
import json
import os
from pathlib import Path
import shlex
import stat
import sys
import tempfile

# Isolated Python omits the script directory from its import path.
import runpy
hook_config = runpy.run_path(str(Path(__file__).resolve().with_name("health.py")))["hook_config"]


def updated(text, source, collector, remove=False):
    doc = json.loads(text)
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


def configure(path, source, remove=False):
    if path.is_symlink() or (path.exists() and not path.is_file()):
        raise ValueError("not a regular file")
    old = path.read_bytes() if path.exists() else None
    text = old.decode() if old is not None else "{}"
    new = updated(text, source, Path(__file__).resolve().with_name("health.py"), remove)
    if new == text:
        return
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
    home = Path.home()
    claude = Path(os.getenv("CLAUDE_CONFIG_DIR", home / ".claude"))
    # A new Claude Code profile has no settings.json until a setting changes. Its state file shows that it's in use.
    state = (claude if "CLAUDE_CONFIG_DIR" in os.environ else home) / ".claude.json"
    clients = {"Claude": (claude, "settings.json", state),
               "Codex": (Path(os.getenv("CODEX_HOME", home / ".codex")), "hooks.json", "config.toml")}
    for name, (folder, target, marker) in clients.items():
        if not folder.is_absolute() or not folder.is_dir() or not ((folder / marker).is_file() or (folder / target).is_file()):
            continue
        try:
            configure(folder / target, name, "--remove" in sys.argv)
            print(name)
        except (OSError, ValueError, TypeError, AttributeError):
            print(name + " skipped")
