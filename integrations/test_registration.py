"""Run the same isolated helper as the app. Never touch real client profiles."""
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import time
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
            # What a person or Codex added to our table, or under it, is never left behind for the table above.
            entry = "\n[mcp_servers.theguard]\ncommand = " + json.dumps(sys.executable) + '\nargs = ["--mcp-resources"]\n'
            for more, status in (("enabled = false\n", "Disabled"), ('env_vars = ["X"]\n', "Registered"),
                                 ('\n[mcp_servers.theguard.tools.claim]\napproval_mode = "approve"\n', "Registered")):
                kept = "[features]\na = true\n" + entry + more
                codex.write_text(kept)
                row, = json.loads(subprocess.check_output(call+["--inventory","--client","Codex"], env=env))
                self.assertEqual(row["status"], status)
                self.assertFalse(row.get("managed"))
                subprocess.check_output(call+["--apply","--remove"], env=env)
                self.assertEqual(codex.read_text(), kept)
            codex.write_text(kept.replace(json.dumps(sys.executable), '"/old/theguard"'))
            self.assertIn(b"until that is put right: Codex.", subprocess.run(call+["--repair"], env=env, stdout=subprocess.PIPE).stdout)
            self.assertEqual(codex.read_text(), kept)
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


class RepairTests(Isolated):
    """One check of every connection. It puts right what TheGuard wrote, leaves what a person decided, and never says more than it saw."""
    SERVER = "#!" + sys.executable + """
import json, sys
if sys.argv[1:] == ["--turns"]:
    print(json.dumps(TURNS))
    sys.exit("status" in TURNS)
assert sys.argv[1:] == ["--mcp-resources"]
for line in sys.stdin:
    m = json.loads(line)
    if "id" in m:
        print(json.dumps({"id": m["id"], "result": {"tools": [{"name": n} for n in TOOLS]} if m["method"] == "tools/list" else {}}))
"""
    ALL = "claim", "renew", "release"
    WELL = "TheGuard is running and answered a test request."

    def setUp(self):
        super().setUp()
        self.server(*self.ALL)

    def server(self, *tools, turns={"turns": []}):
        # A name with a space can't stand in a script's first line everywhere, but it can be the script.
        self.binary.write_text(self.SERVER.replace("TOOLS", repr(list(tools))).replace("TURNS", repr(turns)))
        self.binary.chmod(0o700)

    def check(self):
        """(whether it ends well, its lines)"""
        run = subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), "--binary", str(self.binary), "--repair"], stdout=subprocess.PIPE, text=True,
                             env={"HOME": str(self.home), "USERPROFILE": str(self.home), "THEGUARD_FOLDER": str(self.home / "records"), "PATH": str(self.home / "tools")})
        self.assertIn(run.returncode, (0, 1))
        return run.returncode == 0, run.stdout.splitlines()

    def install(self, command):
        self.profile("tools/" + command, "#!/bin/sh\n").chmod(0o700)

    def connects(self, name, program=None, at=None):
        self.profile(f"records/seen/{name}.json", json.dumps({"at": at or int(time.time()), "program": str(program or self.binary)}))

    def connected(self):
        """Claude Code, set up, installed and seen: the one state in which anything may be called connected."""
        self.profile(".claude.json", "{}")
        self.invoke("--apply")
        self.install("claude")
        self.connects("Claude Code")
        well, said = self.check()
        self.assertTrue(well)
        self.assertRegex(said[1], r"^Last connected: Claude Code \(today at \d\d:\d\d\)\.$")
        self.assertEqual([said[0], len(said)], [self.WELL, 2])

    def nothing_good(self, said):
        """No line may sound as if all were well."""
        for word in ("Connected", "Last connected", "Working", self.WELL, "Repaired"):
            self.assertFalse([x for x in said if x.startswith(word)], said)

    def test_every_state_at_once(self):
        gone = {"command": "/old/TheGuard.app/Contents/MacOS/TheGuard", "args": ["--mcp"], "env": {"KEEP": "1"}}
        claude = self.profile(".claude.json", json.dumps({"theme": "dark", "mcpServers": {"theguard": gone, "other": {"command": "x"}}}))
        codex = self.profile(".codex/config.toml", '# mine\n[mcp_servers.theguard]\ncommand = "/old/theguard"\nargs = ["--mcp-resources"]\n\n[mcp_servers.theguard.tools.claim]\napproval_mode = "approve"\n\n[other]\na = 1\n')
        opencode = self.profile(".config/opencode/opencode.json", json.dumps({"mcp": {"theguard": {"type": "local", "command": ["/old/theguard", "--mcp-resources"]}}}))
        still = [self.profile(".cursor/mcp.json", "{}"),
                 self.profile(".copilot/mcp-config.json", json.dumps({"mcpServers": {"theguard": {**gone, "disabled": True}}})),
                 self.profile(".amplifier/mcp.json", json.dumps({"mcpServers": {"theguard": {"command": "/my/wrapper", "args": ["--mcp"]}}})),
                 self.profile(".qwen/settings.json", "{")]
        before = [f.read_bytes() for f in still]
        for name in ("claude", "codex", "opencode"):
            self.install(name)
        self.connects("Codex")
        well, said = self.check()
        self.assertFalse(well, "a file that can't be read needs somebody")
        self.assertEqual(said[:-1], [self.WELL, "Repaired: Claude Code, Codex, OpenCode.", "Not connected: Cursor.", "Turned off in the app: Copilot CLI.",
                                     "Set up by hand, so left alone: Amplifier.", "Settings can\u2019t be read or changed: Qwen Code."])
        self.assertIn("Reopen those tools", said[-1])
        self.assertEqual(before, [f.read_bytes() for f in still])
        doc = json.loads(claude.read_text())
        self.assertEqual(doc, {"theme": "dark", "mcpServers": {"theguard": {**gone, "command": str(self.binary)}, "other": {"command": "x"}}})
        self.assertEqual(codex.read_text(), '# mine\n[mcp_servers.theguard]\ncommand = ' + json.dumps(str(self.binary)) + '\nargs = ["--mcp-resources"]\n\n[mcp_servers.theguard.tools.claim]\napproval_mode = "approve"\n\n[other]\na = 1\n')
        self.assertEqual(json.loads(opencode.read_text())["mcp"]["theguard"]["command"], [str(self.binary), "--mcp-resources"])
        for d in (".claude", ".agents"):
            self.assertIn(str(self.binary), (self.home / d / "skills/theguard/SKILL.md").read_text())
        files = [claude, codex, opencode]
        nodes = [f.stat().st_ino for f in files]
        self.assertIn("Set up, but not seen connecting yet: Claude Code, Codex, OpenCode.", self.check()[1], "what was seen before the repair counts no more")
        self.assertEqual(nodes, [f.stat().st_ino for f in files], "a second check writes nothing")

    def test_a_connection_from_before_the_skill(self):
        self.profile(".claude.json", "{}")
        self.profile(".qwen/settings.json", "{}")
        self.profile(".codex/config.toml", "")
        self.invoke("--apply")
        for d in (".claude", ".agents"):
            (self.home / d / "skills/theguard/SKILL.md").unlink()
        self.assertIn("Repaired: Claude Code, Codex, Qwen Code.", self.check()[1])
        mine = self.home / ".claude/skills/theguard/SKILL.md"
        mine.write_text("mine")
        self.assertIn("Your own skill was kept: Claude Code.", self.check()[1])
        self.assertEqual(mine.read_text(), "mine")

    def test_a_server_that_breaks(self):
        self.connected()
        for broken in ("", "#!" + sys.executable + "\nimport sys\nsys.exit(3)\n", "#!" + sys.executable + "\nprint('hello')\n"):
            self.binary.write_text(broken)
            well, said = self.check()
            self.assertFalse(well)
            self.nothing_good(said)
            self.assertIn("didn\u2019t answer", said[0])
            self.assertEqual(said[1], "Set up, but can\u2019t take turns until that is put right: Claude Code.")
        self.assertNotEqual(subprocess.run([sys.executable, "-I", str(SCRIPT), "--binary", str(self.binary), "--repair", "--apply"], stderr=subprocess.DEVNULL).returncode, 0)

    def test_sharing_off_tools_missing_or_not_running(self):
        self.connected()
        for tools, turns, words in (((), {"turns": []}, "Sharing is off"), (self.ALL, {"status": "off"}, "Sharing is off"), (("claim",), {"turns": []}, "tools are missing"),
                                    (self.ALL, {"status": "not_running"}, "isn\u2019t running"), (self.ALL, {"status": "no_answer"}, "didn\u2019t answer")):
            with self.subTest(words=words, tools=tools):
                self.server(*tools, turns=turns)
                well, said = self.check()
                self.assertFalse(well)
                self.nothing_good(said)
                self.assertIn(words, said[0])

    def test_settings_without_the_app(self):
        self.profile(".amplifier/mcp.json", "{}")
        self.invoke("--apply")
        said = self.check()[1]
        self.assertFalse([x for x in said if "onnected: " in x and not x.startswith("Not")])
        self.assertIn("Set up, but the app wasn\u2019t found: Amplifier.", said)
        self.install("amplifier")
        self.assertIn("Set up, but not seen connecting yet: Amplifier.", self.check()[1])

    def test_only_proof_of_this_copy_counts(self):
        self.connected()
        proof = self.home / "records/seen/Claude Code.json"
        for note in (json.dumps({"at": int(time.time()), "program": "/other/TheGuard"}), json.dumps({"at": int(time.time()) + 9999, "program": str(self.binary)}), "", "{", "[]", '{"at": "x", "program": 1}'):
            proof.write_text(note)
            self.assertIn("Set up, but not seen connecting yet: Claude Code.", self.check()[1], note)
        self.connects("Claude Code", at=86400 * 365)
        self.assertRegex(self.check()[1][1], r"^Last connected: Claude Code \((31 Dec 1970|1 Jan 1971) at ")

    @unittest.skipIf(os.name == "nt" or hasattr(os, "geteuid") and os.geteuid() == 0, "Root can write anywhere")
    def test_a_skills_folder_that_is_locked(self):
        self.locked(lambda folder: folder.chmod(0o500), lambda folder: folder.chmod(0o700))

    def test_a_skills_folder_that_is_a_file(self):
        def block(folder):
            folder.rmdir()
            folder.write_text("")
        self.locked(block, lambda folder: None)

    def locked(self, block, free):
        self.connected()
        skills = self.home / ".claude/skills"
        (skills / "theguard/SKILL.md").unlink()
        (skills / "theguard").rmdir()
        block(skills)
        self.addCleanup(free, skills)
        well, said = self.check()
        self.assertFalse(well)
        self.assertEqual(said, [self.WELL, "The skill can\u2019t be written: Claude Code."])

    def test_turned_off_for_one_project(self):
        self.connected()
        f = self.home / ".claude.json"
        f.write_text(json.dumps({**json.loads(f.read_text()), "projects": {"/secret/place": {"disabledMcpServers": ["theguard"]}, "/b": {}, "/c": 1}}))
        said = self.check()[1]
        self.assertRegex(said[1], r"^Last connected: Claude Code \(today at \d\d:\d\d; off in some projects\)\.$")
        self.assertEqual(len(said), 2)
        self.assertNotIn("secret", "".join(said))

    def test_an_app_that_was_removed_since(self):
        self.connected()
        (self.home / "tools/claude").unlink()
        self.assertRegex(self.check()[1][1], r"^Set up, but the app wasn\u2019t found: Claude Code \(last connected today at \d\d:\d\d\)\.$")

    def test_a_later_rule_that_allows_it_counts(self):
        self.profile(".config/opencode/opencode.json", "{}")
        self.invoke("--apply", "--client", "OpenCode")
        self.install("opencode")
        self.connects("OpenCode")
        f = self.home / ".config/opencode/opencode.json"
        self.profile(".config/opencode/opencode.json", json.dumps({**json.loads(f.read_text()), "tools": {"*": False}, "permission": {"theguard_*": "allow"}}))
        self.assertTrue([x for x in self.check()[1] if x.startswith("Last connected: OpenCode")])

    def test_blocked_by_the_tools_own_settings(self):
        """The entry is right and the tool was seen, but it no longer hands the tools to its agents."""
        def json_edit(rel, change):
            f = self.home / rel
            doc = json.loads(f.read_text()) if f.exists() else {}
            change(doc)
            self.profile(rel, json.dumps(doc))
        cases = [("Claude Code", ".claude.json", "claude", ".claude/settings.json", lambda d: d.update(permissions={"deny": ["Bash", "mcp__theguard"]})),
                 ("Claude Code", ".claude.json", "claude", ".claude/settings.json", lambda d: d.update(deniedMcpServers=[{"serverName": "theguard"}])),
                 ("Gemini CLI", ".gemini/settings.json", "gemini", None, lambda d: d.update(mcp={"excluded": ["theguard"]})),
                 ("Gemini CLI", ".gemini/settings.json", "gemini", None, lambda d: d.update(mcp={"allowed": ["other"]})),
                 ("Qwen Code", ".qwen/settings.json", "qwen", None, lambda d: d["mcpServers"]["theguard"].update(excludeTools=["claim"])),
                 ("OpenCode", ".config/opencode/opencode.json", "opencode", None, lambda d: d.update(tools={"theguard*": False})),
                 ("OpenCode", ".config/opencode/opencode.json", "opencode", None, lambda d: d.update(tools={"*": False})),
                 ("OpenCode", ".config/opencode/opencode.json", "opencode", None, lambda d: d.update(permission={"*": "deny"})),
                 ("OpenCode", ".config/opencode/opencode.json", "opencode", None, lambda d: d.update(permission="deny")),
                 ("OpenCode", ".config/opencode/opencode.json", "opencode", None, lambda d: d.update(permission={"theguard_*": "allow", "*_renew": "deny"})),
                 ("Copilot CLI", ".copilot/mcp-config.json", "copilot", None, lambda d: d["mcpServers"]["theguard"].update(tools=["claim"])),
                 ("Copilot CLI", ".copilot/mcp-config.json", "copilot", None, lambda d: d["mcpServers"]["theguard"].update(tools=[]))]
        for name, profile, command, edited, change in cases:
            with self.subTest(name=name):
                self.profile(profile, "{}")
                self.invoke("--apply", "--client", name)
                self.install(command)
                self.connects(name)
                self.assertTrue([x for x in self.check()[1] if x.startswith("Last connected: ") and name in x])
                json_edit(edited or profile, change)
                self.assertIn(f"Turned off in the app: {name}.", self.check()[1])
                row, = json.loads(self.invoke("--inventory", "--client", name))
                self.assertEqual(row["status"], "Disabled")
                json_edit(edited or profile, lambda d: d.clear())
                (self.home / profile).unlink()

    def test_removing_forgets_what_was_seen(self):
        self.connected()
        env = {"HOME": str(self.home), "USERPROFILE": str(self.home), "THEGUARD_FOLDER": str(self.home / "records")}
        subprocess.check_output([sys.executable, "-I", "-B", str(SCRIPT), "--binary", str(self.binary), "--apply", "--remove"], env=env)
        self.assertFalse((self.home / "records/seen/Claude Code.json").exists())

    def test_no_tool_at_all(self):
        self.assertEqual(self.check(), (True, [self.WELL, "No supported tool was found. Open one once, then check again."]))

    def test_an_unusual_codex_section_is_left_alone(self):
        for kept in ('[mcp_servers.theguard]\ncommand = "/my/wrapper"\nargs = ["--mcp"]\n', 'mcp_servers = { theguard = { command = "/old/theguard", args = ["--mcp"] } }\n',
                     '[mcp_servers.theguard]\ncommand = "/old/theguard"\nargs = ["--mcp", "--more"]\n'):
            f = self.profile(".codex/config.toml", kept)
            self.assertIn("Set up by hand, so left alone: Codex.", self.check()[1])
            self.assertEqual(f.read_text(), kept)
