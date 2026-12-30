"""Unpacks the Linux download and sets up agents with nothing else: no repository, and an invented home. Give it the .tar.gz."""
import json, os, subprocess, sys, tarfile, tempfile
from pathlib import Path

FILES = {"theguard", "LICENSE", "README.md", "scripts/connect-agents.py", "integrations/health.py", "integrations/budgets.py", "integrations/otel.py", "integrations/setup_sessions.py",
         "integrations/pyproject.toml", "integrations/amplifier_module_hooks_theguard/__init__.py"}
archive = Path(sys.argv[1]).resolve()

with tempfile.TemporaryDirectory(prefix="The Guard ") as t:       # a space in the path, as people have
    home = Path(t) / "home"; (home / ".claude").mkdir(parents=True); (home / ".codex").mkdir()
    (home / ".claude.json").write_text('{"other":true}'); (home / ".codex/config.toml").write_text("")     # both as new as they come
    with tarfile.open(archive) as z: z.extractall(Path(t) / "apps", filter="data")
    d = Path(t) / "apps" / archive.name.removesuffix(".tar.gz")
    assert {str(f.relative_to(d)) for f in d.rglob("*") if f.is_file()} == FILES, "the download holds something else"
    env = {"HOME": str(home), "PATH": os.defpath, "THEGUARD_FOLDER": str(home / "guard")}
    def run(*a, **k): return subprocess.run(a, cwd=home, env=env, check=True, capture_output=True, text=True, timeout=30, **k).stdout
    def script(name, *a): return run(sys.executable, "-B", str(d / name), *a)

    # Register, then start the server exactly as the client would.
    assert script("scripts/connect-agents.py", "--apply") == "Claude Code · Registered\nCodex · Registered\n"
    server = json.loads((home / ".claude.json").read_text())["mcpServers"]["theguard"]
    assert server["command"] == str(d / "theguard"), server
    hello = {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}}}
    assert json.loads(run(server["command"], *server["args"], input=json.dumps(hello) + "\n"))["result"]["serverInfo"], "no answer"

    # Add the hooks, then send each client's event through the command it was given.
    assert script("integrations/setup_sessions.py") == "Claude\nCodex\n"
    for file, source in (".claude/settings.json", "Claude"), (".codex/hooks.json", "Codex"):
        command = json.loads((home / file).read_text())["hooks"]["UserPromptSubmit"][0]["hooks"][0]["command"]
        run("/bin/sh", "-c", command, input=json.dumps({"session_id": source, "hook_event_name": "UserPromptSubmit"}))
    rows = json.loads((home / ".theguard-health/health.json").read_text())
    assert {(r["source"], r["state"]) for r in rows} == {("Claude", "working"), ("Codex", "working")}, rows

    # The telemetry receiver is there too, and only prints what to add until someone starts it.
    assert "4318" in script("integrations/otel.py", "--config", "Claude")

    # And take it all out again.
    script("scripts/connect-agents.py", "--remove", "--apply"); script("integrations/setup_sessions.py", "--remove")
    for f in ".claude.json", ".claude/settings.json", ".codex/config.toml", ".codex/hooks.json": assert "theguard" not in (home / f).read_text(), f
    assert not list(d.rglob("__pycache__")), "the scripts left something behind"
print("The download sets up agents by itself.")
