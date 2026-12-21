#!/usr/bin/env bash
# scripts/tests/stub-basalt.sh - mock basalt executable for collect-expert-trace.ps1 tests.
# Forwards argv verbatim to mock-basalt-server.py (which records argv and binds --port).
exec python3 "$(dirname "$0")/mock-basalt-server.py" "$@"
