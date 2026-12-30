"""Local OpenTelemetry receiver. Runs only while you run it, and answers only this computer.

It reads a short list of fields from Claude Code and Codex log events and discards the rest, including any prompt,
reply, command, path, account or tool output a client sends. See docs/HEALTH.md.
"""
import argparse
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import math
import os
import secrets
import sqlite3
import sys
import threading

sys.dont_write_bytecode = True  # Inside the Mac app, a cache file would break its signature.
import health

HOST, PORT, PATH = "127.0.0.1", 4318, "/v1/logs"
HEADER = "x-theguard-key"
LIMIT = 8 << 20


def key():
    """The secret senders must show. Made once, readable only by you."""
    health.ROOT.mkdir(mode=0o700, exist_ok=True)
    file = health.ROOT / "otel-key"
    try:
        with os.fdopen(os.open(file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
            f.write(secrets.token_urlsafe(32))
    except FileExistsError:
        pass
    text = file.read_text().strip()
    if len(text) < 32:
        raise ValueError(f"{file} is damaged. Delete it, start again and update your clients")
    return text


def config(client, secret, port=PORT):
    url = f"http://{HOST}:{port}{PATH}"
    if client == "Claude":
        return json.dumps({"env": {
            "CLAUDE_CODE_ENABLE_TELEMETRY": "1", "OTEL_LOGS_EXPORTER": "otlp",
            "OTEL_EXPORTER_OTLP_LOGS_PROTOCOL": "http/json", "OTEL_EXPORTER_OTLP_LOGS_ENDPOINT": url,
            "OTEL_EXPORTER_OTLP_LOGS_HEADERS": f"{HEADER}={secret}"}}, indent=2)
    return ('[otel]\nlog_user_prompt = false\n\n[otel.exporter.otlp-http]\n'
            f'endpoint = "{url}"\nprotocol = "json"\nheaders = {{ "{HEADER}" = "{secret}" }}')


def fields(record):
    """The plain values of one log record. Lists and nested values are never needed."""
    out = {}
    for item in record.get("attributes") or []:
        value = item.get("value") or {}
        for kind in ("stringValue", "intValue", "doubleValue", "boolValue"):
            if kind in value:
                out[item.get("key")] = value[kind]
    return out


def amount(value):
    """Clients send numbers as numbers or as text."""
    try:
        value = float(value)
    except (TypeError, ValueError, OverflowError):
        return None
    if not math.isfinite(value) or not health.number(value):
        return None
    return int(value) if value.is_integer() else value


def total(*values):
    """A token count. Whole numbers only: the Mac app reads them as such."""
    known = [int(v) for v in values if v is not None]
    return sum(known) if known else None


def count(value):
    return total(amount(value))


def claude(name, f):
    if name == "api_request":
        fresh, read, write = (count(f.get(k)) for k in ("input_tokens", "cache_read_tokens", "cache_creation_tokens"))
        used = total(fresh, read, write)
        add = {"tokens": used, "output": count(f.get("output_tokens")), "cost": amount(f.get("cost_usd"))}
        # Titles, summaries and subagents cost money too, but they aren't this conversation's context.
        source = str(f.get("query_source", ""))
        if source != "sdk" and not source.startswith("repl_main_thread"):
            return "usage", {}, add, None
        event = "usage" if f.get("request_status") in ("cancelled", "failed") else "progress"
        return event, {"used": used, "cached": read, "window": count(f.get("context_window_size"))}, add, f.get("model")
    ok = str(f.get("success")).lower() == "true"
    event = {"user_prompt": "working", "api_error": "failure",
             "tool_decision": "tool" if f.get("decision") == "accept" else "denied",
             "tool_result": "progress" if ok else "failure",
             "compaction": "compact" if ok else None}.get(name)
    return event, {}, {}, None


def codex(name, f):
    event, metrics, add = None, {}, {}
    if name == "sse_event" and f.get("event.kind") == "response.completed":
        if "error.message" in f:
            event = "failure"
        elif "input_token_count" in f:
            # Codex counts cached input inside its input.
            used, out = count(f.get("input_token_count")), count(f.get("output_token_count"))
            event, metrics = "progress", {"used": used, "cached": count(f.get("cached_token_count"))}
            add = {"tokens": total(used, out), "output": out}
    elif name == "turn_cost":
        # Codex looks this up minutes after the turn, so it says nothing about what is happening now.
        event, add = "usage", {"cost": amount(f.get("usage.estimated_usd"))}
    elif name == "tool_decision":
        event = "tool" if str(f.get("decision")).startswith("approved") else "denied"
    elif name == "tool_result":
        event = "progress" if str(f.get("success")).lower() == "true" else "failure"
    else:
        event = {"conversation_starts": "ready", "user_prompt": "working"}.get(name)
    return event, metrics, add, f.get("model")


def receive(payload):
    """Record what one export says. Anything unfamiliar is skipped."""
    for resource in payload.get("resourceLogs") or []:
        for scope in resource.get("scopeLogs") or []:
            for record in scope.get("logRecords") or []:
                try:
                    f = fields(record)
                    name, body = str(f.get("event.name", "")), record.get("body")
                    body = str(body.get("stringValue", "")) if isinstance(body, dict) else ""
                    if name.startswith("codex."):
                        source, sid = "Codex", f.get("conversation.id")
                        event, metrics, add, model = codex(name[6:], f)
                    elif body == "claude_code." + name:
                        source, sid = "Claude", f.get("session.id")
                        event, metrics, add, model = claude(name, f)
                    else:
                        continue
                    if event and isinstance(sid, str) and sid:
                        health.record(source, sid, event, metrics, model if isinstance(model, str) else None, add=add)
                except (AttributeError, TypeError, ValueError, OSError, sqlite3.Error):
                    continue


class Handler(BaseHTTPRequestHandler):
    timeout = 10
    server_version, sys_version = "TheGuard", ""

    def log_message(self, *args):
        pass

    def answer(self, status, body=b""):
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        # The key comes first, so a web page or another account on this computer learns and stores nothing.
        given = self.headers.get(HEADER, "").encode("latin-1", "replace")
        if not hmac.compare_digest(given, self.server.secret):
            return self.answer(401)
        if self.path != PATH:
            return self.answer(404)
        if (self.headers.get_content_type() != "application/json"
                or self.headers.get("Content-Encoding", "identity") != "identity"):
            return self.answer(415)
        size = self.headers.get("Content-Length", "")
        if not (size.isascii() and size.isdigit()):
            return self.answer(411)
        if int(size) > LIMIT:
            return self.answer(413)
        try:
            payload = json.loads(self.rfile.read(int(size)))
            with self.server.turn:
                receive(payload)
        except (ValueError, AttributeError, TypeError, RecursionError):
            return self.answer(400)
        self.answer(200, b"{}")


class Receiver(ThreadingHTTPServer):
    daemon_threads = True
    # On Windows, reuse would let another program take the port while this one has it.
    allow_reuse_address = os.name != "nt"

    def __init__(self, port, secret):
        self.secret, self.turn = secret.encode(), threading.Lock()
        super().__init__((HOST, port), Handler)

    def handle_error(self, request, client_address):
        pass  # A client that hangs up is not worth a traceback.


def main():
    parser = argparse.ArgumentParser(description="Receive OpenTelemetry events from Claude Code and Codex on this computer.")
    parser.add_argument("--config", choices=("Claude", "Codex"), help="print the settings for a client, and stop")
    parser.add_argument("--port", type=int, default=PORT)
    args = parser.parse_args()
    try:
        secret = key()
        if args.config:
            return print(config(args.config, secret, args.port))
        server = Receiver(args.port, secret)
    except (OSError, OverflowError, ValueError) as error:
        sys.exit(f"Couldn't start: {error}")
    print(f"Listening on {HOST}:{server.server_port}, for this computer only. Press Control-C to stop.", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
