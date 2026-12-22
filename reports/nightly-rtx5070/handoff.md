# A7 — Handoff: Basalt RTX 5070 fork (Part A, repository-only)

## 1. Identities (all grade A, commands run this session)

| Item | Value |
|---|---|
| Start SHA (A0 head, PR #1 head then) | `cd7cf76417ab8bea22c9a5daa0c559e0eb713abd` |
| End SHA | the commit that adds this file — its SHA is the branch head right after push #2, recorded in the session's final message (§2) |
| Branch | `nightly/rtx5070-optimization` (only branch worked on) |
| `refs/remotes/upstream/main` | `ddeec9a1afbad838c5af2d14dbd84dae3260e474` (fetched at A0, exit 0) |
| qwen4-5070 (PR base, NEVER changed) | `fa69ef20d989079bdfa322fe27f09852a691e3ed` |
| merge-base(HEAD, upstream/main) | `a4cfc94f798402d9895a55a68fdd3fafcc6ec429` |
| **a4cfc94 resolution** | annotated tag `v0.10.0` = tag object `cad2bacda0aa37ff0b4276546ebbce1ceda7e03a` ("Basalt 0.10.0") → derefs to commit `a4cfc94f7…` = the merge-base |
| Ahead/behind | `qwen4-5070...upstream/main` = 13 / 7799; nightly over base = 9 (A0: 5 + A2/F3/A4/F4); `a4cfc94..HEAD` = 22 |
| PR | #1 https://github.com/joanmark7-spec/basalt_5070/pull/1 — open, base `qwen4-5070`, never retargeted/closed |

## 2. PUSH_MODE = **PUSHED** (evidence)

- Push #1 (A0.7, after A6c): `git push fork nightly/rtx5070-optimization` → **exit 0**,
  non-force fast-forward `cd7cf7641..f5172436e`; `git ls-remote fork
  refs/heads/nightly/rtx5070-optimization` = `f5172436e445ac238a204a894df77cb19311f243`.
- Push #2 delivers this handoff commit itself; its remote head is recorded in the
  session's final message (also a non-force fast-forward; any failure would flip this
  section's mode to PATCHES and inline the files instead).
- Never pushed: `qwen4-5070`, upstream remote, any force, any rebase. PR #1 untouched
  beyond the head advancing with this branch.

## 3. Final repository state

- `git status --porcelain` at handoff time: **empty (clean tracked tree)** —
  re-checked immediately before the final push (grade A).
- No `MERGE_HEAD`, no in-progress operations. Worktrees: main clone (branch),
  `wt-upstream` @ `ddeec9a1a`, `wt-base` @ `fa69ef20d` (both pristine: status empty,
  diff empty); the F5 trial worktree was removed.

### Commits added by this mission (start → end)

| Commit | Task | Files |
|---|---|---|
| `412a77744` | A2 max_tokens contract rework | `serve/handler_chat.py`, `serve/tests/test_thinking_budget.py`, new `serve/tests/test_max_tokens_contract.py` (+228/−39) |
| `ff524270a` | A3-F3 classifier | `tools/check_file_lines.py` (+2/−1) |
| `eee8358a2` | A4 preset fix `[OWNER CONFIRM]` | `cmake/presets/Windows.json` (+2/−3) |
| `6b5a4e7bc` | A3-F4 Windows scripts | new `scripts/windows-release-build.ps1`, new `scripts/windows-rtx5070-validation.ps1`, `scripts/tests/test-ps1-syntax.ps1` (+622/−1) |
| `695a9289f` | A1 reports | new `reports/nightly-rtx5070/original-upstream-audit.md`, new `…/upstream-delta.md` (+136) |
| `2a64004ee` | A5 | new `reports/nightly-rtx5070/model-compatibility.md` (+37) |
| `91f217609` | A6 | new `reports/nightly-rtx5070/optimization-plan.md` (+62) |
| `0100271d4` | A6b + A6 row-3 fix | new `reports/nightly-rtx5070/windows-rtx5070-runbook.md`, `…/optimization-plan.md` (+173/−1) |
| `f5172436e` | A6c | new `reports/nightly-rtx5070/owner-results-template.md` (+146) |
| (this file) | A7 | new `reports/nightly-rtx5070/handoff.md` |

One logical change per commit; no force, no rebase, no reset, no `git clean`.

## 4. Per-worktree dependency comparison (grade A: install logs, exit 0 each)

All three manifests are `pyproject.toml` + `pytest.ini` (no `requirements*.txt`);
per-worktree venvs at `/home/user/venvs/{fork,upstream,base}` (`--system-site-packages`),
declared pins installed per worktree (recorded command + exit 0):

| Package | fork declared/installed | base declared/installed | upstream declared/installed |
|---|---|---|---|
| pillow | 12.3.0 ✓ | 12.3.0 ✓ | **13.0.0** ✓ (upstream differs by declaration) |
| numpy | 2.5.3 ✓ | 2.5.3 ✓ | 2.5.3 ✓ |
| markupsafe / regex / pyyaml / pypdf | pinned ✓ each | pinned ✓ each | pinned ✓ each |

Environment finding (recorded, pins unchanged): numba 0.66.0 wants `numpy<2.5`
against declared 2.5.3 — pip warning only, exit 0.

## 5. Raw test counts — baseline vs after (numbers only from the raw logs)

**Baseline (pre-A2-rework code = tree `cd7cf7641`):**
- Overnight full suite, exactly as written into the committed report
  `reports/nightly-rtx5070/tests-and-benchmarks.md` from its raw log at the time
  (that log did not survive the sandbox instance): **78 failed, 3359 passed,
  58 skipped, 5946 subtests, 586.71 s, exit 1**, command
  `pytest -q serve/tests tools --ignore=tools/quality_suite/test_score.py -p no:randomly`.
  The 78 bucketed as doctor 34 + documents 22 + parts 3 + check_file_lines 1
  (+ subtest instances); `audit.md` root-caused the first three as **environment**
  (no `uv`, `pypdf` missing, JuiceFS `[Errno 22]`, safetensors missing), and
  check_file_lines 1 is what A3-F3 fixed.
- Collection measured this session on a temp worktree at `cd7cf7641`:
  **3477 tests collected** (grade A; worktree removed afterwards).
- A session-start confirmation run of the same suite (pre-A2) **hung** at 79% in a
  spawned-child deadlock (child pytest `futex_wait_queue`, 0 CPU, parent `do_wait`);
  the agent stopped it. Reported as a hung run, NOT as counts — the overnight
  numbers above are the baseline.

**After (this mission's changes, raw logs this session):**

| Run | Result | Log |
|---|---|---|
| A2 contract + thinking budget | **46 passed, 85 subtests, exit 0** | in-session |
| A2 collateral (context_overflow, responses, server, concurrency, dialects ×2, inkling2) | **238 passed, 2 skipped, 305 subtests, exit 0** | in-session |
| F2 salty after fix | **18 passed, 57 subtests, exit 0** | `/tmp/f2-after.log` |
| F3 check_file_lines test (with new scripts staged) | **15 passed, exit 0** | `/tmp/f3-recheck.log` |
| F4 ps1-syntax battery (AST of both new scripts + verify-model smoke) | **21 passed, 0 failed, exit 0** | `/tmp/ps1-battery.log` |
| A2 fixed-fork probe (2×54 subtests) | exit 0, floor 1/2047 → cap 2048, absent = 3840 = upstream | `/tmp/probe-fork-fixed.log` |
| F5 trial merge | exit 1 → 1 conflict (Windows.json),8/9 auto-merged; resolution proven; worktree removed | in-session |
| `cmake --list-presets=all` | **exit 0** (Linux include parsed; Windows.json JSON-valid — schema check owner-side) | `/tmp/list-presets.log` |
| Full suite **after** A2 (tree as pushed, raw `/tmp/after-full-pytest.log`) | **4 failed, 3418 passed, 58 skipped, 6021 subtests, 540.22 s, EXIT=1** — all 4 in `tools/convert/test_parts.py` (3 direct + 1 SUBFAILED `tail_empty`); reproduced standalone: `4 failed, 17 passed, 1.57 s`; that file is untouched by this mission (OSError on this filesystem = pre-existing/environment) | `/tmp/after-full-pytest.log`, `/tmp/parts-rerun.log` |
| Collection: baseline `cd7cf7641` vs after `f5172436e` | **3477 → 3479 collected (+2 = A2's `test_max_tokens_contract.py`)** | temp worktree + `--collect-only`, both exit 0 |

Baseline → after delta (raw): failed 78 → 4, passed 3359 → 3418, subtests
5946 → 6021, skipped 58 → 58 (unchanged). The drop is explained, not claimed as
a code win: (a) `pypdf` and the other declared pins were installed into the venvs
at A0 (exit 0 each — the `audit.md` environment bucket), (b) A3-F3 fixed the
check_file_lines failure, (c) the doctor/documents environmental buckets now pass.
The residual 4 failures reproduce standalone in `tools/convert/test_parts.py`,
which this mission never touched.

Skipped items: the2 `2 skipped` in the collateral run and the 58 `skipped`
printed by both full-suite runs (identical count); nothing else was skipped or
suppressed this mission. Forbidden suppressions: none used.

## 6. Per-task statuses

| Task | Status | Note |
|---|---|---|
| A0 | DONE (grade A) | PR #1 open @ `cd7cf7641…`; SHAs recorded §1; A0.7 push = §2 |
| A2 | DONE (commit `412a77744`) | contract per spec points 1–7; tests green (§5) |
| A3-F2 | DONE (verified this session) | no new commit needed — root fix already in `bc9d26c2d`; evidence below §8 |
| A3-F3 | DONE (`ff524270a`) | before/after table in the commit body; no exclusion list — extension classification only |
| A3-F4 | DONE (`6b5a4e7bc`) | **not executed** (no GPU/Windows in sandbox): static review + pwsh 7.4.6 parser OK + battery 21/21 |
| A3-F5 | DONE | overlaps recomputed (9 files); trial merge in temp worktree; upstream available → not blocked |
| A4 | DONE (`eee8358a2`) | defect proven (upstream `1d42575be` quote + fork file); `cmake --list-presets=all` exit 0; `presets/qwen4-5070.json` untouched |
| A1 | DONE (`695a9289f`) | both reports, size-limited |
| A5 | DONE (`2a64004ee`) | component + mechanism grades with file:line |
| A6 | DONE (`91f217609` + row-3 fix in `0100271d4`) | hypotheses only; existing mechanisms dropped |
| A6b | DONE (`0100271d4`) | R0–R11, scripts PRIMARY/FALLBACK, flag citations |
| A6c | DONE (`f5172436e`) | empty tables incl. pre-registration + both medians + deferred markers |
| A7 | DONE (this file) | + final message |

## 7. The 2048-floor divergence (deliberate, owner-visible)

Fork behavior after `412a77744` (grade A — contract matrix + probe, both endpoints,
stream and non-stream):

- **absent / null / non-explicit** → full context (cap = room, e.g. 3840 at CTX 4096)
  = **upstream-identical**; the old `OUTPUT_FLOOR_ABSENT = 4096` is gone.
- **explicit** `max_tokens`/`max_output_tokens` that is an `int`, not `bool`, in
  `(0, 2048)` → floored to `min(2048, available)` (Claude Desktop's `max_tokens: 1`
  ping gets a real2048-token budget instead of a1-token stall). ≥2048, ≤0, bool, other
  types, overflow → unchanged (400s byte-identical to upstream).
- **`[OWNER CONFIRM]`:** the owner's old local patch (`None → 4096`) is *outside the
  repo* and untouched; its removal from local setups is the owner's call.

## 8. A3-F2 evidence (reported per contract)

- `git show bc9d26c2d --stat` = only `serve/docs_api.py` + `serve/tests/test_salty_api.py`
  (zero `docs/fork-5070/` files touched; 10 tracked files present, listed in-session).
- `DocsIndex(DOCS).read("fork-5070/AUDIT.md")` = 15643 chars (direct path works).
- Link scan: **0** local links touching `fork-5070` in either direction → none broken
  (the pages are standalone; nothing links to or from them).
- Before/after reproduction (in-memory): with `SEARCH_SKIP` unset the pinned KV hit
  drops out of top-8 via **idf drift** (fork pages were never literally in top-8 for
  that question); with the fix the pinned hit is back. Root cause matches the original
  description — **no discrepancy to report**.
- `test_salty_api` = 18/18 (exit 0).

## 9. LoRA — OUT OF SCOPE (never port)

No LoRA items exist in the current upstream delta (0 files by name; `--grep=lora`
matched only a non-feature body mention — `upstream-delta.md` §5). Standing rule:
PR #3620, PR #3919, ReGo2552 and any future LoRA work are **not** implemented, ported,
benchmarked or modified here — separate future project.

## 10. A5 mechanisms → runbook experiments

All four mechanisms **EXISTS (A)**: prefill batch ≠ `--prefill` flag
(`cache_fill.cpp:184-238`, `kv_batch.hpp` vs `flags.toml:278`), expert placement ≠
resident budget (`model_file.hpp:129` + `expert_layout.cpp` vs `flags.toml:395` +
`device.hpp:49,72`), CUDA graph capture (`graph.hpp:45,80-81`, `window_sync.hpp:39-41`),
async expert prefetch (`expert_source.hpp:177,585`, `pool.hpp:223-236`).

**X7–X9 all made the runbook** (each has both A5 mechanism and parser confirmation):
X7 `--prefill auto:N` (`flags.toml:278-280`), X8 `--prefill-cpu-share` (`:371-372`),
X9 `--pool-workers`/`--pool-affinity p-cores` (`:382`, `:384`). Experiments X1–X6 are
in the runbook's index as planned R7/R8/R10 procedures; X5 (ncu) is owner-side only
(external tool, UNVERIFIED by agent).

## 11. `[OWNER CONFIRM]` items and risks (complete list)

`[OWNER CONFIRM]`:
1. Removal of the owner's local `None → 4096` patch (outside repo — untouched).
2. A4 commit `eee8358a2` (preset fix) — flagged in its subject for owner sign-off.
3. Target pack identity/size/SHA (`Swift-Qwen4-35B-A3B-NVFP4.basalt`, size example
   `34330883482`, SHA `e8b3afdd…` from the card) — verify in runbook R3.
4. R0b: the owner's existing **8085** server args vs `presets/qwen4-5070.json` rows.
5. R6: `-VramThresholdMiB` choice from the R5 idle median.
6. BASELINE.md B7 `--pool-affinity pcores` vs parser `p-cores` (`flags.toml:384`) —
   parser wins in the runbook; the doc row is stale [OWNER CONFIRM].
7. BASELINE.md §0 `cmake --workflow … -DBASALT_MODELS=…` vs `cmake --workflow` taking
   no `-D` (grade A: root `CMakePresets.json`) — doc left unedited, outside file list.
8. X1 ladder points (runbook R8 pre-registration card).
9. Whether the target pack ships vision weights (A5 row).

Risks:
- Upstream is **7799 commits** ahead; the F5 trial merge shows **1 conflict**
  (`cmake/presets/Windows.json`, structural; proven strict-superset resolution). No
  merge was performed into `qwen4-5070` or the nightly branch — merging upstream is a
  deliberate future owner decision.
- Nine files now overlap fork∩ upstream (`upstream-delta.md` §2) — future merges must
  re-check each.
- Sandbox has **no GPU/Windows**: F4 scripts, the runbook and all benchmarks are
  validated statically only (pwsh parser, battery, JSON, cmake list-presets).
- `nvidia-smi`/`ncu`/`vswhere` behavior is UNVERIFIED by agent; scripts resolve fields
  at runtime and print `UNAVAILABLE` rather than guessing.
- The session-start baseline confirmation run hung (spawn deadlock) and was stopped;
  baseline numbers come from the committed overnight report + a `--collect-only`
  measurement at `cd7cf7641` (§5). The full post-A2 run finished: 4 residual
  failures, all pre-existing in `tools/convert/test_parts.py` (reproduced
  standalone). No number in this file is estimated.

## 12. Safe owner steps (never destructive)

```bat
git fetch fork
git merge --ff-only fork/nightly/rtx5070-optimization   (or: git pull --ff-only fork nightly/rtx5070-optimization)
```
Fast-forward only — if it ever refuses, STOP and ask; never force, never rebase, never
merge into `qwen4-5070`. Review via PR #1. Do not push upstream.

## 13. Owner verification checklist (explicit)

1. `git log --oneline cd7cf7641..` shows exactly the commits in §3; `git status` clean.
2. Run the full test suite on the owner's PC: expect the §5 "after" counts
   (contract46, collateral238+2skip, salty18, check_file_lines15, ps1 battery21).
3. `cmake --list-presets=all` on **Windows** (schema-validates `Windows.json` after A4).
4. Build via runbook R2 (`cmake --workflow --preset qwen4-5070`).
5. Pack verify R3 (size/SHA vs card).
6. A2 live check on GPU: explicit `max_tokens:1`/`2047` → cap 2048 end_turn; absent →
   full context; `0`/`-1`/bool/`"abc"` → 400 unchanged (contract test file repeats this).
7. Confirm or reject the `[OWNER CONFIRM]` list in §11 (esp. #1 and #2).
8. Execute runbook R0–R11 (R10 minimal path if time-boxed) and fill
   `owner-results-template.md`.
9. Decide the upstream-merge future (F5 evidence in `upstream-delta.md` §3).
10. LoRA stays untouched (§9).
