# A1 — Upstream delta: `a4cfc94` → `upstream/main` (`ddeec9a1a`)

Range: merge-base `a4cfc94f798402d9895a55a68fdd3fafcc6ec429` (Basalt v0.10.0) to
`ddeec9a1afbad838c5af2d14dbd84dae3260e474`. **7799 commits, 961 changed files**
(`git rev-list --left-right --count`, `git diff --name-only`, both exit 0, grade A).
Size-limited: directory-level table + the fork-relevant subset, not a per-commit list.

## 1. Delta table — changed files by top-level directory

| Directory | Files | Share |
|---|---|---|
| `src/` | 428 | 44.5% |
| `docs/` | 146 | 15.2% |
| `tests/` | 132 | 13.7% |
| `serve/` | 107 | 11.1% |
| `include/` | 90 | 9.4% |
| `tools/` | 32 | 3.3% |
| `cmake/` | 10 | 1.0% |
| `.github/` | 5 | 0.5% |
| root files (`CMakeLists.txt`, `pyproject.toml`, `pytest.ini`, `uv.lock`, `conftest.py`, `README.md`, `Dockerfile`, `CONTRIBUTING.md`, `THIRD_PARTY_LICENSES`, `.gitattributes`, `data/`) | 11 | 1.1% |
| **total** | **961** | |

Tip of the delta (recent subjects, grade A): `ddeec9a1a` museglimmer vision/cuBLAS,
`389e346ae` mistral5 expert rounding, `69c1f4766` STQ PAIR1 AVX2,
`e32af24e3` qwen4exp async PLE overlap with layer 0.

## 2. Fork ∩ upstream overlap (recomputed this session)

Files changed on **both** sides (`comm -12` of the two `a4cfc94..X --name-only`
lists): **9** — was 7 in the prior sync; new pairs: `serve/tests/test_responses.py`,
`tools/check_file_lines.py`.

| File | Fork side | Upstream side |
|---|---|---|
| `CMakeLists.txt` | AVX2-only / test wiring (base branch) | 961-file delta churn (auto-merged in trial) |
| `cmake/cpu_prefill_libs.cmake` | pool/AVX2 changes | churn (auto-merged) |
| `cmake/presets/Windows.json` | A4 `eee8358a2`: dropped the broken `toolset` line | `1d42575be`: dropped the same line (see §3) |
| `serve/handler_chat.py` | A2 floor contract `412a77744` + earlier floor work | unrelated hunks (auto-merged) |
| `serve/tests/test_concurrency.py` | fork adaptations | churn (auto-merged) |
| `serve/tests/test_responses.py` | fork adaptations | churn (auto-merged) |
| `serve/tests/test_salty_api.py` | `bc9d26c2d` SEARCH_SKIP fix | churn (auto-merged) |
| `src/kernels/cpu/expert_layout.cpp` | fork AVX2 layout work | churn (auto-merged) |
| `tools/check_file_lines.py` | F3 `ff524270a`: `.ps1`/`.bat` → SOURCE | adds `.webm` to DATA (different hunk) |

## 3. Trial merge (F5) — TEMP worktree, never into qwen4-5070 or nightly

`git worktree add /home/user/wt-trial upstream/main --detach` then
`git merge --no-ff nightly/rtx5070-optimization` (both exit 0; merge exit **1**):

- **8 of 9** overlap files auto-merged (`CMakeLists.txt`, `cpu_prefill_libs.cmake`,
  `handler_chat.py`, `test_concurrency.py`, `test_responses.py`, `test_salty_api.py`,
  `expert_layout.cpp`, `check_file_lines.py`).
- **1 conflict: `cmake/presets/Windows.json`** — structural, not semantic: the fork's
  `qwen4-5070` preset block sits adjacent to the `release` block upstream edited.
  Resolution proven in the temp worktree only: the nightly side's `release` preset
  dict is **exactly equal** to upstream's (verified `==` in Python; `toolset` key
  absent on both) plus the fork's `qwen4-5070` configure/build presets — i.e. a
  strict superset of upstream's file. Committed only as the temp trial commit
  `2cc18f4f0`, then the worktree was removed (`git worktree remove --force`, exit 0).
- Upstream was **available** — F5 is not blocked.

## 4. `1d42575be` — the proven preset defect (used by A4)

`build(windows): drop unexpanded $env{CUDA_PATH} toolset from Windows preset`
(in upstream/main, NOT in the fork before A4). Commit message (Grade B, quoted from
git): CMake does not macro-expand `toolset.value`, so `cuda=$env{CUDA_PATH}` reached
`CMAKE_GENERATOR_TOOLSET` verbatim and failed `basalt_check_build_tools()`; without
it VS uses its installed CUDA integration and `cmake/requirements.cmake` falls back
to `$ENV{CUDA_PATH}`. Fixes #3785. A4 applied the identical change on the fork as a
separate `[OWNER CONFIRM]` commit.

## 5. LoRA / ReGo — OUT OF SCOPE (never port)

Checks over this delta (grade A): **0** changed files with `lora` in the path
(`grep -ci lora` over the 961-file list → 0); `git log --grep=lora -i` matches only
one non-feature commit (`2e58a31b3`, body mention); no `ReGo` subject matches;
subjects mentioning `#3919` → none, `#3620` → one unrelated kernel commit body hit.

**Standing rule:** any LoRA work — including PR #3620, PR #3919, ReGo2552, and any
future upstream LoRA item — is **OUT OF SCOPE**: do not implement, port, benchmark or
modify it in this fork; it is a separate future project. If a future delta contains
LoRA rows, they are marked `OUT OF SCOPE` in this table and never ported.
