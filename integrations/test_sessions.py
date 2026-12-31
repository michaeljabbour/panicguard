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

    def test_new_claude_profile_without_settings(self):
        """Claude Code writes settings.json only once a setting changes, so a new installation has none."""
        script = Path(__file__).with_name("setup_sessions.py")
        for custom in (False, True):
            with self.subTest(custom=custom), tempfile.TemporaryDirectory() as d:
                home, folder = Path(d), Path(d) / ("custom" if custom else ".claude")
                env = {"HOME": d, "PATH": os.defpath, **({"CLAUDE_CONFIG_DIR": str(folder)} if custom else {})}
                run = [sys.executable, "-I", "-B", str(script)]
                folder.mkdir()
                self.assertEqual(subprocess.check_output(run, env=env, text=True), "", "no sign that Claude Code is used")
                self.assertEqual(list(folder.iterdir()), [])
                ((folder if custom else home) / ".claude.json").write_text("{}")
                self.assertEqual(subprocess.check_output(run + ["--remove"], env=env, text=True), "Claude\n")
                self.assertFalse((folder / "settings.json").exists(), "removing makes no file")
                self.assertEqual(subprocess.check_output(run, env=env, text=True), "Claude\n")
                self.assertIn("SessionStart", json.loads((folder / "settings.json").read_text())["hooks"])

    def test_repair_replaces_only_our_own_handlers_that_lead_nowhere(self):
        script = Path(__file__).with_name("setup_sessions.py")
        with tempfile.TemporaryDirectory() as d:
            home, env = Path(d), {"HOME": d, "PATH": os.defpath}
            run = [sys.executable, "-I", "-B", str(script)]
            def check(command):
                r = subprocess.run(command + ["--repair"], env=env, stdout=subprocess.PIPE, text=True)
                return r.returncode, r.stdout
            for name in (".claude", ".codex"):
                (home / name).mkdir()
            (home / ".codex/config.toml").write_text("")
            mine = {"hooks": [{"type": "command", "command": "mine"}]}
            claude, codex = home / ".claude/settings.json", home / ".codex/hooks.json"
            claude.write_text(json.dumps({"theme": "dark", "hooks": {"Stop": [mine]}}))
            self.assertEqual(subprocess.check_output(run + ["--repair"], env=env, text=True), "", "nobody gets hooks they left out")
            self.assertFalse(codex.exists())
            subprocess.check_output(run + ["--client", "Claude"], env=env)
            good = claude.read_text()
            self.assertEqual(subprocess.check_output(run + ["--repair"], env=env, text=True), "Claude tested\n")
            self.assertEqual(claude.read_text(), good)
            here = str(script.resolve().with_name("health.py"))
            self.assertIn(here, good)
            claude.write_text(good.replace(here, "/gone/TheGuard.app/health.py"))
            self.assertEqual(subprocess.check_output(run + ["--repair"], env=env, text=True), "Claude repaired\n")
            self.assertEqual(json.loads(claude.read_text()), json.loads(good))
            self.assertIn(mine, json.loads(claude.read_text())["hooks"]["Stop"])
            self.assertFalse((home / ".theguard-health").exists(), "the test event stays out of the person's records")
            # Another copy that is there but does nothing, and a handler of our own that does nothing.
            other = home / "Other/health.py"
            other.parent.mkdir()
            other.write_text("raise SystemExit(1)")
            claude.write_text(good.replace(here, str(other)))
            self.assertEqual(check(run), (1, "Claude elsewhere\n"))
            # Our own file, started with a Python that fails, is not what was tried out.
            bad = home / "python"
            bad.write_text("#!/bin/sh\nexit 1\n")
            bad.chmod(0o700)
            claude.write_text(good.replace(sys.executable, str(bad)))
            self.assertEqual(check(run), (0, "Claude repaired\n"))
            self.assertEqual(json.loads(claude.read_text())["hooks"]["SessionStart"], json.loads(good)["hooks"]["SessionStart"])
            claude.write_text(json.dumps({**json.loads(good), "disableAllHooks": True}))
            self.assertEqual(check(run), (0, "Claude off\n"))
            claude.write_text("{")
            self.assertEqual(check(run), (1, "Claude skipped\n"))
            # Codex has a switch of its own for every hook.
            switch, by = home / ".codex/config.toml", run + ["--client", "Codex"]
            subprocess.check_output(by, env=env)
            self.assertEqual(check(by), (0, "Codex tested\n"))
            for text, word in (("[features]\nhooks = false\n", "off"), ("features.hooks=false\n", "off"), ("[features]\nhooks = true\n", "tested"), ("[other]\nhooks = false\n", "tested")):
                switch.write_text(text)
                self.assertEqual(check(by), (0, f"Codex {word}\n"))
            codex.unlink()
            copy = home / "Copy"
            copy.mkdir()
            (copy / script.name).write_bytes(script.read_bytes())
            whole = Path(here).read_text()
            (copy / "health.py").write_text(whole)
            broken = [sys.executable, "-I", "-B", str(copy / script.name)]
            claude.write_text("{}")
            subprocess.check_output(broken + ["--client", "Claude"], env=env)
            (copy / "health.py").write_text(whole.replace("def decode(", "def decode(*a): raise SystemExit(1)\ndef unused("))
            self.assertEqual(check(broken), (1, "Claude broken\n"))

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
