import asyncio
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import health as h


class HealthTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = patch.object(h, "ROOT", Path(temp.name))
        root.start()
        self.addCleanup(root.stop)

    def rows(self):
        return json.loads((h.ROOT / "health.json").read_text())

    def test_private_and_separate(self):
        for sid in ("secret-filter-A", "secret-filter-B"):
            h.decode("Claude", dict(session_id=sid, hook_event_name="PreToolUse",
                                   tool_input="secret-filter-args", prompt="secret-filter-text"))
        self.assertEqual(len(self.rows()), 2)
        for file in h.ROOT.iterdir():
            self.assertNotIn(b"secret-filter", file.read_bytes())

    def test_a_plan_and_when_it_starts_again(self):
        now = int(h.time.time())
        line = dict(session_id="p", context_window={"used_percentage": 20}, rate_limits={
            "five_hour": {"used_percentage": 64.5, "resets_at": now + 900}, "seven_day": {"used_percentage": 31, "resets_at": now + 90000}})
        h.decode("Claude", line)
        plan = json.loads((h.ROOT / "budgets.json").read_text())
        self.assertEqual(sorted((r["minutes"], r["remaining"], r["reset"]) for r in plan), [(300, 35.5, now + 900), (10080, 69, now + 90000)])
        self.assertFalse([k for r in self.rows() for k in r if k.startswith(("quota", "week"))], "a plan belongs to the account, not to a session")
        for odd in (None, [], "x", {"five_hour": 5}, {"seven_day": {"used_percentage": "secret-filter"}}):
            h.decode("Claude", dict(session_id="odd", context_window={}, rate_limits=odd))
        for file in h.ROOT.iterdir():
            self.assertNotIn(b"secret-filter", file.read_bytes())

    def test_only_the_name_of_a_folder_is_kept(self):
        for place, name in (("/home/secret-filter/work/theguard/", "theguard"), ("C:\\secret-filter\\site", "site"),
                            (str(Path.home()), "Home folder")):
            h.decode("Claude", dict(session_id="f", hook_event_name="PreToolUse", cwd=place))
            self.assertEqual(self.rows()[0]["folder"], name)
        h.decode("Claude", dict(session_id="f", hook_event_name="SessionStart"))
        self.assertEqual(self.rows()[0]["folder"], "Home folder", "a new start in the same session still works there")
        h.decode("Claude", dict(session_id="f", hook_event_name="Stop", cwd="/secret-filter/x/cd-elsewhere", workspace={"project_dir": "/a/site"}))
        self.assertEqual(self.rows()[0]["folder"], "site", "the project, not where a command moved to")
        for file in h.ROOT.iterdir():
            self.assertNotIn(b"secret-filter", file.read_bytes())
        self.assertIsNone(h.folder(dict(cwd=5)))
        self.assertIsNone(h.folder(dict(cwd="/")))

    def test_the_client_is_found_above_its_shells(self):
        tree = {50: (40, ("sh", "bin", "sh")), 40: (30, ("node", "bin", "node")), 30: (20, ("2.1.0", "claude", "versions", "2.1.0")),
                20: (1, ("zsh", "bin", "zsh"))}
        self.assertEqual(h.harness("Claude", tree.get, 50), 30, "a launcher in between is not the client")
        self.assertEqual(h.harness("Codex", tree.get, 50), 40, "otherwise the first that is not a shell")
        self.assertIsNone(h.harness("Claude", {50: (1, ("-zsh",))}.get, 50), "a shell is never measured as the client")

    def test_a_real_parent_is_read(self):
        import os
        import sys
        if sys.platform not in ("linux", "darwin"):
            self.skipTest("Not read on this system")
        up, names = h.parent(os.getpid())
        self.assertEqual(up, os.getppid())
        self.assertIn("python", "/".join(names).lower())
        self.assertIsNone(h.parent(2**22 + 12345))

    def test_the_process_is_only_as_true_as_the_last_event(self):
        h.decode("Claude", dict(session_id="t", hook_event_name="Stop"), 321)
        self.assertEqual(self.rows()[0]["pid"], 321)
        h.decode("Claude", dict(session_id="t", hook_event_name="Stop"))
        self.assertNotIn("pid", self.rows()[0])
        for bad in (True, "9", -4, 1, 2**40):
            h.decode("Generic", dict(session_id="g", event="tool", pid=bad))
            self.assertFalse([r for r in self.rows() if "pid" in r], bad)
        h.decode("Generic", dict(session_id="g", event="tool", pid=77))
        self.assertEqual([r["pid"] for r in self.rows() if "pid" in r], [77])

    def test_a_hook_that_brings_the_window_is_still_that_hook(self):
        # Claude Code sends context_window with its hooks since 2.1.345, not only with the status line.
        window = dict(context_window={"context_window_size": 1000000})
        for name, state in (("UserPromptSubmit", "working"), ("PreToolUse", "tool"), ("PostToolUse", "working"),
                            ("PermissionRequest", "approval"), ("PostToolUseFailure", "failure"), ("Stop", "done")):
            h.decode("Claude", dict(session_id="w", hook_event_name=name, **window))
            row = self.rows()[0]
            self.assertEqual((row["state"], row["window"]), (state, 1000000), name)
        self.assertEqual(row["failures"], 0, "finishing clears them")
        with patch.object(h.time, "time", return_value=h.time.time() + 30):
            h.decode("Claude", dict(session_id="w", hook_event_name="Status", context_window={"context_window_size": 1000000, "used_percentage": 40}))
        after = self.rows()[0]
        self.assertEqual((after["state"], after["progress"], after["percent"]), ("done", row["progress"], 40), "the status line only adds its numbers")
        with patch.object(h.time, "time", return_value=h.time.time() + 60):
            h.decode("Claude", dict(session_id="w", hook_event_name="PostToolUse", **window))
        after = self.rows()[0]
        self.assertGreater(after["progress"], row["progress"])
        self.assertEqual(after["percent"], 40, "and a hook without a reading leaves the last one")

    def test_heartbeat_and_usage_do_not_reset_work(self):
        row = h.reduce_event({}, "tool", {}, 1)
        for i in range(3):
            h.reduce_event(row, "failure", {}, i+2)
        h.reduce_event(row, "heartbeat", {}, 100)
        self.assertEqual(row["failures"], 3)
        self.assertEqual(row["progress"], 1)
        h.reduce_event(row, "progress", {}, 111)
        self.assertEqual(row["failures"], 0)
        h.reduce_event(row, "approval", {}, 112)
        h.reduce_event(row, "usage", {"used": 900}, 120)
        h.reduce_event(row, "usage", {"used": 1000}, 150)
        self.assertEqual(row["growth"], 200)
        self.assertEqual(row["state"], "approval")
        self.assertEqual(row["since"], 112, "how long someone has been waited for")
        h.reduce_event(row, "compact", {}, 151)
        self.assertNotIn("used", row)
        self.assertEqual(row["compactions"], 1)

    def test_codex(self):
        h.decode("Codex", {"method": "thread/tokenUsage/updated", "params": {"threadId": "t",
            "tokenUsage": {"last": {"inputTokens": 123}, "total": {"totalTokens": 50000}, "modelContextWindow": 12000}}})
        self.assertEqual(self.rows()[0]["used"], 123)
        h.decode("Codex", {"method": "item/completed", "params": {"threadId": "t", "item": {"type": "contextCompaction"}}})
        self.assertNotIn("used", self.rows()[0])
        h.decode("Codex", dict(session_id="t", hook_event_name="PostModelRequest", status="failed"))
        self.assertEqual(self.rows()[0]["state"], "failure")

    def test_claude(self):
        h.decode("Claude", dict(session_id="t", context_window={"used_percentage": 81, "current_usage":
            {"input_tokens": 100, "cache_read_input_tokens": 600}, "context_window_size": 1000}))
        row = self.rows()[0]
        self.assertEqual((row["used"], row["percent"]), (700, 81))

    @patch("health.http.client.HTTPConnection")
    def test_models(self, http):
        r = http.return_value.getresponse.return_value
        r.status = 200
        r.read.return_value = b'{"models":[{"name":"tiny","size":4096,"size_vram":4096}]}'
        old = h.ollama(set())
        self.assertEqual(old, {"tiny"})
        r.read.return_value = b'{"models":[]}'
        h.ollama(old)
        self.assertEqual({x["state"] for x in self.rows()}, {"unloaded", "empty"})
        r.status = 500
        h.ollama(set())
        self.assertIn("unavailable", [x["state"] for x in self.rows()])
        r.status = 200
        r.read.return_value = b"llamacpp:requests_deferred 2\nllamacpp:predicted_tokens_seconds 23.3"
        h.llama()
        self.assertEqual(next(x for x in self.rows() if x["source"] == "llama.cpp")["queue"], 2)

    def test_amplifier(self):
        try:
            from amplifier_core import HookRegistry
        except ImportError:
            self.skipTest("Amplifier not installed")
        from types import SimpleNamespace
        async def run():
            hooks = HookRegistry()
            remove = await h.mount(SimpleNamespace(session_id="synthetic", hooks=hooks))
            await hooks.emit("approval:required", {})
            remove.flush()
            self.assertEqual(self.rows()[0]["state"], "approval")
            await hooks.emit("tool:post", {})
            remove.flush()
            self.assertEqual(self.rows()[0]["state"], "working")
            remove()
        asyncio.run(run())

    def test_amplifier_events(self):
        """The names and fields Amplifier's kernel, loop, providers and context manager actually send."""
        turn = set()
        self.assertEqual(h.amplifier("session:resume", {}, "s", turn)[0], "ready")
        self.assertEqual(h.amplifier("context:budget", {"context_window": 200000}, "s", turn), ("usage", {"window": 200000}))
        self.assertEqual(h.amplifier("llm:response", {"status": "ok", "usage": {"input_tokens": 9}}, "s", turn)[0], None,
                         "a model call outside a turn, like session naming, is not this context")
        h.amplifier("prompt:submit", {}, "s", turn)
        used = {"input_tokens": 1000, "cache_write_tokens": 500, "cache_read_tokens": 800}
        self.assertEqual(h.amplifier("llm:response", {"status": "ok", "usage": used}, "s", turn),
                         ("progress", {"used": 1500, "cached": 800}))
        self.assertEqual(h.amplifier("llm:response", {"status": "error"}, "s", turn)[0], None, "provider:error carries it")
        self.assertEqual(h.amplifier("context:compaction", {"before_tokens": 9, "after_tokens": 3}, "s", turn)[0], "compact")
        self.assertEqual(h.amplifier("orchestrator:complete", {"status": "error"}, "s", turn)[0], "failure")
        self.assertEqual(h.amplifier("orchestrator:complete", {"status": "success"}, "s", turn)[0], "done")
        self.assertNotIn("s", turn)
        h.amplifier("prompt:submit", {}, "s", turn)
        self.assertEqual(h.amplifier("provider:error", {}, "s", turn)[0], "failure")
        self.assertEqual(h.amplifier("orchestrator:complete", {"status": "error"}, "s", turn)[0], "done",
                         "a model failure that ended the turn is counted once")
        h.amplifier("prompt:submit", {}, "t", turn)
        self.assertEqual(h.amplifier("orchestrator:complete", {"status": "error"}, "t", turn)[0], "failure")

    def amplifier_hooks(self):
        try:
            from amplifier_core import HookRegistry
        except ImportError:
            self.skipTest("Amplifier not installed")
        from types import SimpleNamespace
        hooks = HookRegistry()
        return hooks, SimpleNamespace(session_id="synthetic", hooks=hooks)

    def test_amplifier_session(self):
        hooks, coordinator = self.amplifier_hooks()
        async def run():
            remove = await h.mount(coordinator)
            async def send(event, data, **want):
                await hooks.emit(event, data)
                getattr(remove, "flush", lambda: None)()
                row = self.rows()[0]
                self.assertEqual({k: row.get(k) for k in want}, want, event)
            await send("session:resume", {}, state="ready")
            await send("prompt:submit", {"prompt": "x"}, state="working")
            await send("context:budget", {"source": "provider_model_info", "context_window": 200000}, window=200000)
            await send("llm:response", {"status": "ok", "usage": {"input_tokens": 1000, "cache_write_tokens": 500}},
                       state="working", used=1500)
            await send("context:compaction", {"before_tokens": 9000, "after_tokens": 3000}, compactions=1, used=None)
            await send("orchestrator:complete", {"status": "success"}, state="done")
            await send("llm:response", {"status": "ok", "usage": {"input_tokens": 40}}, state="done", used=None)
            remove()
        asyncio.run(run())

    def test_amplifier_never_waits_on_the_disk(self):
        hooks, coordinator = self.amplifier_hooks()
        import threading
        import time
        written = []
        def slow(source, sid, event, metrics, model=None, pid=None):
            time.sleep(0.5)
            written.append(event)
        async def run():
            with patch.object(h, "record", slow):
                remove = await h.mount(coordinator)
                start = time.monotonic()
                for event in ("prompt:submit", "tool:pre", "tool:post", "orchestrator:complete"):
                    await hooks.emit(event, {})
                self.assertLess(time.monotonic() - start, 0.25, "the turn waited on a write")
                self.assertLess(len(written), 4)
                remove()
                self.assertEqual(written, ["working", "tool", "progress", "done"], "removing it writes what was queued, in order")
                await hooks.emit("tool:pre", {})
                await asyncio.sleep(0.05)
                self.assertEqual(len(written), 4, "nothing is heard after it is removed")
            self.assertFalse([t for t in threading.enumerate() if t.name.startswith("theguard-health")], "the writer stopped")
        asyncio.run(run())

    def test_amplifier_can_load_this_folder(self):
        """Amplifier loads a module from a folder only if it holds a package named for it. No Amplifier is needed to check that."""
        import importlib
        import inspect
        import re
        import sys
        here = Path(__file__).resolve().parent
        package = here / "amplifier_module_hooks_theguard"
        self.assertTrue((package / "__init__.py").is_file(), "a bundle's source: file://.../integrations finds no package")
        point = re.search(r'^hooks-theguard = "(.*)"$', (here / "pyproject.toml").read_text(), re.M)
        self.assertEqual(point and point[1], "amplifier_module_hooks_theguard:mount")
        sys.path.insert(0, str(here))
        self.addCleanup(sys.path.remove, str(here))
        m = importlib.import_module("amplifier_module_hooks_theguard")
        self.assertTrue(inspect.iscoroutinefunction(m.mount))
        self.assertGreaterEqual(len(inspect.signature(m.mount).parameters), 2)
        self.assertEqual(m.__amplifier_module_type__, "hook")
        self.assertNotIn("health", m.health.__name__.split("."), "the work is loaded under a private name")

    def test_amplifier_loader_mounts_it(self):
        """Through Amplifier's own loader, from the folder a bundle names, as a person would set it up."""
        try:
            from amplifier_core import HookRegistry
            from amplifier_core.loader import ModuleLoader
        except ImportError:
            self.skipTest("Amplifier not installed")
        import sys
        from types import SimpleNamespace
        here = Path(__file__).resolve().parent
        class Source:
            def resolve(self):
                return here
        class Resolver:
            def resolve(self, module_id, source_hint=None, profile_hint=None):
                self.asked = (module_id, source_hint)
                return Source()
        resolver = Resolver()
        coordinator = SimpleNamespace(session_id="synthetic", hooks=HookRegistry(),
                                      get=lambda name: resolver if name == "module-source-resolver" else None)
        async def run():
            loader = ModuleLoader(coordinator=coordinator)
            self.addCleanup(loader.cleanup if hasattr(loader, "cleanup") else (lambda: None))
            mount = await loader.load("hooks-theguard", {}, source_hint="file://" + str(here), coordinator=coordinator)
            patch.object(sys.modules["amplifier_module_hooks_theguard"].health, "ROOT", h.ROOT).start()
            remove = await mount(coordinator)
            await coordinator.hooks.emit("approval:required", {})
            await asyncio.to_thread(remove.flush)
            self.assertEqual(self.rows()[0]["state"], "approval")
            remove()
            await coordinator.hooks.emit("tool:post", {})
            self.assertEqual(self.rows()[0]["state"], "approval", "nothing is heard after it is removed")
        self.addCleanup(patch.stopall)
        asyncio.run(run())
        self.assertEqual(resolver.asked[0], "hooks-theguard")
