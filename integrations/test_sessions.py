import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from setup_sessions import configure, updated


class SessionSetupTests(unittest.TestCase):
    def test_preserves_existing_handlers_and_status(self):
        old = {"statusLine": {"command": "existing"}, "hooks": {"Stop": [{"hooks": [{"command": "other"}]}]}}
        args = ("Claude", Path("/Applications/The Guard.app/health.py"))
        new = updated(json.dumps(old), *args)
        self.assertEqual(new, updated(new, *args))
        self.assertEqual(json.loads(new)["statusLine"], old["statusLine"])
        self.assertEqual(json.loads(updated(new, *args, remove=True)), old)

    def test_rejects_symlink(self):
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "settings.json"
            f.symlink_to(Path(d) / "elsewhere")
            with self.assertRaises(ValueError):
                configure(f, "Claude")

    def test_isolated_install_and_events(self):
        with tempfile.TemporaryDirectory() as d:
            home = Path(d)
            env = {"HOME": d, "PATH": os.defpath}
            for dirname, marker in [(".claude", "settings.json"), (".codex", "config.toml")]:
                (home / dirname).mkdir()
                (home / dirname / marker).write_text("{}" if marker.endswith("json") else "")
            script = Path(__file__).with_name("setup_sessions.py")
            run = [sys.executable, "-I", "-B", str(script)]
            subprocess.check_output(run, env=env)
            for filename, kind in [(".codex/hooks.json", "PostModelRequest"), (".claude/settings.json", "statusLine")]:
                cfg = json.loads((home / filename).read_text())
                command = cfg[kind] if kind == "statusLine" else cfg["hooks"][kind][0]["hooks"][0]
                data = dict(session_id="private-name", hook_event_name=kind, status="completed",
                            context_window={"used_percentage": 78}, token_usage={"input_tokens": 253}, prompt="TOP_SECRET")
                output = subprocess.check_output(command["command"], shell=True, env=env, input=json.dumps(data), text=True)
                self.assertEqual(output.strip(), "Context 78%" if kind == "statusLine" else "")
            raw = (home / ".theguard-health/health.json").read_text()
            self.assertNotIn("TOP_SECRET", raw)
            self.assertNotIn("private-name", raw)
            self.assertEqual(len(json.loads(raw)), 2)
            subprocess.check_output(run + ["--remove"], env=env)
            self.assertFalse(json.loads((home / ".codex/hooks.json").read_text())["hooks"])

    def test_selective_setup_reports_custom_status_and_leaves_other_client_alone(self):
        with tempfile.TemporaryDirectory() as d:
            home = Path(d)
            env = {"HOME": d, "PATH": os.defpath}
            f = home/".claude/settings.json"
            f.parent.mkdir()
            f.write_text('{"statusLine":{"command":"secret"}}')
            other = home/".codex/hooks.json"
            other.parent.mkdir()
            other.write_text("{}")
            run = [sys.executable, "-I", "-B", str(Path(__file__).with_name("setup_sessions.py")), "--client", "Claude"]
            def read():
                data = subprocess.check_output(run+["--inventory"], env=env)
                self.assertNotIn(b"secret", data)
                return json.loads(data)[0]
            self.assertTrue(read()["customStatus"])
            self.assertFalse(read()["managed"])
            subprocess.check_output(run, env=env)
            self.assertTrue(read()["managed"])
            self.assertEqual(other.read_text(), "{}")
            subprocess.check_output(run+["--remove"], env=env)
            self.assertFalse(read()["managed"])
            self.assertIn("secret", f.read_text())
            f.write_text('{"secret":1,"secret":2}')
            self.assertEqual(read()["status"], "Check profile")
