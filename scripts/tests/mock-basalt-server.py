#!/usr/bin/env python3
"""scripts/tests/mock-basalt-server.py - mock `basalt serve` for collect-expert-trace.ps1 tests.

Mimics only what the trace script relies on:
  * parses --port N from argv (like the real server option) and listens on 127.0.0.1:N;
  * serves POST /v1/chat/completions with behavior selected by env MOCK_MODE:
      ok        200 valid JSON (content, or tool_calls when the request has "tools")
      ok-late   like ok, but writes the --expert-profile-save / --dump-routing artifacts
                only when a request's prompt is "ping" (exercises the save-wait loop)
      http400   400 with a JSON error body
      http500   500 with a JSON error body
      badjson   200 with a non-JSON body
      empty     200 with an empty body
      slow      sleeps 10 s then 200 (for timeout tests)
      exit-now  exits 0 immediately without binding (readiness-failure test)
      stale-prof  writes the .prof/routing artifacts ONLY on the FIRST chat request, so the
                profile exists but is never updated after the last workload (update-check test)
      w08-text  always answers with plain text content, even for tool requests (a required
                tool_call must FAIL as plain text)
      w08-wrong-tool  tool requests get a tool_call with the WRONG name (must FAIL)
      w08-bad-args    tool requests get the right name but non-JSON arguments that
                      CONTAIN double quotes (must FAIL; also the JSONL quote round-trip case)
      w08-path-empty  right name, arguments {"path": ""} - an empty path string (must FAIL)
      w08-path-number right name, arguments {"path": 5} - a numeric path (must FAIL)
      w08-path-emptyobj  right name, arguments {} - no path member (must FAIL)
  * appends an audit trail to $MOCK_INFO: ARGV entries, the bound LISTEN port, and each
    request's path + Host header, so tests can assert argv quoting and endpoint consistency.
No model, no GPU, stdlib only.
"""
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

MODE = os.environ.get("MOCK_MODE", "ok")
INFO = os.environ.get("MOCK_INFO", "")
PROF = ""
ROUTING = ""
PORT = 8080
REQ_N = 0


def info(line):
    if INFO:
        with open(INFO, "a", encoding="utf-8") as f:
            f.write(line + "\n")


def parse_args(argv):
    global PORT, PROF, ROUTING
    info("ARGV_START")
    i = 0
    while i < len(argv):
        a = argv[i]
        info("ARGV " + a)
        if a == "--port" and i + 1 < len(argv):
            PORT = int(argv[i + 1])
        elif a.startswith("--port="):
            PORT = int(a.split("=", 1)[1])
        elif a == "--expert-profile-save" and i + 1 < len(argv):
            PROF = argv[i + 1]
        elif a == "--dump-routing" and i + 1 < len(argv):
            ROUTING = argv[i + 1]
        i += 1
    info("ARGV_END")


def write_artifacts():
    if PROF:
        with open(PROF, "wb") as f:
            f.write(b"\x01\x00\x00\x00\x01\x00\x00\x00\x01\x00\x00\x00\x01\x00\x00\x00\x01\x00\x00\x00\x00\x00")
    if ROUTING:
        with open(ROUTING, "wb") as f:
            f.write(b"\x00\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):  # quiet
        pass

    def _send(self, code, body, ctype="application/json"):
        data = body.encode("utf-8") if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        global REQ_N
        REQ_N += 1
        host = self.headers.get("Host", "")
        info("REQ %s Host=%s" % (self.path, host))
        n = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(n).decode("utf-8", "replace") if n else ""
        try:
            body = json.loads(raw) if raw else {}
        except Exception:
            body = {}
        if MODE == "http400":
            return self._send(400, json.dumps({"error": "bad request mock"}))
        if MODE == "http500":
            return self._send(500, json.dumps({"error": "server mock"}))
        if MODE == "badjson":
            return self._send(200, "this is not json {", "text/plain")
        if MODE == "empty":
            return self._send(200, "")
        if MODE == "slow":
            time.sleep(10)
        # artifact creation:
        #   ok/slow        - on EVERY request, so the last workload rewrites the profile
        #   ok-late        - only on a "ping" trigger (save-wait loop)
        #   stale-prof     - only on the FIRST request (profile never updated afterwards)
        if MODE in ("ok", "slow", "w08-text", "w08-wrong-tool", "w08-bad-args",
                    "w08-path-empty", "w08-path-number", "w08-path-emptyobj"):
            write_artifacts()
        if MODE == "stale-prof" and REQ_N == 1:
            write_artifacts()
        if MODE == "ok-late":
            msgs = body.get("messages") or []
            text = msgs[-1].get("content", "") if msgs else ""
            if text == "ping":
                write_artifacts()
        has_tools = bool(body.get("tools")) and MODE != "w08-text"
        if has_tools:
            name = "get_file_info"
            args = json.dumps({"path": "C:/Windows/win.ini"})
            if MODE == "w08-wrong-tool":
                name = "read_file"
            if MODE == "w08-bad-args":
                # embedded double quotes: the manifest serializer must round-trip them
                args = 'not-json "quoted" {{'
            elif MODE == "w08-path-empty":
                args = json.dumps({"path": ""})
            elif MODE == "w08-path-number":
                args = json.dumps({"path": 5})
            elif MODE == "w08-path-emptyobj":
                args = "{}"
            payload = {"choices": [{"message": {"content": None, "tool_calls": [
                {"id": "call_1", "type": "function",
                 "function": {"name": name, "arguments": args}}]}}]}
        else:
            payload = {"choices": [{"message": {"content": "mock answer"}}]}
        self._send(200, json.dumps(payload))

    def do_GET(self):
        info("GET %s" % self.path)
        self._send(200, json.dumps({"ok": True}))


def main():
    parse_args(sys.argv[1:])
    if MODE == "exit-now":
        info("EXIT_NOW")
        return 0
    srv = HTTPServer(("127.0.0.1", PORT), Handler)
    info("LISTEN %d" % PORT)
    print("mock server up on port %d mode=%s" % (PORT, MODE), flush=True)
    srv.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
