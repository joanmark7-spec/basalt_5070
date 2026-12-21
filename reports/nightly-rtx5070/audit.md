# Audit findings

Format per mission §5D/§6: id, grade, severity (P0/P1/P2), file:line, status
(DONE / PARTIAL / NOT RUN / BLOCKED / HARDWARE VALIDATION REQUIRED).

## Contract (mission §3) — checklist

All 14 confirmed present and unbroken (grade A): grep of
`data/flags.toml` (779 lines) — every flag has a definition entry; none
removed or renamed by the fork's 16 commits. Line numbers in
`data/flags.toml`:

| Flag/behavior | Present? | Evidence (data/flags.toml) | Status |
|---|---|---|---|
| `--drafter mtp` | yes | L231 | DONE |
| `--kv int8` | yes | L64 | DONE |
| `--ple-io direct` | yes | L52 | DONE |
| `--vision dynamic` | yes | L476 | DONE |
| `--media-cache` | yes | L482 | DONE |
| `--fit-max-tokens` | yes | L524 | DONE |
| `--max-context 262144` | yes | L107 | DONE |
| `--reasoning-budget-tokens` | yes | L647 | DONE |
| `--thinking-loop-tokens` | yes | L653 | DONE |
| `--answer-room auto` | yes | L665 | DONE |
| `--max-running 1` | yes | L211 / L464 | DONE |
| `--checkpoint-pool-mib` | yes | L166 | DONE |
| `--ram-reserve-mib` | yes | L181 | DONE |
| `--resident-budget-gib` | yes | L398 | DONE |

### Required regression tests (mission §3.1–3.3)

1. **Floor — DONE** (commit `90344bafd`, flagged [OWNER CONFIRM]).
   The fork had NO equivalent (grep before the fix). Reproduced first:
   3 regression tests failed with the exact contract symptom. Fix:
   `serve/handler_chat.py` — `OUTPUT_FLOOR_MIN = 2048`,
   `OUTPUT_FLOOR_ABSENT = 4096`, `_floored_cap()`; applied after
   `svc.prepare` in `_anthropic` and `_responses_prepare`:
   absent → `min(rest, 4096)`; present `0 < cap < 2048` →
   `min(max(cap, 2048), room)`; explicit 0/−1 unchanged; OpenAI chat
   exempt. Overflow errors keep quoting the client's raw cap
   (`test_context_overflow.py` 3 + 54 subtests green).
   Tests: `test_thinking_budget.py::test_anthropic_max_tokens_one_still_finishes_the_thinking`
   (stream + not), `::test_anthropic_absent_max_tokens_is_the_4096_floor`,
   `::test_responses_max_output_tokens_one_still_finishes` — red before,
   green after (grade A).
2. **Stop reasons — DONE (no new tests; existing coverage, grade A):**
   `serve/tests/test_server.py:890-920` pins finish/stop for all three
   APIs, streamed and not (`length`/`max_tokens`, `stop`/`end_turn`,
   tool args); `test_thinking_budget.py:477/480/536` pins anthropic
   `end_turn` in both modes; `test_collectors_parity` covers `tool_use`
   and `stop_sequence` variants. All green in the final run.
3. **Tool-calls well-formed — DONE (existing coverage, grade A):**
   same `test_server.py:890-920` block (whole and cut calls, both APIs);
   dialect suites pin non-leak of truncated calls
   (`test_deepseek41_dialect`, `test_hy4flash_dialect`,
   `test_inkling2_calls` — all green after the floor adaptations);
   `UnfinishedToolCall` in test_server green.

## PRE-EXISTING failures (mission §7.5 — root-caused, none hidden)

Final count **79 failed / 3359 passed / 5945 subtests** — the same set as
the pre-change baseline (/tmp/pytest-rest.log vs /tmp/pytest-final.log;
only ephemeral port numbers differ). All root-caused (grade A):

| Bucket | Count | Root cause | Handling |
|---|---|---|---|
| test_doctor / documents / parts / score env | ~60 | sandbox: no `uv` (uv.lock mismatch), `pypdf` missing, JuiceFS `[Errno 22]`, safetensors missing | NOT RUN/failed by environment — no installs allowed (§7.2) |
| tools/test_check_file_lines | 11 files | `tools/check_file_lines.py` does not classify the fork's own files (docs/fork-5070, reports) | KNOWN — fix designed, not applied this run (see unresolved.md) |
| (was) test_salty_api | 1+8 sub | fork worklogs polluted the docs index (TOP-8 + idf drift) | **FIXED** `bc9d26c2d` — now 18 passed/57 subtests |
| test_score.py | n/a | bare `pytest` exit 2 (safetensors) — excluded with `--ignore` per baseline protocol | documented |

No test was skipped, deleted or weakened to pass. The 8 tests adapted for
the floor (commit `b3efe9b63`) keep their original guarantees — only the
deliberate cut point moved past the floor; each change is commented in
place.

## Justified expectations changed (mission §7.4)

- Small-cap cut/incomplete tests on the Anthropic/Responses routes
  (8 tests, commit `b3efe9b63`): the owner-ordered floor makes caps
  < 2048 unable to cut there by design; scripts were padded so the cut
  still lands mid-call/mid-answer past the floor. Justification: the
  contract (§3.1) outranks the old cut point; guarantees (no tool-call
  leak, finish/stop reasons, incomplete status) unchanged.
- `test_salty_api` equivalence reference corpus now shares the
  `SEARCH_SKIP` definition (worklogs are not user docs) — algorithm
  cross-check unchanged.

## Findings

| id | grade | sev | where | status |
|---|---|---|---|---|
| F1 Anthropic/Responses floor missing (owner's bug) | A | P0 | serve/handler_chat.py `_anthropic` / `_responses_prepare` | DONE `90344bafd` [OWNER CONFIRM] |
| F2 docs search pollution + idf drift by fork worklogs | A | P1 | serve/docs_api.py `LOW`/`SEARCH_SKIP` | DONE `bc9d26c2d` |
| F3 check_file_lines does not classify 11 fork files | A | P1 | tools/check_file_lines.py | NOT DONE this run (see unresolved.md) |
| F4 mission-named Windows scripts absent | A | P1 | windows-release-build.ps1, windows-rtx5070-validation.ps1 | NOT RUN — files missing in worktree/history/upstream |
| F5 upstream sync HIGH: 7 overlapping files, 3 also touched here | A | P1 | CMakeLists, handler_chat, test_concurrency, test_salty_api, … | documented; conflicts expected on sync |
| F6 full CUDA build/test unrunnable in sandbox | A | — | CMakeLists.txt:85 | BLOCKED (env) |
| F7 perf: GPU matrix unrunnable; CPU microbench only | A | — | scripts/bench-5070.sh needs bin/basalt-bench + model | HARDWARE VALIDATION REQUIRED |

## Diff self-review (Phase H)

`git diff qwen4-5070...HEAD` reviewed line-by-line for the mission
commits: no debug prints, no credentials, no unrelated refactors; every
source change carries a comment pointing at the contract it implements;
test changes are expectation-only (no assertion removals). Secrets scan
over the whole PR diff: no matches for token/key/password patterns
(git grep of ghp_/github_pat_/sk-/AKIA/private-key/Bearer forms).
