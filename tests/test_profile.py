"""Offline fixtures for the optional connection profiler."""
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import time
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import profile_connection as profile

LOCAL = {"details": {"format": "gguf"}, "capabilities": ["completion", "tools"]}
MODEL = "qwen3:1.7b"
PEER = {"action": "inspect", "dns": "mail.example.org", "ip": "192.0.2.7", "direction": 1,
        "name": "/usr/bin/private", "allowed": True, "blocked": False}


def tool(name="check_destination", arguments=None):
    return {"done": True, "message": {"tool_calls": [{"function": {
        "name": name, "arguments": {} if arguments is None else arguments}}]}}


def reply(review=True, text="Check whether this app should contact a listed domain."):
    return {"done": True, "message": {"content": json.dumps({"review": review, "explanation": text})}}


def run(request):
    output = io.StringIO()
    with redirect_stdout(output):
        profile.run(request)
    return [json.loads(s) for s in output.getvalue().splitlines()]


class ProfileTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.cache = Path(directory.name) / "hagezi.txt"
        self.cache.write_text("example.org\n192.0.2.7\n")
        self.enterContext(patch.object(profile, "CACHE", self.cache))
        self.https = self.enterContext(patch.object(profile.http.client, "HTTPSConnection"))
        self.http = self.enterContext(patch.object(profile.http.client, "HTTPConnection"))
        for connection in [self.http, self.https]:
            connection.return_value.getresponse.return_value.length = None

    def test_local_only_and_whole_labels(self):
        rows = run({"action": "rows", "names": ["mail.example.org", "notexample.org", "example.org.attacker.net", "192.0.2.7"]})
        self.assertEqual(rows[0]["matches"], ["mail.example.org", "192.0.2.7"])
        facts = run(PEER)[0]["facts"]
        self.assertEqual((facts["domain"], facts["ip"]), ("listed", "listed"))
        self.assertEqual(facts["direction"], "outgoing")
        self.assertTrue(facts["recently_allowed"])
        self.http.assert_not_called()
        self.https.assert_not_called()

    def test_expiry_missing_and_unsupported_are_distinct_from_no_match(self):
        facts = run(dict(PEER, ip="2001:db8::1", dns="xn--test.example"))[0]["facts"]
        self.assertEqual(facts["ip"], "IPv6 unsupported")
        self.assertTrue(facts["punycode"])
        self.assertEqual(facts["domain"], "no match")
        self.assertEqual(run(dict(PEER, ip="::ffff:192.0.2.7"))[0]["facts"]["ip"], "listed")
        for stamp in [time.time() - profile.MAX_AGE - 2, time.time() + 90]:
            os.utime(self.cache, (stamp, stamp))
            result = run(PEER)[0]
            self.assertEqual(result["state"], "expired")
            self.assertEqual(result["facts"]["domain"], "unavailable")
        self.cache.unlink()
        self.assertEqual(run(PEER)[0]["state"], "missing")
        self.https.assert_not_called()

    def test_only_explicit_refresh_contacts_fixed_hosts_and_preserves_old_cache(self):
        response = self.https.return_value.getresponse.return_value
        response.status = 200
        domains = b"# Title\n" + b"".join(f"test{i}.example\n".encode() for i in range(1000))
        ips = b"".join(f"192.0.{i // 256}.{i % 256}\n".encode() for i in range(1000))
        response.read.side_effect = [domains, b"<html>error</html>", domains, ips]
        old = self.cache.read_bytes()
        with self.assertRaises(ValueError):
            run({"action": "refresh"})
        self.assertEqual(self.cache.read_bytes(), old)
        self.assertEqual(run({"action": "refresh"})[0]["state"], "ready")
        self.assertTrue(profile.listed("test42.example", profile.lists()[1]))
        self.assertEqual(self.cache.stat().st_mode & 0o777, 0o600)
        self.assertEqual({c.args[0] for c in self.https.call_args_list}, {"cdn.jsdelivr.net"})
        for call in self.https.return_value.request.call_args_list:
            self.assertIn(call.args, [
                ("GET", profile.FEED_ROOT + "wildcard/tif.mini-onlydomains.txt"),
                ("GET", profile.FEED_ROOT + "ips/tif.txt")])
        self.http.assert_not_called()

    def test_loopback_model_gets_categories_and_no_identifiers(self):
        response = self.http.return_value.getresponse.return_value
        response.status = 200
        response.read.side_effect = [json.dumps(x).encode() for x in [LOCAL, tool(), reply()]]
        observed, assessment = run(dict(PEER, model=MODEL))
        self.assertTrue(assessment["review"])
        requests = self.http.return_value.request.call_args_list
        self.assertEqual([c.args[1] for c in requests], ["/api/show", "/api/chat", "/api/chat"])
        self.assertEqual({c.args for c in self.http.call_args_list}, {("127.0.0.1", 11434)})
        for key in ["ip", "dns", "name"]:
            self.assertNotIn(PEER[key], str(requests))
        final = json.loads(requests[-1].args[2])
        self.assertNotIn("tools", final)
        self.assertEqual(json.loads(final["messages"][-2]["content"]), observed["facts"])
        self.https.assert_not_called()

    def test_model_failure_never_hides_evidence_or_executes_untrusted_calls(self):
        for sequence in [
            [OSError()], [LOCAL, tool("block")], [LOCAL, tool(arguments={"host": "example.net"})],
            [LOCAL, {"done": True, "message": {}}], [LOCAL, tool(), reply(review="yes")],
            [LOCAL, tool(), reply(text="bad\u202e")], [LOCAL, tool(), reply(text="x" * 241)],
            [dict(LOCAL, remote_host="https://example.net")], [dict(LOCAL, capabilities=[])],
        ]:
            with patch.object(profile, "ollama", side_effect=sequence) as api:
                first, last = run(dict(PEER, model=MODEL))
                self.assertEqual(first["facts"]["ip"], "listed")
                self.assertTrue(last["modelError"])
                self.assertEqual(api.call_count, len(sequence))
        self.http.assert_not_called()
        self.https.assert_not_called()

    def test_no_redirects_oversize_or_cloud_models(self):
        response = self.http.return_value.getresponse.return_value
        response.status, response.length = 200, 24
        response.read.return_value = b"short"
        with self.assertRaises(ValueError):
            profile.read_body(response, 100)
        response.length = None
        for model in ["model:cloud", "model-cloud", "http://example.org", "server/model", "../file", "a" * 120]:
            with self.assertRaises(ValueError):
                profile.check_model(model)
        self.http.assert_not_called()
        for connection in [self.https, self.http]:
            response = connection.return_value.getresponse.return_value
            for status in [301, 200]:
                response.status = status
                response.read.side_effect = lambda limit: b"x" * limit
                with self.assertRaises(ValueError):
                    if connection == self.https:
                        profile.refresh()
                    else:
                        profile.check_model(MODEL)
        self.assertEqual(self.http.call_count, 2)
        self.assertEqual(self.https.call_count, 2)


if __name__ == "__main__":
    unittest.main()
