import http.client
import json
import os
from pathlib import Path
import stat
import tempfile
import threading
import unittest
from unittest.mock import patch
import health as h
import otel

SECRET = "k" * 43


def event(name, body=None, **values):
    """One log record in the shape the real clients send."""
    kinds = {bool: "boolValue", int: "intValue", float: "doubleValue", str: "stringValue"}
    values = {"event.name": name, **{k.replace("__", "."): v for k, v in values.items()}}
    return {"body": {"stringValue": body} if body else None,
            "attributes": [{"key": k, "value": {kinds[type(v)]: v}} for k, v in values.items()]}


def claude(name, **values):
    return event(name, "claude_code." + name, session__id="s", **values)


def codex(name, **values):
    return event("codex." + name, conversation__id="c", model="gpt-test", **values)


def request(**values):
    return claude("api_request", **{**dict(model="claude-test", input_tokens=1000, output_tokens=50, cache_read_tokens=200,
        cache_creation_tokens=30, cost_usd=0.25, context_window_size=200000, query_source="repl_main_thread"), **values})


def answer(**values):
    return codex("sse_event", **{**dict(event__kind="response.completed", input_token_count="1000", output_token_count="50",
                                        cached_token_count="200"), **values})


def export(*records):
    return {"resourceLogs": [{"scopeLogs": [{"logRecords": list(records)}]}]}


class OtelTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = patch.object(h, "ROOT", Path(temp.name) / "health")
        root.start()
        self.addCleanup(root.stop)

    def row(self, *records):
        otel.receive(export(*records))
        rows = json.loads((h.ROOT / "health.json").read_text())
        self.assertEqual(len(rows), 1)
        return rows[0]

    def has(self, row, **want):
        self.assertEqual({k: row.get(k) for k in want}, want)

    def test_claude(self):
        row = self.row(claude("user_prompt"), claude("tool_decision", decision="accept"))
        self.has(row, state="tool", source="Claude")
        row = self.row(request(), claude("tool_result", success="true"), request())
        self.has(row, state="working", model="claude-test", used=1230, window=200000, cached=200,
                 tokens=2460, output=100, cost=0.5)

    def test_claude_side_requests_cost_but_are_not_the_context(self):
        row = self.row(request(), request(model="small", input_tokens=5, cache_read_tokens=0, cache_creation_tokens=0,
                                          query_source="generate_session_title", context_window_size=9))
        self.has(row, model="claude-test", used=1230, window=200000, tokens=1235, cost=0.5)

    def test_codex(self):
        row = self.row(codex("conversation_starts"), codex("user_prompt"), codex("tool_decision", decision="approved_for_session"))
        self.has(row, state="tool", source="Codex", model="gpt-test")
        row = self.row(codex("sse_event", event__kind="response.completed", duration_ms="0"), answer(),
                       codex("tool_result", success="true"), answer())
        self.has(row, state="working", used=1000, cached=200, tokens=2100, output=100, cost=None)
        self.has(self.row(codex("user_prompt"), codex("turn_cost", usage__estimated_usd="0.012500")), state="working", cost=0.0125)
        self.has(self.row(codex("turn_cost", usage__estimated_usd="0.5")), cost=0.5125)

    def test_trouble(self):
        self.has(self.row(claude("tool_result", success="false"), claude("api_error"), claude("tool_result", success="false")),
                 state="failure", failures=3)
        self.has(self.row(claude("tool_decision", decision="reject")), state="denied")
        self.has(self.row(request(), claude("compaction", success="true")), compactions=1, used=None, tokens=1230)

    def test_hooks_and_telemetry_count_a_session_once(self):
        def hook(name, **data):
            h.decode("Claude", dict(session_id="s", hook_event_name=name, **data))
        self.row(request())
        hook("SessionStart")
        hook("PostToolUseFailure")
        row = self.row(claude("tool_result", success="false"), request())
        self.has(row, state="failure", failures=1, tokens=2460, cost=0.5, model="claude-test")
        hook("Stop")
        self.has(self.row(request()), state="done", cost=0.75)
        h.decode("Claude", dict(session_id="s", context_window={"used_percentage": 40, "total_input_tokens": 7},
                                cost={"total_cost_usd": 2}))
        self.has(self.row(request()), state="done", percent=40, tokens=7, cost=2, output=200)

    def test_telemetry_leaves_the_process_and_its_time_alone(self):
        with patch.object(h.time, "time", return_value=1_000_000):
            h.decode("Claude", dict(session_id="s", hook_event_name="SessionStart"), 321)
        with patch.object(h.time, "time", return_value=1_000_500):
            self.has(self.row(request()), pid=321, pid_seen=1_000_000, seen=1_000_500)
            h.decode("Claude", dict(session_id="s", hook_event_name="Stop"))
        self.assertFalse({"pid", "pid_seen"} & set(json.loads((h.ROOT / "health.json").read_text())[0]))

    def test_nothing_private_is_kept(self):
        secret = "secret-filter"
        self.row(claude("user_prompt", prompt=secret, user__email=secret),
                 claude("assistant_response", response=secret),
                 claude("tool_result", success="true", tool_input=secret, tool_parameters=secret, error=secret),
                 claude("api_error", error=secret))
        otel.receive(export(codex("tool_result", success="true", arguments=secret, output=secret, user__account_id=secret),
                            codex("user_prompt", prompt=secret)))
        for file in h.ROOT.iterdir():
            self.assertNotIn(secret.encode(), file.read_bytes())

    def test_odd_records_are_skipped(self):
        row = self.row(None, {}, {"attributes": 3}, event("api_request", session__id="other"), event("codex.user_prompt"),
                       request(input_tokens="nan", cost_usd=-1, output_tokens="1e999"),
                       request(input_tokens=1.5, model=7))
        self.has(row, tokens=230 + 231, cost=0.25, model="claude-test")
        self.assertIsInstance(row["tokens"], int)

    def serve(self):
        server = otel.Receiver(0, SECRET)
        threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return server

    def post(self, server, body=b"{}", path=otel.PATH, method="POST", **headers):
        headers = {"x-theguard-key": SECRET, "Content-Type": "application/json", **{k.replace("_", "-"): v for k, v in headers.items()}}
        conn = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=5)
        try:
            conn.request(method, path, body, headers)
            return conn.getresponse().status
        finally:
            conn.close()

    def test_receiver(self):
        server = self.serve()
        self.assertEqual(server.server_address[0], "127.0.0.1", "it must never answer another computer")
        body = json.dumps(export(request())).encode()
        for wrong in ("", "wrong", SECRET + "x"):
            self.assertEqual(self.post(server, body, **{"x-theguard-key": wrong}), 401)
        self.assertFalse((h.ROOT / "health.json").exists(), "nothing is recorded without the key")
        self.assertEqual(self.post(server, body), 200)
        self.assertEqual(self.post(server, body, path="/v1/traces"), 404)
        self.assertEqual(self.post(server, body, Content_Type="application/x-protobuf"), 415)
        self.assertEqual(self.post(server, body, Content_Encoding="gzip"), 415)
        self.assertEqual(self.post(server, b"", Content_Length="-1"), 411)
        self.assertEqual(self.post(server, b"", Content_Length=str(otel.LIMIT + 1)), 413)
        for bad in (b"{", b"[]", b'{"resourceLogs":3}', b"[" * 100000):
            self.assertEqual(self.post(server, bad), 400)
        self.assertEqual(self.post(server, method="GET"), 501)
        self.has(json.loads((h.ROOT / "health.json").read_text())[0], cost=0.25)

    def test_key_and_settings(self):
        secret = otel.key()
        self.assertEqual(secret, otel.key(), "client settings keep working after a restart")
        if os.name != "nt":
            self.assertEqual(stat.S_IMODE((h.ROOT / "otel-key").stat().st_mode), 0o600)
        env = json.loads(otel.config("Claude", secret))["env"]
        self.assertEqual(env["OTEL_EXPORTER_OTLP_LOGS_HEADERS"], "x-theguard-key=" + secret)
        self.assertEqual(env["OTEL_EXPORTER_OTLP_LOGS_ENDPOINT"], "http://127.0.0.1:4318/v1/logs")
        text = otel.config("Codex", secret, 5000)
        self.assertIn('endpoint = "http://127.0.0.1:5000/v1/logs"', text)
        self.assertIn("log_user_prompt = false", text)
        self.assertIn(f'"x-theguard-key" = "{secret}"', text)
        (h.ROOT / "otel-key").write_text("")
        with self.assertRaises(ValueError):
            otel.key()


if __name__ == "__main__":
    unittest.main()
