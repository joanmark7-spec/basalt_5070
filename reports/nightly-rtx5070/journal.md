# Nightly RTX 5070 — Journal

Mission: Basalt RTX 5070 Fork Overnight Engineering Mission.
All times UTC. Grade codes: A/B/C per mission §6.

## 2026-12-21 21:28 — START (Phase 1 priority: environment + git state)

- Mission received. Standing note: previous task (PLE A/B tooling, commits
  `d8b74db`/`a9ecee2`/`fa69ef2`) is complete and pushed to `fork/qwen4-5070`.
- Created work branch `nightly/rtx5070-optimization` from `qwen4-5070`
  (= `fa69ef20d989079bdfa322fe27f09852a691e3ed`), tree clean. Base branch
  will not be touched from here on (mission §2).
- Created `reports/nightly-rtx5070/` skeleton (mission §4 START).

### Phase A probes (all grade A, commands recorded in environment-and-git.md)

- Debian 13 (trixie), x86_64, Linux 6.1.190+, 2 vCPU (Xeon 2.6 GHz),
  **1.9 GiB RAM**, 20 GB workspace disk.
- **No GPU**: no `/dev/nvidia*`, no `nvidia-smi`. Owner hardware unavailable.
- Toolchain present: cmake 3.31.6, make 4.4.1, g++ 14.2.0, python 3.13.18,
  pytest 9.0.3, git. Bundled pwsh 7.4.6 at `/home/user/pwsh/pwsh`.
- Toolchain MISSING (mission §7.2 → these checks are NOT RUN): ninja, clang,
  clang-tidy, cppcheck, ruff, pyright, gh, PSScriptAnalyzer, shellcheck
  (previous `/tmp/shellcheck-v0.10.0` bundle is gone; mission §7.2 forbids
  installing tools).
- Network: github reachable (git fetch succeeded). Upstream
  `https://github.com/jesdga95/basalt` responds.
- Model pack (32.02 GiB) cannot fit in 20 GB disk → all model/GPU runs
  BLOCKED by environment (expected; mission §2).

### Phase B started

- `git remote -v`: `upstream` = https://github.com/jesdga95/basalt,
  `fork` = https://github.com/joanmark7-spec/basalt_5070.git.
  The mission's `<UPSTREAM_URL>` placeholder resolves to the configured
  `upstream` remote (recorded, not guessed).
- `git fetch upstream` exit 0, but the remote refspec is tag-only:
  `+refs/tags/v0.10.0:refs/tags/v0.10.0` → only tag `v0.10.0` is tracked.
  Upstream is REACHABLE (ls-remote HEAD = `main` @ `3573dd88…`).
- Repo is a SHALLOW clone (`.git/shallow` present) → classic
  merge-base divergence analysis may be unavailable; will use explicit
  fetch of `upstream/main` + tree/commit diff and record the limitation.

## NEXT

- Finish Phase B: fetch `upstream/main`, diff vs fork base, list divergences
  and risks in environment-and-git.md.
- Phase C: baseline build/tests. CUDA is `find_package(CUDAToolkit REQUIRED)`
  at CMakeLists.txt:85 → full configure BLOCKED here; check the CPU-verify
  stand (`scripts/verify-cpu.sh`, existing `build/cpu-verify-*`) as the
  runnable baseline.
- Phase D: contract audit (mission §3), starting with the Anthropic
  max_tokens floor question.

## 2026-12-21 — Phases B/C (completed, details in environment-and-git.md)

- Upstream divergence: merge-base `a4cfc94`; fork = 16 commits / 61 files /
  +5402 −19 over the base (13 pre-mission + 3 mission fix commits at the time
  of measurement, before the report commit); upstream `main` =
  `3573dd88f` (ls-remote), 7707 commits over the base. Overlap = 7 files
  (both sides changed): CMakeLists.txt, cmake/cpu_prefill_libs.cmake,
  cmake/presets/Windows.json, serve/handler_chat.py,
  serve/tests/test_concurrency.py, serve/tests/test_salty_api.py,
  src/kernels/cpu/expert_layout.cpp — sync risk HIGH; three of them are
  files this branch also touches (conflict-prone on the next sync).
- `scripts/verify-cpu.sh` exit 0 (13/13 + 12/12 checks). Full CMake
  configure BLOCKED: `find_package(CUDAToolkit REQUIRED)` at
  CMakeLists.txt:85, nvcc absent (main-cfg exit 1, /tmp/main-cfg.log).
- pytest remainder (before changes): 79 failed / 3356 passed / 58 skipped
  / 611.75 s (/tmp/pytest-rest.log); every failure root-caused (see
  audit.md §PRE-EXISTING).
- Batteries all exit 0: ps1-syntax 19, ple-ab 147, trace 81, bench-sh 43,
  analyzer OK, native 7.

## 2026-12-21 — Phase D/E: contract audit + Anthropic/Responses floor (P0)

- Contract: all 14 flags present in `data/flags.toml` (line refs in
  audit.md). Floor absent from the fork (grep) → reproduced first:
  3 regression tests RED with the exact owner symptom
  (`end=length`, "max tokens reached while thinking, no answer", tg=1).
- Fix (commit `90344bafd` [OWNER CONFIRM]): floor applied AFTER prepare in
  `_anthropic` and `_responses_prepare` — absent cap → min(rest, 4096);
  present 0<cap<2048 → min(max(cap,2048), room); explicit 0/-1 unchanged;
  OpenAI chat path exempt; overflow wording still quotes the raw cap.
  Two earlier designs were rejected (pre-prepare floor broke the
  context-overflow contracts: 400 on a one-token room and wrong caps in
  the 400 wording) — the final design keeps every overflow test green.
- Collateral: 8 tests that deliberately cut output with tiny caps were
  adapted guarantee-preserving (commit `b3efe9b63`) — cut points moved
  past the floor; all no-leak/finish/stop assertions unchanged.
- Full suite after: identical79 pre-existing failures (byte-for-byte
  same set, only ephemeral port numbers differ), 3359 passed (+3), 5945
  subtests. Contract tests: 3 passed + 4 subtests; test_context_overflow
  3 + 54; test_thinking_budget 44 + 29.

## 2026-12-21 — salty fix (commit `bc9d26c2d`)

- Root cause (grade A): `docs/fork-5070/*` worklogs polluted the docs
  search (TOP-8) AND shifted corpus idf (n = indexed sections), pushing
  the pinned "Settings" hit out of the top 8.
- Fix: LOW += "fork-5070/" + new SEARCH_SKIP keeps worklogs out of the
  index (read() unchanged); equivalence reference uses the same corpus
  definition. test_salty_api 18 passed / 57 subtests (was 1 failed).

## 2026-12-21 — Phases F/G/H/I

- F: pwsh 7.4.6 (`/home/user/pwsh/pwsh`) parses all 6 .ps1 files — 0
  errors (PS7 parser, target PS7). `windows-release-build.ps1` and
  `windows-rtx5070-validation.ps1` are NOT in the worktree, git history
  (all refs) or upstream → the mission-named scripts are missing
  artifacts; NOT RUN for them.
- G: GPU matrix B1..B7 BLOCKED (no basalt-bench binary — configure
  BLOCKED; no GPU; no model pack). CPU microbench grade B (medians of 15
  reps × 40, serve prompt encode): see tests-and-benchmarks.md.
- H: self-review of the branch diff (qwen4-5070...HEAD) — see audit.md.
- I: final full suite run + secrets scan of the whole PR diff — no
  matches for token/key/password patterns; tracked tree clean.

## NEXT

- Fill remaining report sections, commit reports, push
  `nightly/rtx5070-optimization`, open the PR (Phase J).
