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
