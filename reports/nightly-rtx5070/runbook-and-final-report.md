# Runbook (owner's real PC) and final report

## Final status

**PARTIALLY COMPLETE** — expected without GPU and Windows (mission §8).

- **PR: https://github.com/joanmark7-spec/basalt_5070/pull/1** (open, base `qwen4-5070`, head `nightly/rtx5070-optimization`).
- DONE: env/git audit, CPU baseline, contract flag audit, the P0 floor
  fix (test-first, [OWNER CONFIRM]), its3 regression tests, 8
  guarantee-preserving collateral adaptations, docs-search fix, PS7 parse
  of all existing scripts, CPU microbench (grade B), full-suite
  verification (failed set unchanged from baseline), secrets scan,
  self-review.
- NOT RUN / BLOCKED: CUDA build, GPU tests, bench matrix B1..B7, model
  inference, Windows .bat / PS 5.1, the two mission-named Windows
  scripts (absent), shellcheck/clang-tidy/ruff/gh (missing), the
  check_file_lines classifier fix (designed, not applied — F3).

## Commits on `nightly/rtx5070-optimization` (mission)

| SHA | Content |
|---|---|
| `90344bafd` | **[OWNER CONFIRM]** floor: small Anthropic/Responses caps → 2048, absent → 4096 (post-prepare, room-clamped; OpenAI exempt) + 3 regression tests |
| `b3efe9b63` | 8 existing tests adapted to the floor — guarantees kept, cut points moved past it |
| `bc9d26c2d` | docs search: fork worklogs out of the index (TOP-8 pollution + idf drift) |
| `1291a0d83` | this reports/ directory (6 files) |

(Prior task commits `d8b74db`/`a9ecee2`/`fa69ef2` and the stage commits
are already on the same branch/base.)

## Morning runbook (RTX 5070, Windows 11, VS2022, CMake, Ninja, PS7)

1. Fetch and verify:
   `git fetch fork nightly/rtx5070-optimization && git checkout -B nightly/rtx5070-optimization fork/nightly/rtx5070-optimization`
   then `git log --oneline -4` — expect the four SHAs above.
2. Build (owner hardware; CUDA 13.5 at `D:\LLM\CUDA`):
   `cmake --preset <windows-preset-from-cmake/presets/Windows.json> -DBUILD_TESTING=ON`
   then `cmake --build --preset …` (WERROR default OFF — do not force it
   on for a first green build). `BASALT_MODELS` = the value verified in
   source for the qwen4 exp stand (`qwen4exp`, prior-task record).
3. Validate scripts: `windows-release-build.ps1` /
   `windows-rtx5070-validation.ps1` — **absent from this repo** (finding
   F4); use the existing `scripts/verify-model.ps1` and the test batteries
   under `scripts/tests/` with PS7 (`pwsh -File scripts/tests/test-*.ps1`).
   All 6 existing .ps1 already parse clean under PS 7.4.6.
4. Contract regression tests (fast, no GPU needed for the mock-backed
   ones): `python -m pytest serve/tests/test_thinking_budget.py serve/tests/test_context_overflow.py serve/tests/test_server.py serve/tests/test_responses.py serve/tests/test_salty_api.py`
   — expect all green. Then on GPU: run the real `max_tokens:1` +
   reasoning request against `Swift-Qwen4-35B-A3B-NVFP4.basalt` on
   `/v1/messages` streamed and not: must NOT print
   "max tokens reached while thinking, no answer"; stop must be
   `end_turn`, answer non-empty (this is the hardware validation of F1).
5. Benchmarks: `scripts/bench-5070.sh` (or `.bat` on Windows) with the
   preset — report **medians over repeats, never bests**; compare only
   against numbers measured the same way. Sandbox CPU microbench numbers
   in tests-and-benchmarks.md are grade B context, not a baseline.
6. Rollback: `git checkout qwen4-5070` — the base branch was never
   touched; no force-push/reset was used anywhere.

## What the owner must do next

1. **[OWNER CONFIRM]** review commit `90344bafd` against your local fix
   (values 2048/4096, OpenAI exempt) and the 8 adapted tests
   `b3efe9b63`; say if any expectation change is unacceptable.
2. Run the morning runbook steps 1–5 on the RTX 5070 box; paste the
   real `max_tokens:1` transcript into this report (that converts F1 to
   HARDWARE-VALIDATED).
3. Decide F4: author the two missing Windows scripts or correct the
   mission doc.
4. Next sync: resolve the 7-file upstream overlap in favour of the
   contract tests (environment-and-git.md §3).
5. Optional P1: apply the check_file_lines classifier fix (F3,
   unresolved.md).
