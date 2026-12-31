"""Run the same isolated helper as the app. Never touch real client profiles."""
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/connect-agents.py"


class Isolated(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="The Guard ")
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.binary = self.home / "The Guard"
        self.binary.touch(mode=0o700)

    def invoke(self, *args):
        return subprocess.check_output(
            [sys.executable, "-I", "-B", str(SCRIPT), "--binary", str(self.binary), *args],
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)}, text=True)

    def profile(self, rel, text):
        file = self.home / rel
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
        file.chmod(0o600)
        return file


@unittest.skipUnless(sys.version_info >= (3, 11), "Reads TOML back")
class RegistrationTests(Isolated):
    def test_preview_register_repeat_and_remove(self):
        import tomllib
        self.assertEqual(self.invoke("--apply"), "")
        paths = [".claude.json", ".amplifier/mcp.json", ".gemini/settings.json",
                 ".qwen/settings.json", ".cursor/mcp.json", ".copilot/mcp-config.json",
                 ".config/opencode/opencode.json"]
        files = [self.profile(p, '{"other":true}') for p in paths]
        original = '# keep this comment\n[features]\nexample = false\n'
        codex = self.profile(".codex/config.toml", original)
        self.assertEqual(self.invoke().count("Ready to register"), 8)
        self.assertEqual(codex.read_text(), original)
        self.assertTrue(all(f.read_text() == '{"other":true}' for f in files))
        self.assertEqual(self.invoke("--apply").count("Registered"), 8)
        before = [f.stat().st_ino for f in files + [codex]]
        self.assertEqual(self.invoke("--apply").count("Registered"), 8)
        self.assertEqual(before, [f.stat().st_ino for f in files + [codex]])
        entry = {"command": str(self.binary), "args": ["--mcp-resources"]}
        self.assertEqual(tomllib.loads(codex.read_text())["mcp_servers"]["theguard"], entry)
        for f in files:
            doc = json.loads(f.read_text())
            self.assertTrue(doc["other"])
            self.assertEqual(stat.S_IMODE(f.stat().st_mode), 0o600)
            if f.parent.name == "opencode":
                self.assertEqual(doc["mcp"]["theguard"]["command"], [str(self.binary), "--mcp-resources"])
            else:
                server = doc["mcpServers"]["theguard"]
                for k, v in entry.items():
                    self.assertEqual(server[k], v)
                if f.parent.name == ".copilot":
                    self.assertEqual(server["tools"], ["claim", "renew", "release"])
        self.assertEqual(self.invoke("--remove").count("Ready to remove"), 8)
        self.assertEqual(self.invoke("--apply", "--remove").count("Removed"), 8)
        self.assertEqual(codex.read_text(), original)
        for f in files:
            self.assertNotIn("theguard", f.read_text())
            self.assertTrue(json.loads(f.read_text())["other"])

    def test_preserve_conflicts_invalid_files_and_links(self):
        files = [self.profile(".claude.json", '{"mcpServers":{"theguard":{"args":["--mcp"]}}}'),
                 self.profile(".codex/config.toml", '[mcp_servers.theguard]\ncommand="existing"'),
                 self.profile(".gemini/settings.json", 'invalid'),
                 self.profile(".cursor/mcp.json", '{"a":1,"a":2}')]
        target = self.profile("target", "{}")
        link = self.home / ".qwen/settings.json"
        link.parent.mkdir()
        link.symlink_to(target)
        before = [f.read_bytes() for f in files]
        result = self.invoke("--apply")
        self.assertEqual(result.count("Skipped"), 3)
        self.assertEqual(result.count("Existing entry kept"), 2)
        self.invoke("--remove", "--apply")
        self.assertTrue(link.is_symlink())
        self.assertEqual(target.read_text(), "{}")
        self.assertEqual(before, [f.read_bytes() for f in files])

    def test_inventory_is_read_only_and_redacted(self):
        files = [self.profile(".claude.json", '{}'),
                 self.profile(".cursor/mcp.json", '{"mcpServers":{"theguard":{"url":"https://secret"}}}'),
                 self.profile(".config/opencode/opencode.json", '{}'),
                 self.profile(".copilot/mcp-config.json", '{}'),
                 self.profile(".amplifier/mcp.json", '{}')]
        self.invoke("--apply")
        files += [self.profile(".gemini/settings.json", '{'),
                  self.profile(".qwen/settings.json", '{}'),
                  self.profile(".codex/config.toml", '[mcp_servers.theguard]\nenabled = false\n')]
        files[0].write_text(files[0].read_text().replace("--mcp-resources", "--mcp"))
        files[4].write_text(files[4].read_text().replace("The Guard", "secret"))
        before = [f.read_bytes() for f in files]
        result = self.invoke("--inventory")
        self.assertNotIn("secret", result)
        self.assertNotIn(str(self.home), result)
        rows = {r["name"]: r for r in json.loads(result)}
        self.assertEqual(rows["Claude Code"]["scope"], "Full tools")
        self.assertEqual(rows["OpenCode"]["scope"], "Resources")
        self.assertEqual(rows["Copilot CLI"]["status"], "Registered")
        self.assertEqual(rows["Codex"]["status"], "Disabled")
        self.assertEqual(rows["Amplifier"]["status"], "Other command")
        self.assertEqual(rows["Cursor"]["status"], "Custom entry")
        self.assertEqual(rows["Gemini CLI"]["status"], "Check profile")
        self.assertEqual(rows["Qwen Code"]["status"], "Ready")
        self.assertEqual(before, [f.read_bytes() for f in files])

    def test_antigravity_empty_profile_and_optional_rule(self):
        config = self.profile(".gemini/config/mcp_config.json", "")
        rule = config.parent / "rules/theguard.md"
        self.assertIn("Ready", self.invoke("--inventory"))
        self.assertFalse(rule.exists())
        self.invoke("--apply", "--rule")
        for phrase in ("always_on", "local work omit provider", "On defer", "Renew", "Release"):
            self.assertIn(phrase, rule.read_text())
        self.assertIn("theguard", json.loads(config.read_text())["mcpServers"])
        self.assertIn("Registered", self.invoke("--inventory"))
        self.invoke("--apply", "--remove")
        self.assertFalse(rule.exists())
        rule.write_text("personal")
        self.invoke("--apply", "--rule")
        self.invoke("--apply", "--remove")
        self.assertEqual("personal", rule.read_text())
        self.assertNotIn("theguard", json.loads(config.read_text())["mcpServers"])

    def test_selective_authorization_only_changes_one_profile(self):
        a = self.profile(".gemini/config/mcp_config.json", "")
        b = self.profile(".cursor/mcp.json", '{"other":true}')
        self.invoke("--client","Antigravity","--apply","--rule")
        self.assertEqual(b.read_text(), '{"other":true}')
        row, = json.loads(self.invoke("--inventory","--client","Antigravity"))
        self.assertTrue(row["managed"])
        self.assertEqual(row["guidance"], "Installed")
        self.invoke("--apply","--client","Cursor")
        self.invoke("--remove","--apply","--client","Antigravity")
        self.assertIn("theguard", b.read_text())
        self.assertNotIn("theguard", a.read_text())
        b.write_text(b.read_text().replace('"command":', '"note":"custom","command":'))
        row, = json.loads(self.invoke("--inventory","--client","Cursor"))
        self.assertFalse(row["managed"])
        self.invoke("--remove","--apply","--client","Cursor")
        self.assertIn("custom", b.read_text())

class JSONRegistrationTests(unittest.TestCase):
    def test_json_only_setup_does_not_require_toml(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            for path in [root/".cursor/mcp.json", root/".codex/config.toml"]:
                path.parent.mkdir()
                path.write_text("{}" if path.suffix == ".json" else "")
            call = [sys.executable, "-I", "-B", "-c",
                    "import sys,runpy;sys.modules['tomllib']=None;sys.argv.pop(0);runpy.run_path(sys.argv[0],run_name='__main__')",
                    str(SCRIPT), "--binary", sys.executable]
            env = {"HOME":d,"USERPROFILE":d}
            subprocess.check_output(call+["--apply"], env=env)
            rows = json.loads(subprocess.check_output(call+["--inventory"], env=env))
            self.assertEqual({r["name"]:r["status"] for r in rows},
                             {"Cursor":"Registered","Codex":"Registered"})
            codex = root/".codex/config.toml"
            self.assertEqual(codex.read_text().count("[mcp_servers.theguard]"), 1)
            subprocess.check_output(call+["--apply"], env=env)
            self.assertEqual(codex.read_text().count("[mcp_servers.theguard]"), 1)
            subprocess.check_output(call+["--apply","--remove"], env=env)
            self.assertEqual(codex.read_text(), "")
            # Without a TOML reader, anything that could clash is left as it is.
            for kept in ('mcp_servers = { other = { command = "x" } }\n', 'mcp_servers.other.command = "x"\n', '[mcp_servers.theguard]\ncommand = "mine"\n', '["mcp_servers"."theguard"]\ncommand = "mine"\n'):
                codex.write_text(kept)
                subprocess.check_output(call+["--apply"], env=env)
                self.assertEqual(codex.read_text(), kept)
                rows = json.loads(subprocess.check_output(call+["--inventory","--client","Codex"], env=env))
                self.assertEqual(rows[0]["status"], "Custom entry")
            codex.write_text('[mcp_servers.other]\ncommand = "x"')
            subprocess.check_output(call+["--apply"], env=env)
            try:
                import tomllib
            except ImportError:
                return
            self.assertEqual(set(tomllib.loads(codex.read_text())["mcp_servers"]), {"other", "theguard"})


class SkillTests(Isolated):
    """The skill reaches sessions that are already open. A person's own files are never touched."""
    def setUp(self):
        super().setUp()
        self.claude, self.shared = (self.home / f"{d}/skills/theguard/SKILL.md" for d in (".claude", ".agents"))

    def test_comes_with_the_connection_and_goes_with_the_last(self):
        self.profile(".claude.json", "{}")
        self.profile(".codex/config.toml", "")
        self.profile(".qwen/settings.json", "{}")
        self.invoke("--inventory")
        self.invoke()
        self.assertFalse(self.claude.exists() or self.shared.exists())
        self.invoke("--apply")
        self.assertIn(str(self.binary), self.claude.read_text())
        self.assertEqual(self.claude.read_text(), self.shared.read_text())
        rows = {r["name"]: r for r in json.loads(self.invoke("--inventory"))}
        self.assertEqual({r["skill"] for r in rows.values()}, {"Installed"})
        self.invoke("--apply", "--remove", "--client", "Codex")
        self.assertTrue(self.shared.exists(), "Qwen Code still reads it")
        self.invoke("--apply", "--remove", "--client", "Qwen Code")
        self.assertFalse(self.shared.parent.exists())
        self.assertTrue(self.claude.exists())
        self.invoke("--apply", "--remove")
        self.assertFalse(self.claude.parent.exists())

    def test_an_edited_skill_is_kept_and_an_old_one_replaced(self):
        self.profile(".claude.json", "{}")
        self.invoke("--apply")
        ours = self.claude.read_text()
        other = self.home / "Moved"
        other.touch(mode=0o700)
        self.profile(".claude.json", "{}")
        call = [sys.executable, "-I", "-B", str(SCRIPT), "--binary", str(other)]
        env = {"HOME": str(self.home), "USERPROFILE": str(self.home)}
        self.assertEqual(json.loads(subprocess.check_output(call + ["--inventory"], env=env))[0]["skill"], "Old")
        subprocess.check_output(call + ["--apply"], env=env)
        self.assertIn(str(other), self.claude.read_text())
        mine = ours.replace("Take a turn", "My turn")
        self.claude.write_text(mine)
        self.assertIn("Yours was kept", subprocess.check_output(call + ["--apply"], env=env, text=True))
        subprocess.check_output(call + ["--apply", "--remove"], env=env)
        self.assertEqual(self.claude.read_text(), mine)

    def test_a_linked_folder_is_left_alone(self):
        self.profile(".claude.json", "{}")
        real = self.home / "elsewhere"
        real.mkdir()
        (self.home / ".claude").mkdir()
        (self.home / ".claude/skills").symlink_to(real)
        self.assertIn("Yours was kept", self.invoke("--apply"))
        self.assertEqual(list(real.iterdir()), [])

    def test_a_tool_without_a_settings_file_gets_one(self):
        for d in (".cursor", ".codex", ".gemini", ".config/opencode"):
            (self.home / d).mkdir(parents=True)
        (self.home / ".config/opencode/opencode.jsonc").write_text("{}")
        rows = {r["name"]: r["status"] for r in json.loads(self.invoke("--inventory"))}
        self.assertEqual(rows, {"Codex": "Ready", "Cursor": "Ready"})
        self.assertFalse((self.home / ".cursor/mcp.json").exists())
        self.invoke("--apply")
        self.assertIn("theguard", (self.home / ".cursor/mcp.json").read_text())
        self.assertEqual(stat.S_IMODE((self.home / ".cursor/mcp.json").stat().st_mode), 0o600)
        self.assertFalse((self.home / ".gemini/settings.json").exists() or (self.home / ".config/opencode/opencode.json").exists())
