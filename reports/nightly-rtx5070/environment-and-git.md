# Environment and Git state

## 1. Environment (Phase A, grade A — commands run in sandbox)

| Item | Value | Command / evidence |
|---|---|---|
| OS | Debian GNU/Linux 13 (trixie), kernel 6.1.190+, x86_64 | `uname -a`, `/etc/os-release` |
| CPU | Intel Xeon @ 2.60 GHz, **2 cores** | `grep "model name" /proc/cpuinfo; nproc` |
| RAM | **1.9 GiB total** (1.5 GiB available at probe) | `free -h` |
| Disk | 20 GB JuiceFS on `/home/user` (2% used at probe) | `df -h /home/user` |
| GPU | **absent** — no `/dev/nvidia*`, no `nvidia-smi` | `ls /dev/nvidia*; command -v nvidia-smi` |
| cmake | 3.31.6 | `cmake --version` |
| make | GNU Make 4.4.1 | `make --version` |
| g++/gcc | Debian 14.2.0 | `g++ --version` |
| python | 3.13.18, pytest 9.0.3 | `python3 --version; python3 -m pytest --version` |
| pwsh | 7.4.6 (bundled at `/home/user/pwsh/pwsh`, not on PATH) | `/home/user/pwsh/pwsh -Command '$PSVersionTable.PSVersion'` |
| git | present (version in `git --version`) | — |
| Network | github.com reachable (`git fetch upstream` exit 0) | see Phase B |
| Locale/tz | UTC at probe (mission runs overnight) | `date` |

### Missing tools → checks marked NOT RUN (mission §7.2, no installing)

| Tool | Consequence |
|---|---|
| nvcc / CUDA toolkit (owner has CUDA 13.5 at `D:\LLM\CUDA`) | Full CMake configure+build BLOCKED (`find_package(CUDAToolkit REQUIRED)`, CMakeLists.txt:85); all GPU tests/benchmarks NOT RUN |
| ninja | configure with Ninja generator NOT RUN (make available instead) |
| clang, clang-tidy, cppcheck, ruff, pyright, PSScriptAnalyzer | those static checks NOT RUN |
| shellcheck (previous `/tmp` bundle gone) | shellcheck NOT RUN |
| gh | PR creation via CLI NOT RUN (will use API with existing credentials if needed, without printing them) |
| cmd.exe / Windows | `test-bench-bat.bat`, Windows PS 5.1 NOT RUN |
| Model pack 32.02 GiB | cannot fit in 20 GB disk → no model load, no real inference, EVER (mission §2: performance claims need target GPU) |

## 2. Git state (grade A)

- Repo: `/home/user/qwen4-5070-runtime`, shallow clone of
  `joanmark7-spec/basalt_5070` (work repo for this sandbox).
- Remotes:
  - `fork`   = https://github.com/joanmark7-spec/basalt_5070.git (fetch+push)
  - `upstream` = https://github.com/jesdga95/basalt (fetch-only usage;
    mission `<UPSTREAM_URL>` placeholder resolves to this configured remote)
- Base branch `qwen4-5070` = `fa69ef20d989079bdfa322fe27f09852a691e3ed`
  (pushed to `fork`; contains prior review fixes, see docs/fork-5070/UNIFIED_REPORT.md §9а–§9д).
- Work branch `nightly/rtx5070-optimization` created from `qwen4-5070`
  at mission start; all mission commits go here only (mission §2:
  no changes to base branch, one PR, no force-push/history rewrite).
- Upstream tracking: remote refspec is TAG-ONLY
  (`+refs/tags/v0.10.0:refs/tags/v0.10.0`) → only `v0.10.0` is fetched by
  default. Upstream HEAD (`main`) = `3573dd88fea7f59d72d5eca30bc0d20fd42c557c`
  (via `git ls-remote --symref upstream HEAD`).
- Baseline upstream release per repo history: Basalt **v0.10.0** (`a4cfc94`
  recorded in earlier audits; verify against tag object in Phase B).

## 3. Upstream diff (Phase B, grade A)

- Explicit fetch done at Phase B (fetch-only; upstream never pushed).
  Upstream `main` (ls-remote) = `3573dd88fea7f59d72d5eca30bc0d20fd42c557c`;
  merge-base with the fork = `a4cfc94` (repo history labels it
  "Basalt 0.10.0"; baseline per earlier audits).
- Fork over merge-base: **16 commits, 61 files, +5402 −19** (13 prior
  commits incl. the PLE A/B task + 3 mission fix commits at measurement
  time). Upstream over merge-base: **7707 commits** (v0.10.0 → main is a
  very long stretch).
- Overlap (files changed on BOTH sides) — **7 files, sync risk HIGH**:
  `CMakeLists.txt`, `cmake/cpu_prefill_libs.cmake`,
  `cmake/presets/Windows.json`, `serve/handler_chat.py`,
  `serve/tests/test_concurrency.py`, `serve/tests/test_salty_api.py`,
  `src/kernels/cpu/expert_layout.cpp`.
  Three of them are files this branch also edits (floor fix, salty fix) →
  expect conflicts on the next upstream sync; resolve in favour of the
  contract tests, not the upstream wording.
- Limitation recorded: clone is shallow and the upstream remote refspec
  is tag-only; `upstream/main` is available as a fetched object but not
  as a tracking ref — re-fetch explicitly on the next sync.

## 4. Baseline build (Phase C)

- `scripts/verify-cpu.sh` exit **0** — 13/13 + 12/12 checks
  (/tmp/verify-cpu-baseline.log). This is the runnable CPU baseline.
- Full configure: `cmake -S . -B /tmp/main-cfg` exit **1** —
  `find_package(CUDAToolkit REQUIRED)` (CMakeLists.txt:85) with no nvcc
  → BUILD BLOCKED in sandbox (expected; owner has CUDA 13.5).
- `BASALT_MODELS=qwen4exp` and the `WERROR`/`BUILD_TESTING` options were
  verified in source during the prior task (defaults OFF); no build
  options were changed by this mission.

## 5. Branch/PR state

- Work branch: `nightly/rtx5070-optimization` (base `qwen4-5070` untouched).
- Commits for this mission: `90344bafd` (floor, [OWNER CONFIRM]),
  `b3efe9b63` (collateral test adaptations), `bc9d26c2d` (docs search),
  plus the report commit (see runbook).
- PR: **https://github.com/joanmark7-spec/basalt_5070/pull/1** (Phase J),
  base `qwen4-5070`, head `nightly/rtx5070-optimization`, state open.
