"""Smoke test a built Mac candidate with a synthetic home, account and client."""
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time


def check(app, home):
    binary = app / "Contents/MacOS/TheGuard"
    resources = app / "Contents/Resources"
    profile = home / ".gemini/config/mcp_config.json"
    profile.parent.mkdir(parents=True)
    profile.touch()
    cursor = home / ".cursor/mcp.json"
    cursor.parent.mkdir()
    cursor.write_text('{"unrelated":true}')
    state = home / "data"
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), THEGUARD_FOLDER=str(state),
               CODEX_HOME=str(home / ".codex"), XDG_CONFIG_HOME=str(home / ".config"))
    helper = [sys.executable, "-I", "-B", str(resources / "connect-agents.py"), "--binary", str(binary), "--client", "Antigravity"]
    subprocess.run(helper + ["--apply", "--rule"], env=env, check=True)
    rule = profile.parent / "rules/theguard.md"
    assert rule.exists()
    assert cursor.read_text() == '{"unrelated":true}'
    inventory = json.loads(subprocess.check_output(helper + ["--inventory"], env=env))
    assert len(inventory) == 1 and inventory[0]["managed"] and inventory[0]["guidance"] == "Installed"
    print("ok    Scoped registration verified without changing Cursor")
    entry = json.loads(profile.read_text())["mcpServers"]["theguard"]
    assert entry == {"command": str(binary), "args": ["--mcp-resources"]}

    data = {"rate_limits": {"five_hour": {"used_percentage": 100, "resets_at": int(time.time())+3600}}}
    subprocess.run([sys.executable, "-I", "-B", str(resources / "budgets.py"), "Claude"], env=env,
                   input=json.dumps(data), text=True, check=True)
    state.mkdir()
    (home / ".theguard-health").rename(state / "health")
    options = ["-welcomed", "YES", "-updates", "NO", "-autoPause", "NO", "-privacy", "never",
               "-captureCheck", "NO", "-sounds", "NO", "-speak", "NO", "-agentsPause", "never",
               "-agentsShare", "YES", "-shareAdvice", "YES", "-adjustBids", "YES", "--as-login"]
    guard = subprocess.Popen([binary, *options], env=env)
    try:
        for _ in range(100):
            if (state / "control.sock").is_socket():
                break
            time.sleep(.1)
        assert (state / "control.sock").is_socket()
        with subprocess.Popen([entry["command"], *entry["args"], "-agentsShare", "YES"], env=env,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as client:
            def command(method, params, request=True):
                m = dict(jsonrpc="2.0", method=method, params=params)
                if request:
                    m["id"] = 1
                client.stdin.write(json.dumps(m)+"\n")
                client.stdin.flush()
                if request:
                    assert select.select([client.stdout], [], [], 6)[0], method
                    return json.loads(client.stdout.readline())["result"]

            def call(name, **args):
                result = command("tools/call", {"name": name, "arguments": args})
                return json.loads(result["content"][0]["text"])

            hello = command("initialize", {"clientInfo":{"name":"Antigravity","version":"fixture"}})
            assert "Blender" in hello["instructions"] and "renew" in hello["instructions"]
            command("notifications/initialized", {}, False)
            tools = command("tools/list", {})["tools"]
            assert [t["name"] for t in tools] == ["claim", "renew", "release"]
            for _ in range(30):
                preview = call("claim", mb=64, preview=True, provider="Claude")
                if preview.get("advice", {}).get("status") == "defer":
                    break
                time.sleep(.25)
            assert preview["answer"] == "preview" and "claim" not in preview, preview
            assert preview["advice"]["status"] == "defer", preview
            rejected = call("claim", mb=64, provider="Claude")
            assert rejected["answer"] == "defer" and "claim" not in rejected, rejected
            print("ok    Preview and exhausted allowance reserved nothing")
            turn = call("claim", mb=64, bid=2, uses=["blender"], why="Fixture")
            assert turn["answer"] == "go", turn
            assert call("renew", claim=turn["claim"])["answer"] == "go"
            assert call("release", claim=turn["claim"], outcome="failed")["answer"] == "released"
            print("ok    Local work granted, renewed and released")
            marker = home / "should-never-run"
            for flags, expected in [(["--preview"], 0), ([], 75)]:
                result = subprocess.run([binary, "--claim", "64", "--provider", "Claude", *flags,
                                         "--", "/usr/bin/touch", marker], timeout=10, env=env)
                assert result.returncode == expected and not marker.exists()
            print("ok    Neither preview nor deferred work executed a command")
    finally:
        if guard.poll() is None:
            guard.terminate()
            guard.wait(timeout=12)
    assert "reported failure" in (state / "decisions.jsonl").read_text()
    subprocess.run(helper + ["--remove", "--apply"], env=env, check=True)
    assert not rule.exists() and "theguard" not in profile.read_text()
    print("ok    Outcome saved and registration removed")


if __name__ == "__main__":
    if not __debug__:
        sys.exit("Run without -O")
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="tg-cap-") as directory:
        home = Path(directory).resolve()
        # Even when given a production bundle, never run the user's bundle ID.
        app = home / "TheGuard.app"
        subprocess.run(["/usr/bin/ditto", Path(sys.argv[1]).resolve(), app], check=True)
        bundle = "io.github.michaeljabbour.theguard.check" + str(os.getpid())
        subprocess.run(["/usr/libexec/PlistBuddy", "-c", "Set :CFBundleIdentifier " + bundle,
                        app / "Contents/Info.plist"], check=True)
        subprocess.run(["/usr/bin/codesign", "--force", "--options", "runtime", "--sign", "-", app], check=True)
        check(app, home)
