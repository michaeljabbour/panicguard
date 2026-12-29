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
            self.assertEqual(self.rows()[0]["state"], "approval")
            await hooks.emit("tool:post", {})
            self.assertEqual(self.rows()[0]["state"], "working")
            remove()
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
            self.assertEqual(self.rows()[0]["state"], "approval")
            remove()
            await coordinator.hooks.emit("tool:post", {})
            self.assertEqual(self.rows()[0]["state"], "approval", "nothing is heard after it is removed")
        self.addCleanup(patch.stopall)
        asyncio.run(run())
        self.assertEqual(resolver.asked[0], "hooks-theguard")
