"""Real coding agents take turns through TheGuard: those installed here of the six below, in an invented home.

    python3 scripts/check-clients.py <theguard> [--bin <folder with the clients>]...

The clients are real, and so is TheGuard. Only the model is not: a small server on this computer answers as each provider would, and asks
for the next tool. So this needs no account, spends nothing, and shows what the client does rather than what a model decides.
It breaks every connection and has it repaired, then checks that a client finds TheGuard, that it is called connected only once it was, that the client's own approval still decides, and that two clients wait for each other.
"""
import argparse, http.server, json, os, shutil, subprocess, sys, tempfile, threading, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NAMES = {"Claude Code": "claude", "Codex": "codex", "Gemini CLI": "gemini", "Qwen Code": "qwen", "OpenCode": "opencode", "Copilot CLI": "copilot"}
HOLD = 2        # seconds the first one works
MODELS = {"Qwen Code": "for-qwen", "OpenCode": "for-opencode", "Copilot CLI": "for-copilot"}   # so the server knows who asks
log, lock = [], threading.Lock()
skilled = set()     # who was told of the skill
SKILL = "/theguard/SKILL.md", "Ask for a turn before heavy local work"     # Codex names the file, and drops descriptions when its model is small


def plan(who, tools, results):
    """What a careful model would do next: a tool and its arguments, or the last words."""
    if "claim" not in tools: return None, "No tool called claim."
    if not results: return "claim", {"mb": 50, "minutes": 1, "uses": ["simulator"], "why": f"{who} is testing"}
    text = results[-1]
    # Clients put their own words around an answer, so take the object out of them.
    try: r = json.loads(text[text.index('{"'):text.rindex("}") + 1])
    except ValueError: return None, "Refused. " + text[:200]
    a, first = r.get("answer"), not any('"answer":"go"' in x for x in results[:-1])
    with lock: log.append((time.monotonic(), who, a, r))
    if a == "wait": time.sleep(1); return "renew", {"claim": r["claim"]}
    if a == "go" and first: time.sleep(HOLD); return "release", {"claim": r["claim"], "outcome": "succeeded"}
    return None, f"Finished with {a}."


def flat(c):
    return c if isinstance(c, str) else "".join(flat(x.get("text") or x.get("content") or "") for x in c or [])


class Model(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def send(self, body, kind="application/json"):
        b = body.encode(); self.send_response(200); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self): self.send('{"data":[],"models":[]}')
    def do_HEAD(self): self.send("")
    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0)); q = json.loads(raw or b"{}"); path = self.path.split("?")[0]
        if any(x in raw.decode() for x in SKILL):
            with lock: skilled.add("Claude Code" if path.endswith("/messages") else "Codex" if path.endswith("/responses") else "Gemini CLI" if "enerateContent" in path else next((k for k, v in MODELS.items() if v == str(q.get("model")).split("/")[-1]), "?"))
        if trace:
            with lock: trace.write(json.dumps({"path": self.path, "body": q}) + "\n"); trace.flush()
        if path.endswith("/messages") and q.get("tools") is None: self.claude({**q, "tools": []})
        elif path.endswith("/messages"): self.claude(q)
        elif path.endswith("/responses"): self.codex(q)
        elif path.endswith("/chat/completions"): self.chat(q)
        elif "enerateContent" in path: self.gemini(q, "stream" in path)
        else: self.send('{"input_tokens":1,"totalTokens":1}')
    def events(self, all): self.send("".join(f"event: {e['type']}\ndata: {json.dumps(e)}\n\n" for e in all), "text/event-stream")

    def claude(self, q):
        names = {t["name"].rsplit("__", 1)[-1]: t["name"] for t in q.get("tools", []) if "theguard" in t["name"]}
        results = [flat(b.get("content")) for m in q["messages"] if isinstance(m["content"], list) for b in m["content"] if b.get("type") == "tool_result"]
        # Claude Code may name TheGuard's tools and hand them over only when asked.
        if "claim" not in names and not results and "mcp__theguard__claim" in json.dumps(q) and any(t["name"] == "ToolSearch" for t in q.get("tools", [])):
            names["find"] = "ToolSearch"; tool, say = "find", {"query": "select:" + ",".join("mcp__theguard__" + x for x in ("claim", "renew", "release"))}
        else: tool, say = plan("Claude Code", names, [x for x in results if x])
        block, delta = ({"type": "tool_use", "id": f"toolu_{time.time_ns()}", "name": names[tool], "input": {}}, {"type": "input_json_delta", "partial_json": json.dumps(say)}) if tool else ({"type": "text", "text": ""}, {"type": "text_delta", "text": say})
        stop = "tool_use" if tool else "end_turn"; m = {"id": f"msg_{time.time_ns()}", "type": "message", "role": "assistant", "model": q.get("model"), "content": [], "stop_reason": None, "stop_sequence": None, "usage": {"input_tokens": 1, "output_tokens": 1}}
        if not q.get("stream"): return self.send(json.dumps({**m, "stop_reason": stop, "content": [{**block, "input": say} if tool else {"type": "text", "text": say}]}))
        self.events([{"type": "message_start", "message": m}, {"type": "content_block_start", "index": 0, "content_block": block}, {"type": "content_block_delta", "index": 0, "delta": delta}, {"type": "content_block_stop", "index": 0},
                     {"type": "message_delta", "delta": {"stop_reason": stop, "stop_sequence": None}, "usage": {"output_tokens": 1}}, {"type": "message_stop"}])

    def codex(self, q):
        names = {}
        for t in q.get("tools", []):
            if t.get("type") == "namespace" and "theguard" in t["name"]: names.update({x["name"]: (x["name"], t["name"]) for x in t["tools"]})
            elif "theguard" in t.get("name", ""): names[t["name"].rsplit("__", 1)[-1]] = (t["name"], None)
        results = [x["output"] if isinstance(x["output"], str) else flat(x["output"]) for x in q["input"] if x.get("type") == "function_call_output"]
        tool, say = plan("Codex", names, results); n = str(time.time_ns())
        item = {"type": "function_call", "id": "fc_" + n, "call_id": "call_" + n, "name": names[tool][0], "arguments": json.dumps(say), **({"namespace": names[tool][1]} if names[tool][1] else {})} if tool else {"type": "message", "id": "msg_" + n, "role": "assistant", "content": [{"type": "output_text", "text": say}]}
        self.events([{"type": "response.created", "response": {"id": "r" + n}}, {"type": "response.output_item.done", "output_index": 0, "item": item},
                     {"type": "response.completed", "response": {"id": "r" + n, "usage": {"input_tokens": 1, "output_tokens": 1, "total_tokens": 2}}}])

    def chat(self, q):
        """Qwen Code, OpenCode and Copilot CLI, which take any server that speaks this."""
        names = {t["function"]["name"].replace("-", "_").rsplit("_", 1)[-1]: t["function"]["name"] for t in q.get("tools") or [] if "theguard" in t["function"]["name"]}
        results = [flat(m["content"]) for m in q["messages"] if m["role"] == "tool"]; n = str(time.time_ns())
        who = next(k for k, v in MODELS.items() if v == q["model"].split("/")[-1]); later = any(t["function"]["name"] == "tool_call" for t in q.get("tools") or []) and "mcp__theguard__claim" in json.dumps(q["messages"])
        # Qwen Code names TheGuard's tools, describes them when asked, and takes the call through another.
        if later and not results: names["find"] = "tool_search"; tool, say = "find", {"query": "select:mcp__theguard__claim,mcp__theguard__renew,mcp__theguard__release"}
        elif later:
            tool, say = plan(who, ("claim",), results[1:])
            if tool: names[tool] = "tool_call"; say = {"name": "mcp__theguard__" + tool, "arguments": say}
        else: tool, say = plan(who, names, results)
        said = {"role": "assistant", "content": None, "tool_calls": [{"index": 0, "id": "call_" + n, "type": "function", "function": {"name": names[tool], "arguments": json.dumps(say)}}]} if tool else {"role": "assistant", "content": say}
        end = "tool_calls" if tool else "stop"; use = {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2}; m = {"id": "c" + n, "created": int(time.time()), "model": q["model"]}
        if not q.get("stream"): return self.send(json.dumps({**m, "object": "chat.completion", "choices": [{"index": 0, "message": said, "finish_reason": end}], "usage": use}))
        parts = [{"choices": [{"index": 0, "delta": said, "finish_reason": None}]}, {"choices": [{"index": 0, "delta": {}, "finish_reason": end}]}, {"choices": [], "usage": use}]
        self.send("".join(f"data: {json.dumps({**m, 'object': 'chat.completion.chunk', **x})}\n\n" for x in parts) + "data: [DONE]\n\n", "text/event-stream")

    def gemini(self, q, stream):
        names = {}
        for t in q.get("tools", []):
            for f in t.get("functionDeclarations", []):
                if "theguard" in f["name"]: names[f["name"].replace("__", "_").rsplit("_", 1)[-1]] = f["name"]
        results = [str(p["functionResponse"]["response"].get("output") or p["functionResponse"]["response"]) for c in q["contents"] for p in c["parts"] if "functionResponse" in p]
        tool, say = plan("Gemini CLI", names, results); part = {"functionCall": {"name": names[tool], "args": say}} if tool else {"text": say}
        r = json.dumps({"candidates": [{"content": {"role": "model", "parts": [part]}, "finishReason": "STOP", "index": 0}], "usageMetadata": {"promptTokenCount": 1, "candidatesTokenCount": 1, "totalTokenCount": 2}})
        self.send(f"data: {r}\n\n" if stream else r, "text/event-stream" if stream else "application/json")


p = argparse.ArgumentParser(); p.add_argument("theguard", type=Path); p.add_argument("--bin", action="append"); p.add_argument("--trace", type=Path); p.add_argument("--all", action="store_true", help="fail unless all six are installed"); o = p.parse_args()
trace = o.trace.open("w") if o.trace else None
found = {n: shutil.which(b, path=os.pathsep.join(o.bin) if o.bin else None) for n, b in NAMES.items()}; found = {n: b for n, b in found.items() if b}
if not found or o.all and len(found) < len(NAMES): sys.exit("Not installed: " + ", ".join(n for n in NAMES if n not in found))
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Model); threading.Thread(target=server.serve_forever, daemon=True).start(); url = f"http://127.0.0.1:{server.server_port}"

with tempfile.TemporaryDirectory(prefix="tg-clients-", ignore_cleanup_errors=True) as t:
    home = Path(t); work = home / "work"; work.mkdir(); (home / ".codex").mkdir(); (home / ".gemini").mkdir()
    subprocess.run(["git", "init", "-q", str(work)], check=True)
    # Made from nothing, so no account or key of the person running this can reach a client.
    keep = {k: os.environ[k] for k in ("PATH", "LANG", "SYSTEMROOT", "TMPDIR") if k in os.environ}
    env = {**keep, "HOME": str(home), "THEGUARD_QUIET": "1", "ANTHROPIC_BASE_URL": url, "ANTHROPIC_API_KEY": "none", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "DISABLE_AUTOUPDATER": "1",
           "FAKE_KEY": "none", "GEMINI_API_KEY": "none", "GOOGLE_GEMINI_BASE_URL": url, "GEMINI_CLI_TRUST_WORKSPACE": "true", "NO_PROXY": "127.0.0.1",
           "OPENAI_API_KEY": "none", "OPENAI_BASE_URL": url + "/v1", "OPENAI_MODEL": MODELS["Qwen Code"], "OPENCODE_DISABLE_AUTOUPDATE": "1", "OPENCODE_DISABLE_MODELS_FETCH": "1",
           "COPILOT_PROVIDER_BASE_URL": url + "/v1", "COPILOT_MODEL": MODELS["Copilot CLI"], "COPILOT_OFFLINE": "true", "COPILOT_AUTO_UPDATE": "false"}
    (home / ".claude.json").write_text(json.dumps({"hasCompletedOnboarding": True}))
    (home / ".codex/config.toml").write_text(f'model = "test"\nmodel_provider = "here"\ncheck_for_update_on_startup = false\n[analytics]\nenabled = false\n[model_providers.here]\nname = "here"\nbase_url = "{url}/v1"\nenv_key = "FAKE_KEY"\nwire_api = "responses"\n')
    (home / ".gemini/settings.json").write_text(json.dumps({"security": {"auth": {"selectedType": "gemini-api-key"}}, "privacy": {"usageStatisticsEnabled": False}, "telemetry": {"enabled": False}, "general": {"enableAutoUpdate": False}}))
    for d in (".qwen", ".copilot", ".config/opencode"): (home / d).mkdir(parents=True)
    (home / ".qwen/settings.json").write_text(json.dumps({"security": {"auth": {"selectedType": "openai"}}, "privacy": {"usageStatisticsEnabled": False}, "telemetry": {"enabled": False}, "general": {"enableAutoUpdate": False}}))
    (home / ".copilot/mcp-config.json").write_text('{"mcpServers":{}}')
    (home / ".config/opencode/opencode.json").write_text(json.dumps({"autoupdate": False, "share": "disabled", "model": "here/for-opencode", "small_model": "here/for-opencode",
        "provider": {"here": {"npm": "@ai-sdk/openai-compatible", "options": {"baseURL": url + "/v1", "apiKey": "none"}, "models": {"for-opencode": {"tool_call": True}}}}}))
    ask = "Take a turn with TheGuard."
    commands = {"Claude Code": lambda ok: ["-p", ask] + (["--allowedTools", "mcp__theguard__claim,mcp__theguard__renew,mcp__theguard__release"] if ok else []),
                "Codex": lambda ok: ["exec", "--skip-git-repo-check", ask],
                "Gemini CLI": lambda ok: ["-p", ask] + (["--approval-mode", "yolo"] if ok else []),
                "Qwen Code": lambda ok: ["-p", ask] + (["--approval-mode", "yolo"] if ok else []),
                "OpenCode": lambda ok: ["run", ask],
                "Copilot CLI": lambda ok: ["-p", ask] + (["--allow-tool", "theguard"] if ok else [])}
    def start(n, ok=True): return subprocess.Popen([found[n], *commands[n](ok)], cwd=work, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    def end(c):
        try: out, err = c.communicate(timeout=30)
        except subprocess.TimeoutExpired: c.kill(); out, err = c.communicate(); return "Timed out. " + out[-300:] + err[-700:]
        return out.strip() or err.strip()[-700:]
    def each(ok=True): all = {n: start(n, ok) for n in found}; return {n: end(c) for n, c in all.items()}
    def register(*more): subprocess.run([sys.executable, "-B", str(ROOT / "scripts/connect-agents.py"), "--binary", str(o.theguard.resolve()), "--apply", *more], env=env, check=True, stdout=subprocess.DEVNULL)
    def repaired():
        r = subprocess.run([sys.executable, "-B", str(ROOT / "scripts/connect-agents.py"), "--binary", str(o.theguard.resolve()), "--repair"], env={**env, "PATH": os.pathsep.join((o.bin or []) + [env["PATH"]])}, stdout=subprocess.PIPE, text=True)
        return r.returncode, dict(l.partition(": ")[::2] for l in r.stdout.splitlines())
    def names(said, key): return [n for n in found if n in said.get(key, "")]
    def opened():
        """A Claude Code session that stays open. Each call says something, and tells whether the skill was known by then."""
        c = subprocess.Popen([found["Claude Code"], "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"], cwd=work, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        def say(words):
            skilled.discard("Claude Code"); c.stdin.write(json.dumps({"type": "user", "message": {"role": "user", "content": words}}) + "\n"); c.stdin.flush()
            for l in c.stdout:
                if '"type":"result"' in l: break
            return "Claude Code" in skilled
        return c, say
    bad = []
    def check(ok, words): print(("ok    " if ok else "FAIL  ") + words, flush=True); bad.extend([] if ok else [words])

    guard = subprocess.Popen([str(o.theguard.resolve()), "--guard"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        asked = {n: subprocess.Popen([b, "--version"], env=env, cwd=work, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True) for n, b in found.items()}
        for n, c in asked.items(): print("      " + n + ": " + c.communicate(timeout=60)[0].strip().splitlines()[0])
        for n, s in each().items(): check("No tool called claim." in s, f"{n} doesn't know TheGuard before it is registered" + ("" if "No tool" in s else ": " + s))
        (home / ".claude/skills").mkdir(parents=True, exist_ok=True); c, say = opened() if "Claude Code" in found else (None, None); before = say and say("Hello"); skilled.clear()
        register(); program = json.dumps(str(o.theguard.resolve())); files = [f for f in (home / x for x in (".claude.json", ".codex/config.toml", ".gemini/settings.json", ".qwen/settings.json", ".copilot/mcp-config.json", ".config/opencode/opencode.json")) if program in f.read_text()]
        for f in files: f.write_text(f.read_text().replace(program, '"/gone/theguard"'))
        for d in (".claude/skills/theguard", ".agents/skills/theguard"): shutil.rmtree(home / d, ignore_errors=True)
        code, said = repaired(); check(code == 0 and names(said, "Repaired") == list(found), "entries that lead nowhere and missing skills are repaired" + ("" if code == 0 else f": {said}"))
        code, said = repaired(); check(names(said, "Set up, but not seen connecting yet") == list(found) and "Last connected" not in said, "nobody is called connected before it was" + f": {said}" * ("Last connected" in said))
        if c: time.sleep(5); check(not before and say("Hello again"), "a Claude Code session that was already open learns of the skill"); c.stdin.close(); c.wait(timeout=30)
        log.clear(); skilled.clear()
        each(False); free = {x[1] for x in log}; log.clear()
        for n in found: print(f"      {n}, given no permission: " + ("claims anyway, its own default" if n in free else "doesn't claim"))
        check(not free - {"Codex", "OpenCode"}, "a client that asks first still decides")
        for n, s in each().items(): check("Finished with released." in s, f"{n} claims, waits its turn and releases, after a reload" + ("" if "released" in s else ": " + s))
        for n in found: check(n in skilled, f"{n} lists the skill")
        code, said = repaired(); check(code == 0 and names(said, "Last connected") == list(found), "each is called connected after it was, with the time: " + (said.get("Last connected") or str(said)))
        held = {}
        for at, who, a, r in log:
            if a == "go": held.setdefault(who, [at, None])
            if a == "released" and who in held: held[who][1] = at
        turns = sorted(v for v in held.values() if v[1]); check((len(turns) > 1 or len(found) == 1) and all(a[1] <= b[0] + 0.05 for a, b in zip(turns, turns[1:])), "never two at once with the same tool")
        waits = [x for x in log if x[2] == "wait"]; check(len(found) < 2 or bool(waits) and all(x[3].get("behind") for x in waits), "whoever waits is told who has it: " + ", ".join(sorted({f"{x[1]} behind {x[3].get('behind')}" for x in waits})))
        register("--remove"); skilled.clear(); last = each()
        check(not skilled, "the skill goes with the connection" + ("" if not skilled else ": " + ", ".join(sorted(skilled))))
        for n, s in last.items(): check("No tool called claim." in s, f"{n} lets go of TheGuard when it is removed" + ("" if "No tool" in s else ": " + s))
        register(); guard.terminate(); guard.wait(timeout=20); code, said = repaired(); check(code == 1 and "isn\u2019t running" in next(iter(said)) and "Last connected" not in said, "with TheGuard closed, nothing is called connected")
    finally: guard.terminate(); guard.wait(timeout=20); server.shutdown()
sys.exit(1 if bad else 0)
