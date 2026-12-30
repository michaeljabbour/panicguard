#!/usr/bin/env python3
"""Register TheGuard's resource-only stdio server once per installed client. Python 3.11+."""
import argparse
import json
import os
from pathlib import Path
import shutil
import stat
import sys
import tempfile
if sys.version_info < (3, 11):
    print("Python 3.11 or newer required", file=sys.stderr)
    sys.exit(11)
import tomllib

HOME = Path.home()
CONFIG = Path(os.getenv("XDG_CONFIG_HOME", HOME / ".config"))
FILES = {
    "Claude Code": HOME / ".claude.json",
    "Codex": Path(os.getenv("CODEX_HOME", HOME / ".codex")) / "config.toml",
    "Amplifier": HOME / ".amplifier/mcp.json",
    "Gemini CLI": HOME / ".gemini/settings.json",
    "Qwen Code": HOME / ".qwen/settings.json",
    "Cursor": HOME / ".cursor/mcp.json",
    "Copilot CLI": HOME / ".copilot/mcp-config.json",
    "OpenCode": CONFIG / "opencode/opencode.json",
}


def installed():
    """The Mac app, or the program this script was unpacked with, or the one on PATH."""
    if sys.platform == "darwin":
        return HOME / "Applications/TheGuard.app/Contents/MacOS/TheGuard"
    beside = Path(__file__).resolve().parents[1] / "theguard"
    return beside if beside.is_file() else shutil.which("theguard")


def unique_object(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError("duplicate keys")
    return obj


def modify(name, text, binary, remove=False):
    entry = {"command": binary, "args": ["--mcp-resources"]}
    if name == "Codex":
        section = '\n[mcp_servers.theguard]\ncommand = ' + json.dumps(binary, ensure_ascii=False) + '\nargs = ["--mcp-resources"]\n'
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
    doc = json.loads(text, object_pairs_hook=unique_object)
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
    if name == "Codex":
        servers = tomllib.loads(text).get("mcp_servers", {})
    else:
        doc = json.loads(text, object_pairs_hook=unique_object)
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


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=installed())
    parser.add_argument("--apply", action="store_true", help="write changes instead of previewing")
    parser.add_argument("--remove", action="store_true", help="remove only matching entries")
    parser.add_argument("--inventory", action="store_true", help="read-only TheGuard profile summary in JSON")
    options = parser.parse_args()
    if options.inventory and (options.apply or options.remove):
        parser.error("Inventory is read-only")
    profiles = []
    if not options.binary or not (options.remove or os.access(options.binary, os.X_OK)):
        parser.error("Install TheGuard first or provide --binary")
    binary = str(options.binary.absolute())
    for name, path in FILES.items():
        try:
            if path.is_symlink() or not path.is_absolute():
                raise ValueError("expected regular file")
            if not path.is_file():
                continue
            if options.inventory:
                with path.open("rb") as src:
                    data = src.read(8 * 1024 * 1024 + 1)
                if len(data) > 8 * 1024 * 1024:
                    raise ValueError("profile too large")
                profiles.append({"name": name, **inventory(name, data.decode(), binary)})
                continue
            old = path.read_bytes()
            new, connected = modify(name, old.decode(), binary, options.remove)
            if new.encode() == old:
                if options.remove:
                    status = "Unchanged"
                else:
                    status = "Registered" if connected else "Existing entry kept"
            elif options.apply:
                replace(path, old, new)
                status = "Registered" if connected else "Removed"
            else:
                status = "Ready to register" if connected else "Ready to remove"
        except (ValueError, AttributeError, TypeError, OSError, RecursionError):
            status = "Skipped · check file or permissions"
        if options.inventory:
            profiles.append({"name": name, "status": "Check profile"})
        else:
            print(name + " · " + status)
    if options.inventory:
        print(json.dumps(profiles))
