# Tests and benchmarks

Per mission §7.6: exact command, exit code, pass/fail counts, errors found
(root cause + fix commit + re-run), NOT RUN with reason. Every exit code read
immediately after the command.

## Baseline (before any change, grade A)

| Command | Exit | Result |
|---|---|---|
| `scripts/verify-cpu.sh` | 0 | 13/13 + 12/12 checks |
| `cmake -S . -B /tmp/main-cfg` | 1 | BLOCKED — no nvcc (CMakeLists.txt:85 REQUIRED) |
| `python3 -m pytest -q serve/tests tools --ignore=tools/quality_suite/test_score.py -p no:randomly` | 1 | 79 failed / 3356 passed / 58 skipped / 611.75 s (/tmp/pytest-rest.log) — all 79 root-caused, see audit.md |
| ps1-syntax battery | 0 | 19 checks |
| ple-ab battery | 0 | 147/147 |
| trace battery | 0 | 81 checks |
| bench-sh battery | 0 | 43 checks |
| analyzer battery | 0 | OK |
| native battery | 0 | 7 checks |

## After each change (Phase E)

| Change | Command | Exit | Result |
|---|---|---|---|
| Floor written test-first | `pytest -k "floor or finishes"` (pre-fix) | 1 | **3 failed** with the exact contract symptom (grade A reproduction) |
| Floor final design (post-prepare) | same (post-fix) | 0 | 3 passed + 4 subtests |
| context-overflow contracts | `pytest serve/tests/test_context_overflow.py` | 0 | 3 passed + 54 subtests |
| thinking budget suite | `pytest serve/tests/test_thinking_budget.py` | 0 | 44 passed + 29 subtests |
| 8 collateral adaptations | affected 6 files | 0 | 233 passed + 251 subtests at that step |
| salty fix | `pytest serve/tests/test_salty_api.py` | 0 | 18 passed + 57 subtests (was 1 failed) |

## Final verification (Phase I, grade A)

- Full suite after ALL changes (including the salty fix):
  `python3 -m pytest -q serve/tests tools
  --ignore=tools/quality_suite/test_score.py -p no:randomly` →
  **78 failed / 3359 passed / 58 skipped / 5946 subtests / 586.71 s**,
  exit 1 (/tmp/pytest-final.log). Set-diff against the baseline:
  **no new failing test**; the only removals are `test_salty_api` (fixed,
  F2) and ephemeral-port instances of the pre-existing doctor env
  failure. The 78 = doctor 34 + documents 22 + parts 3 +
  check_file_lines 1 (FAILED calls) + their subtest instances — every
  bucket root-caused in audit.md, all pre-existing. The +3 passed over
  the original baseline are the floor contract tests.
- Secrets scan over `git diff qwen4-5070...HEAD`: no matches
  (ghp_/github_pat_/sk-/AKIA/PRIVATE KEY/password/api_key/Bearer).
- Tracked tree clean at report time; no changes to base `qwen4-5070`.

## CPU microbenchmarks (grade B only, mission §2)

CPU-only sandbox numbers — NOT model performance, NOT a GPU claim.
Workload: `Service.encode_prompt` (the serve hot path) for the target
preset's chat template; ByteTokenizer; 3 warmups, then 15 reps × 40
renders, **median of per-rep means** (medians, never bests):

| Workload | Prompt tokens (last) | Median ms/render | Min–Max ms |
|---|---|---|---|
| short, 1 turn, no tools | 798 | **0.903** | 0.790–1.066 |
| long, 10 turns, no tools | 5136 | **4.763** | 4.468–5.696 |
| long, 10 turns + tools | 6204 | **5.355** | 5.163–6.351 |

Environment: Debian 13 sandbox, 2 × Xeon 2.6 GHz, 1.9 GiB RAM, Python
3.13.18. Repro: inline script recorded in the journal (uses
`serve.frontend.ChatTemplate.from_file`, `Service.encode_prompt`).

GPU/kernel performance: **HARDWARE VALIDATION REQUIRED** — the B1..B7
matrix (`scripts/bench-5070.sh`) needs `bin/basalt-bench` (configure
BLOCKED without nvcc), the 32.02 GiB model pack (does not fit the 20 GB
disk) and an SM120 GPU. No performance number in this report comes from
the target hardware.

## NOT RUN registry

| Check | Reason |
|---|---|
| Full CUDA configure/build/test | no nvcc/CUDAToolkit in sandbox (CMakeLists.txt:85 REQUIRED) |
| Model load / inference / GPU benchmarks (B1..B7) | no GPU, no model pack (disk), mission §2 |
| shellcheck | tool missing, installing forbidden (§7.2) |
| clang-tidy / cppcheck / ruff / pyright / PSScriptAnalyzer | tools missing |
| test-bench-bat.bat, Windows PS 5.1 | no cmd.exe / Windows |
| `windows-release-build.ps1`, `windows-rtx5070-validation.ps1` parse | files absent from worktree, all git refs and upstream (finding F4) |
| ninja generator configure | ninja missing (make used instead) |
| PLE real-output bench (`ple-ab.ps1` end-to-end) | pwsh script needs a real basalt-bench run — GPU/model BLOCKED (bash-side parser battery 147/147 did run) |
