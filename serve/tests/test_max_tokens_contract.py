"""The max_tokens contract on /v1/messages and /v1/responses (mission A2).

The 2048 floor for an explicit 0 < n < 2048 is a DELIBERATE DIVERGENCE from upstream
(reference ddeec9a1a, characterized with the temporary probe in the upstream worktree):
Claude Desktop sends max_tokens: 1 pings. Everything else matches the characterized
upstream behavior exactly: absent/null and 0/-1 (anthropic) mean the rest of the context,
bool/other types and out-of-range values are 400, n >= 2048 is untouched, and the
overflow check stays before the floor. Mock engines only - no real inference.
"""
from __future__ import annotations

import contextlib
import io
import json
import re
import sys
import unittest
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from serve.frontend import ChatTemplate  # noqa: E402
from serve.engine.mock import MockEngine  # noqa: E402
from serve.handler import serve  # noqa: E402
from serve.service import Service  # noqa: E402
from serve.util.text import ByteTokenizer  # noqa: E402
from serve.tests.test_server import CTX, ROOT  # noqa: E402

ABSENT = object()                       # the key is not in the request at all
CAP_RE = re.compile(r"output cap (\d+)")


class MaxTokensContract(unittest.TestCase):
    maxDiff = None

    def setUp(self):
        self.tok = ByteTokenizer()
        self.engine = MockEngine(self.tok, "The answer is 4.", max_context=CTX)
        self.svc = Service(self.engine, self.tok, ChatTemplate.from_file(ROOT / "serve/chat_template.jinja"))
        self.httpd = serve(self.svc, port=0)
        self.base = f"http://127.0.0.1:{self.httpd.server_address[1]}"

    def tearDown(self):
        self.httpd.shutdown()
        self.httpd.server_close()

    def post(self, endpoint, value, stream=False):
        """-> (http_code, body_or_sse_text, output_cap_from_log_or_None)"""
        if endpoint == "anthropic":
            body = {"model": "basalt", "messages": [{"role": "user", "content": "2+2?"}]}
            if value is not ABSENT:
                body["max_tokens"] = value
            path = "/v1/messages"
        else:
            body = {"model": "basalt", "input": "2+2?"}
            if value is not ABSENT:
                body["max_output_tokens"] = value
            path = "/v1/responses"
        if stream:
            body["stream"] = True
        req = urllib.request.Request(self.base + path, data=json.dumps(body).encode(),
                                     headers={"Content-Type": "application/json",
                                              "anthropic-version": "2023-06-01"})
        out = io.StringIO()
        try:
            with contextlib.redirect_stdout(out):
                with urllib.request.urlopen(req, timeout=30) as r:
                    raw = r.read().decode()
                    code, data = r.status, (raw if stream else json.loads(raw))
        except urllib.error.HTTPError as e:
            with e:
                raw = e.read().decode()
                with contextlib.redirect_stdout(out):
                    pass
                try:
                    data = json.loads(raw)
                except ValueError:
                    data = {"_raw": raw}
                code = e.code
        caps = CAP_RE.findall(out.getvalue())
        return code, data, (int(caps[-1]) if caps else None)

    @staticmethod
    def _stream_tail(endpoint, raw):
        events = []
        for line in raw.split("\n"):
            if line.startswith("data:"):
                payload = line[5:].strip()
                if payload and payload != "[DONE]":
                    try:
                        events.append(json.loads(payload))
                    except ValueError:
                        pass
        if endpoint == "anthropic":
            stop = None
            for ev in events:
                stop = (ev.get("delta") or {}).get("stop_reason") or stop
            return stop
        return (events[-1] if events else {}).get("type")

    def test_matrix(self):
        """Both endpoints, streamed and not: omitted, null, 1, 2047, 2048, 2049, 0, -1,
        true, false, 'abc', -2, available < 2048, overflow."""
        for endpoint in ("anthropic", "responses"):
            room_cap = None                      # the characterized absent behavior: full context
            for stream in (False, True):
                # --- the 200 group ---
                for value in (ABSENT, None, 1, 2047, 2048, 2049):
                    with self.subTest(endpoint=endpoint, stream=stream, value=value):
                        code, data, cap = self.post(endpoint, value, stream)
                        self.assertEqual(code, 200, data)
                        if value is ABSENT or value is None:
                            self.assertIsNotNone(cap, data)
                            if room_cap is None:
                                room_cap = cap
                            self.assertEqual(cap, room_cap)      # absent == null == full context
                        elif value in (1, 2047):
                            self.assertEqual(cap, 2048, data)    # THE floor (the divergence)
                        else:
                            self.assertEqual(cap, value, data)   # 2048 / 2049 untouched
                        if endpoint == "anthropic":
                            if stream:
                                self.assertEqual(self._stream_tail("anthropic", data), "end_turn", data[:400])
                            else:
                                self.assertEqual(data["stop_reason"], "end_turn", data)
                        else:
                            if stream:
                                self.assertEqual(self._stream_tail("responses", data),
                                                 "response.completed", data[:400])
                            else:
                                self.assertEqual(data["status"], "completed", data)
                                self.assertIsNone(data["incomplete_details"], data)

                # --- 0 / -1: anthropic = rest of context (200), responses = 400 (characterized) ---
                for value in (0, -1):
                    with self.subTest(endpoint=endpoint, stream=stream, value=value):
                        code, data, cap = self.post(endpoint, value, stream)
                        if endpoint == "anthropic":
                            self.assertEqual(code, 200, data)
                            self.assertEqual(cap, room_cap, data)   # no floor on 0/-1
                        else:
                            self.assertEqual(code, 400, data)
                            self.assertIn("positive whole number", str(data))

                # --- bool / wrong type / below -1: 400 in both endpoints ---
                for value in (True, False, "abc", -2):
                    with self.subTest(endpoint=endpoint, stream=stream, value=value):
                        code, data, _ = self.post(endpoint, value, stream)
                        self.assertEqual(code, 400, data)
                        want = ("expected an integer" if endpoint == "anthropic"
                                else "positive whole number")
                        self.assertIn(want, str(data))

                # --- overflow: the raw cap decides the 400, before any floor ---
                with self.subTest(endpoint=endpoint, stream=stream, case="overflow"):
                    code, data, cap = self.post(endpoint, CTX, stream)
                    self.assertEqual(code, 400, data)
                    self.assertIsNone(cap)                      # no floor ran
                    self.assertIn("exceed", str(data))

    def test_available_below_2048_lifts_only_to_the_room(self):
        """available < 2048: effective = min(2048, available) = the room itself, never 2048
        past the context, and never a zero/negative limit."""
        self.engine.max_context = 2000                          # room = 2000 - slack - prompt < 2048
        for endpoint in ("anthropic", "responses"):
            with self.subTest(endpoint=endpoint):
                code, data, room = self.post(endpoint, ABSENT)
                self.assertEqual(code, 200, data)
                self.assertIsNotNone(room, data)
                self.assertLess(room, 2048, room)               # premise: the room is under the floor
                code, data, cap = self.post(endpoint, 1000)
                self.assertEqual(code, 200, data)
                self.assertEqual(cap, room, data)               # min(2048, available), not 2048
                self.assertGreater(cap, 0, data)                # a live limit, never 0


if __name__ == "__main__":
    unittest.main()
