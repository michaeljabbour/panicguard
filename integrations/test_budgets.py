import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import budgets as b
import health


class BudgetTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def rows(self):
        return json.loads((self.root / "budgets.json").read_text())

    def test_claude_limits_without_context_or_session_id(self):
        report = {"rate_limits": {"five_hour": {"used_percentage": 35, "resets_at": 2000000000},
                                  "seven_day": {"used_percentage": 74, "resets_at": 2000300000}}}
        with patch.object(health, "ROOT", self.root):
            health.decode("Claude", report)
            health.decode("Claude", dict(report, session_id="secret-anything"))
        rows = self.rows()
        self.assertEqual({(r["minutes"], r["remaining"]) for r in rows}, {(300, 65), (10080, 26)})
        self.assertEqual(len(rows), 2)
        self.assertEqual(health.reduce_event({"quota": 75}, "usage", {"percent": 32}, 3).get("quota"), None)

    def test_codex_multiple_buckets_and_no_private_fields(self):
        primary = {"usedPercent": 35, "windowDurationMins": 300}
        group = {"primary": primary, "secondary": dict(primary, windowDurationMins=10080)}
        event = {"method": "account/rateLimits/updated", "params": {"rateLimits": group,
                 "rateLimitsByLimitId": {"codex": group, "secret-id": group},
                 "user": "secret-email", "token": "secret-token"}}
        with patch.object(health, "ROOT", self.root):
            health.decode("Codex", event)
        self.assertEqual(len(self.rows()), 4)
        self.assertEqual(self.rows()[0]["remaining"], 65)
        for f in self.root.iterdir():
            self.assertNotIn(b"secret-", f.read_bytes())

    def test_google_accounts_are_distinct_and_percent_is_remaining(self):
        row = {"quota": {"gemini-weekly": {"remaining_fraction": .85, "reset_time": "2027-01-04T00:00:00Z"},
                         "disabled": {"disabled": True, "remaining_amount": 10}}}
        ag = b.normalize("Antigravity", row, 100)
        self.assertEqual(ag[0]["remaining"], 85)
        self.assertEqual(ag[0]["minutes"], 10080)
        self.assertEqual(len(ag), 1)
        self.assertEqual(ag[0]["bucket"], "gemini")
        self.assertEqual(b.normalize("Gemini", {"buckets": [{"modelId": "gemini", "remainingAmount": 12}]}, 100)[0]["amount"], 12)
        b.save(self.root, ag + b.normalize("Antigravity", row, 100, "work"), 100)
        self.assertEqual(len(self.rows()), 2)

    def test_counted_allowance_and_cli_envelope(self):
        payload = [{"bucket_id":"gemini-5h", "remaining_amount":0, "reset_in_seconds":1800}]
        row = b.normalize("Antigravity", {"response":json.dumps(payload)}, 10)[0]
        self.assertEqual((row["bucket"], row["remaining"], row["reset"]), ("gemini", 0, 1810))
        payload[0]["remaining_amount"] = 12
        self.assertNotIn("remaining", b.normalize("Antigravity", payload, 10)[0])
        payload[0]["reset_time"] = "bad date"
        self.assertFalse(b.normalize("Antigravity", payload, 10))
        self.assertFalse(b.normalize("Antigravity", {"response":"quota unavailable"}, 10))

    def test_history_reset_and_pruning(self):
        for t in [100, 130, 800, 1500, 2400]:
            payload = {"rate_limits": {"five_hour": {"used_percentage": t / 100, "resets_at": 2500}}}
            b.save(self.root, b.normalize("Claude", payload, t), t)
        self.assertEqual(len(self.rows()[0]["history"]), 3)
        payload["rate_limits"]["five_hour"]["resets_at"] = 8000
        b.save(self.root, b.normalize("Claude", payload, 3000), 3000)
        self.assertFalse(self.rows()[0]["history"])
        b.save(self.root, b.normalize("Gemini", {"quota": {"default": {"remaining_fraction": 0}}}, 800000), 800000)
        self.assertEqual(len(self.rows()), 1)
        self.assertEqual(self.rows()[0]["remaining"], 0)

    def test_invalid_inputs_are_unknown(self):
        for n in [-1, 110, True, "99", None, float("nan")]:
            self.assertFalse(b.normalize("Claude", {"rate_limits":{"five_hour":{"used_percentage":n}}}, 1))
        self.assertFalse(b.normalize("Codex", {"rateLimits":{"primary":{"usedPercent":91,"resetsAt":10}}}, 11))

    def test_clients_are_found_outside_a_terminal(self):
        name = "agy.cmd" if os.name == "nt" else "agy"
        places = {"PATH": self.root / "tools", "nvm": self.root / ".nvm/versions/node/v24.1.0/bin"}
        for where, folder in places.items():
            folder.mkdir(parents=True)
            file = folder / name
            file.write_text("")
            file.chmod(0o755)
            path = str(folder) if where == "PATH" else ""
            with patch.object(b.Path, "home", return_value=self.root), patch.object(b.sys, "platform", "linux"), \
                    patch.dict(os.environ, {"PATH": os.pathsep.join((".", path))}):
                self.assertEqual(b.executable("agy"), str(file))
                self.assertTrue(b.beside(str(file))["PATH"].startswith(str(folder)))
            file.unlink()
        with patch.object(b.Path, "home", return_value=self.root), patch.object(b.sys, "platform", "darwin"), \
                patch.dict(os.environ, {"PATH": str(self.root)}):
            (self.root / name).touch(0o755)
            with self.assertRaises(FileNotFoundError):
                b.executable("agy")

    def test_a_missing_github_permission_is_named(self):
        said = b'gh: Not Found (HTTP 404)\ngh: This API operation needs the "user" scope. To request it, run: ...'
        for words, shown in ((said, "Needs permission. Run: gh auth refresh -h github.com -s user"),
                             (b"gh: Not Found (HTTP 404)", "Unavailable. Check sign-in and permissions.")):
            done = subprocess.CompletedProcess([], 1, b"", words)
            with patch.object(b, "executable", return_value="gh"), patch.object(b, "beside", return_value={}), \
                    patch.object(subprocess, "check_output", return_value=b"someone\n"), \
                    patch.object(subprocess, "run", return_value=done), \
                    patch.object(b.sys, "argv", ["budgets.py", "Copilot", "--refresh"]), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(b.main(), 1)
            self.assertEqual(out.getvalue().strip(), shown)

    def test_a_plan_paid_by_an_organization(self):
        plan = {"quota_reset_date": "2027-01-01", "quota_reset_date_utc": "2027-01-01T00:00:00.000Z", "quota_snapshots": {
            "chat": {"unlimited": True, "entitlement": 0, "remaining": 0, "percent_remaining": 100, "quota_reset_at": 0},
            "premium_interactions": {"unlimited": False, "entitlement": 1000, "remaining": 640, "percent_remaining": 64.0, "quota_reset_at": 0}}}
        rows = b.normalize("Copilot", plan, 1798675200)
        self.assertEqual([(r["bucket"], r["remaining"], r["amount"], r["reset"]) for r in rows], [("copilot", 64.0, 640, 1798761600)])
        plan["quota_snapshots"]["premium_interactions"]["percent_remaining"] = -3
        self.assertEqual(b.normalize("Copilot", plan, 1798675200)[0]["remaining"], 0)
        for broken in (None, [], {"premium_interactions": None}, {"premium_interactions": {"entitlement": 0}}):
            self.assertEqual(b.normalize("Copilot", {"quota_snapshots": broken or {}}, 1), [])

    def test_copilot_falls_back_to_billing_and_says_when_it_is_empty(self):
        plan = {"quota_reset_date_utc": "2099-01-01T00:00:00.000Z", "quota_snapshots": {"premium_interactions": {"entitlement": 10, "remaining": 5, "percent_remaining": 50}}}
        bill = {"usageItems": [{"product": "Copilot AI Credits", "unitType": "ai-credits", "grossQuantity": 7}]}
        empty = "Signed in. GitHub reports no Copilot limit or use for this account."
        for inner, billing, shown in ((json.dumps(plan), "never asked", "Updated"), ("", json.dumps(bill), "Updated"),
                                      ("[]", json.dumps(bill), "Updated"), ('{"quota_snapshots":{}}', '{"usageItems":[]}', empty)):
            def run(args, **_):
                return subprocess.CompletedProcess(args, 0, (inner if args[-1] == "/copilot_internal/user" else billing).encode(), b"")
            with patch.object(b, "executable", return_value="gh"), patch.object(b, "beside", return_value={}), \
                    patch.object(subprocess, "check_output", return_value=b"someone\n"), \
                    patch.object(subprocess, "run", side_effect=run), patch.object(b, "save"), \
                    patch.object(b.sys, "argv", ["budgets.py", "Copilot", "--refresh"]), \
                    contextlib.redirect_stdout(io.StringIO()) as out:
                b.main()
            self.assertEqual(out.getvalue().strip(), shown)

    def test_what_agy_prints(self):
        def w(i, left, reset):
            return {"id": i, "name": "Limit Remaining", "window": i.split("-")[1], "remaining_fraction": left, "reset_time": reset}
        said = {"status": "SUCCESS", "response": "text", "command": {"data": {"groups": [
            {"name": "Gemini Models", "buckets": [w("gemini-weekly", 0.5, "2027-01-03T15:18:51Z"), w("gemini-5h", 1, "2026-12-31T04:50:43Z")]},
            {"name": "Claude and GPT models", "buckets": [w("3p-weekly", 1, "1970-01-01T00:00:00Z"), w("3p-5h", 0, "1970-01-01T00:00:00Z")]}]}}}
        rows = b.normalize("Antigravity", said, 1798675200)
        self.assertEqual([(r["bucket"], r["minutes"], r["remaining"], "reset" in r) for r in rows],
                         [("gemini", 10080, 50, True), ("gemini", 300, 100, True), ("partner", 10080, 100, False), ("partner", 300, 0, False)])
        for bucket in said["command"]["data"]["groups"][1]["buckets"]:
            del bucket["reset_time"]
        self.assertEqual(b.normalize("Antigravity", said, 1798675200), rows)
        for broken in ({"command": None}, {"command": {"data": None}}, {"command": {"data": {"groups": [None, {}]}}}):
            self.assertEqual(b.normalize("Antigravity", broken, 1), [])

    def test_a_slow_answer_is_not_a_sign_in_problem(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(b, "ROOT", Path(folder)), \
                patch.object(b, "executable", return_value="agy"), patch.object(b, "beside", return_value={}), \
                patch.object(subprocess, "run", side_effect=subprocess.TimeoutExpired("agy", 30)), \
                patch.object(b.sys, "argv", ["budgets.py", "Antigravity", "--refresh"]), \
                contextlib.redirect_stdout(io.StringIO()) as out:
            b.ingest("Copilot", {"usageItems": [{"product": "Copilot AI Credits", "unitType": "ai-credits", "grossQuantity": 1}]})
            kept = {f.name: f.read_bytes() for f in Path(folder).iterdir()}
            self.assertIn("budgets.json", kept)
            self.assertEqual(b.main(), 1)
            self.assertEqual(kept, {f.name: f.read_bytes() for f in Path(folder).iterdir()})
        self.assertTrue(out.getvalue().startswith("Took too long"))

    def test_github_consumption_is_not_a_balance(self):
        v = {"usageItems":[{"product":"Copilot AI Credits","unitType":"ai-credits","grossQuantity":125}]}
        row = b.normalize("Copilot", v, 12)[0]
        self.assertEqual(row["spent"], 125)
        self.assertNotIn("remaining", row)
