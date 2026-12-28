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


def modify(name, text, binary, remove=False):
    entry = {"command": binary, "args": ["--mcp-resources"]}
    if name == "Codex":
        section = '\n[mcp_servers.theguard]\ncommand = ' + json.dumps(binary, ensure_ascii=False) + '\nargs = ["--mcp-resources"]\n'
        current = tomllib.loads(text).get("mcp_servers", {}).get("theguard")
        if remove and current == entry and section in text:
            result = text.replace(section, "", 1)
        elif not remove and current is None:
            result = text + section
        else:
            return text, current == entry
        tomllib.loads(result)
        return result, not remove
    doc = json.loads(text)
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
    return json.dumps(doc, ensure_ascii=False, indent=2) + "\n", not remove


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
        if path.read_bytes() != old:
            raise ValueError("concurrent edit")
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    default = HOME / "Applications/TheGuard.app/Contents/MacOS/TheGuard" if sys.platform == "darwin" else shutil.which("theguard")
    parser.add_argument("--binary", type=Path, default=default)
    parser.add_argument("--apply", action="store_true", help="write changes instead of previewing")
    parser.add_argument("--remove", action="store_true", help="remove only matching entries")
    options = parser.parse_args()
    if not options.binary or not (options.remove or os.access(options.binary, os.X_OK)):
        parser.error("Install TheGuard first or provide --binary")
    binary = str(options.binary.absolute())
    for name, path in FILES.items():
        if not path.is_file():
            continue
        try:
            old = path.read_bytes()
            new, connected = modify(name, old.decode(), binary, options.remove)
            if new.encode() == old:
                print(name, "already connected" if connected else "unchanged")
                continue
            if options.apply:
                replace(path, old, new)
            print(name, ("added" if connected else "removed") if options.apply else ("would add" if connected else "would remove"))
        except (ValueError, AttributeError, TypeError, OSError):
            print(name, "skipped, check file format or concurrent edit", file=sys.stderr)
