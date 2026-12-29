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


@unittest.skipUnless(sys.version_info >= (3, 11), "Registration requires Python 3.11")
class RegistrationTests(unittest.TestCase):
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
