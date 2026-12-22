"""Byte-level400 comparison dump (corrective pass P1-10).

Dumps STATUS + raw response-body bytes for every invalid max_tokens /
max_output_tokens case this contract covers. On its own it asserts that each
case is a400 (fork side). For the cross-tree byte-for-byte comparison that
motivated it, run the same file in the fork tree and in an upstream worktree
with BYTE400_OUT pointing at two files, then `cmp` them:

  BYTE400_OUT=/tmp/400-fork.txt     pytest -q serve/tests/test_a2_byte400_dump.py
  BYTE400_OUT=/tmp/400-up.txt       (same command in the upstream worktree)
  cmp /tmp/400-fork.txt /tmp/400-up.txt   # exit0 = byte-identical status+body

Recorded result of that comparison (corrective pass): cmp exit 0, both dumps
2760 bytes,12/12 cases - status codes and body bytes identical between the
fork (HEAD f5172436e-era tree) and upstream/main ddeec9a1a. Response HEADERS
(e.g. Date) are not compared and are not claimed identical.
"""
from __future__ import annotations

import json
import os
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

CASES = [
    ("anthropic", "true", True),
    ("anthropic", "false", False),
    ("anthropic", "abc", "abc"),
    ("anthropic", "neg2", -2),
    ("anthropic", "overflow", 4096),
    ("responses", "zero", 0),
    ("responses", "neg1", -1),
    ("responses", "true", True),
    ("responses", "false", False),
    ("responses", "abc", "abc"),
    ("responses", "neg2", -2),
    ("responses", "overflow", 4096),
]


class Byte400Dump(unittest.TestCase):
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

    def test_every_invalid_case_is_a_400_and_dump_matches_when_asked(self):
        out = []
        for endpoint, tag, value in CASES:
            if endpoint == "anthropic":
                body = {"model": "basalt", "messages": [{"role": "user", "content": "2+2?"}], "max_tokens": value}
                path = "/v1/messages"
            else:
                body = {"model": "basalt", "input": "2+2?", "max_output_tokens": value}
                path = "/v1/responses"
            req = urllib.request.Request(
                self.base + path,
                data=json.dumps(body).encode(),
                headers={"content-type": "application/json"},
                method="POST",
            )
            try:
                with urllib.request.urlopen(req, timeout=30) as resp:
                    status = resp.status
                    raw = resp.read()
            except urllib.error.HTTPError as e:
                status = e.code
                raw = e.read()
            out.append(f"CASE {endpoint} {tag} STATUS {status} BODY {raw!r}")
        report = "\n".join(out) + "\n"
        dest = os.environ.get("BYTE400_OUT")
        if dest:
            with open(dest, "w", encoding="utf-8") as fh:
                fh.write(report)
        self.assertEqual(len(out), 12)
        for line in out:
            self.assertIn("STATUS 400", line, line)
