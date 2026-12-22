# A7 — Handoff: Basalt RTX 5070 fork (Part A, repository-only)

## 1. Identities (command-verified: git commands run this session, exit 0)

Evidence-grade scheme used for every CODE claim in this file and in
`model-compatibility.md` / `optimization-plan.md` (restored by the corrective pass):
**A** = covered by a test actually run during this mission (logs retained under
`/home/user/evidence-logs/`); **B** = code path found, not runtime-tested — the grade
static discovery alone earns; **C** = not found or unclear. Git/command facts above
are labelled *command-verified* rather than "grade A" so the two axes never mix.

| Item | Value |
|---|---|
| Start SHA (A0 head, PR #1 head then) | `cd7cf76417ab8bea22c9a5daa0c559e0eb713abd` |
| Push history (reconstructed from git `cd7cf7641..148f45678ffa59047b51d005505bcac0f9057123`, not from labels; full per-push bullets in §2) | Pushes **#1–#4, #6, #8** = substantive content pushes (earlier documentation/code commits: A2–A7, corrective passes, audit fixes). Record-only commits inside #1–#8: push **#5** `41dda91ccecea5278514696eb844b44e60ded8e7`, push **#7** `a9bf04da836da544ceb0ecc9821bacdf8a1600ad`. Push **#9** = SHA-record-only `aeaee8a792b89f48bb71addbbc265aae9e5a522d`. Push **#10** = substantive: `caf267e76f065ab3a83c11a13d80ea3fae76649c` (handoff updates) + `5165f3fa5cabe40a06ddb4e20c98f0743374e860` (optimization-plan updates). Push **#11** = SHA-record-only `148f45678ffa59047b51d005505bcac0f9057123`. **Range note:** the reconstruction ends at `148f45678ffa59047b51d005505bcac0f9057123` (push #11); the current handoff correction `b26e9cf44e806efd56cd804326f2f24694f55d0c` is a subsequent commit on top of this historical range — not part of it, not assigned a push entry here (later correction commits likewise) |
| Latest substantive optimization-plan commit before this fix | `5165f3fa5cabe40a06ddb4e20c98f0743374e860` (plan row 6 → `DEFERRED / UNMEASURED`) |
| Previously verified SHA-record commit | `148f45678ffa59047b51d005505bcac0f9057123` (push #11; independently verified after that push: `ls-remote` + PR `headRefOid` match) |
| Branch head (command-verified) | Pre-fix branch HEAD — exact SHA recorded in §2. Current HEAD is verified externally after this push with `git ls-remote` and the authenticated GitHub PR REST API and reported in the final verification result; it is intentionally not embedded in this commit (a file cannot contain the SHA of the commit that holds it) |
| Branch | `nightly/rtx5070-optimization` (only branch worked on) |
| `refs/remotes/upstream/main` | `ddeec9a1afbad838c5af2d14dbd84dae3260e474` (fetched at A0, exit 0) |
| qwen4-5070 (PR base, NEVER changed) | `fa69ef20d989079bdfa322fe27f09852a691e3ed` |
| merge-base(HEAD, upstream/main) | `a4cfc94f798402d9895a55a68fdd3fafcc6ec429` |
| **a4cfc94 resolution** | annotated tag `v0.10.0` = tag object `cad2bacda0aa37ff0b4276546ebbce1ceda7e03a` ("Basalt 0.10.0") → derefs to commit `a4cfc94f7…` = the merge-base |
| Ahead/behind | `qwen4-5070...upstream/main` = 13 / 7799; nightly over base = 25 (`git rev-list --count qwen4-5070..HEAD`, exit 0); `a4cfc94..HEAD` = 38 (same command) |
| PR | #1 https://github.com/joanmark7-spec/basalt_5070/pull/1 — open, base `qwen4-5070`, never retargeted/closed |

## 2. PUSH_MODE = **PUSHED** (evidence)

- Push #1 (A0.7, after A6c): `git push fork nightly/rtx5070-optimization` → **exit 0**,
  non-force fast-forward `cd7cf7641..f5172436e`; `git ls-remote fork
  refs/heads/nightly/rtx5070-optimization` = `f5172436e445ac238a204a894df77cb19311f243`.
- Push #2 delivered the first version of this handoff: non-force fast-forward
  `f5172436e..fef6384a9`, exit 0 (remote head confirmed by `ls-remote`).
- Push #3 (first corrective pass): non-force fast-forward `fef6384a9..04e9116e7`,
  exit 0; remote head confirmed by `ls-remote` = `04e9116e7bb67bb1a9b80520020fe70de78ee9df`.
- Push #4 (Final Corrective Pass, audit findings 1-6): non-force fast-forward
  `04e9116e7..18b6a10a5`, exit 0; **final content HEAD of this pass =
  `18b6a10a5a5477824afec7ce08b1408ad1c8f3be`** (4 commits: script, handoff,
  grades+plan, runbook+template). This SHA-record line is committed immediately
  after it as the pass's final metadata commit, so `git ls-remote fork
  refs/heads/nightly/rtx5070-optimization` shows exactly one docs-only commit on
  top of `18b6a10a5` — its SHA is reported in the session's final message (a file
  cannot contain the SHA of the commit that holds it). Any failure would flip this
  section's mode to PATCHES and inline the files instead.
- Push #5 (SHA-record commit for the Final Corrective Pass): non-force fast-forward
  `18b6a10a5..41dda91cc`, exit 0; remote head confirmed by `ls-remote` =
  `41dda91ccecea5278514696eb844b44e60ded8e7`.
- Remote HEAD after push #5 (historical point, command-verified then):
  `git ls-remote fork refs/heads/nightly/rtx5070-optimization` =
  `41dda91ccecea5278514696eb844b44e60ded8e7` (exit 0) — superseded by pushes
  #6 and #7 below.
- **PR #1 verification at that point, before push #6 (point-in-time, superseded
  by the re-verifications below):** the `gh` CLI is not installed in this
  sandbox, so the equivalent GitHub REST call was used
  (`GET /repos/joanmark7-spec/basalt_5070/pulls/1`, token obtained via
  `git credential fill`, never printed; api_exit 0):
  `headRefOid` = `41dda91ccecea5278514696eb844b44e60ded8e7`,
  `baseRefName` = `qwen4-5070`, `headRefName` = `nightly/rtx5070-optimization`,
  state = open. Checks: remote branch SHA **equals** PR `headRefOid` ✓; PR base =
  `qwen4-5070` ✓; PR head = `nightly/rtx5070-optimization` ✓ — no discrepancy.
- Push #6 (Final Documentation & Validation Fix Pass, findings 1-4): non-force
  fast-forward `41dda91cc..9e5a8db26`, exit 0 (3 commits: script validity rule,
  X1 S2/S3 rules, handoff sections); **verified remote HEAD after this pass's
  content push = `9e5a8db26ac2e1257d483ed3d75a050cea95849c`** (`ls-remote`, exit 0).
- PR re-verification after push #6: first API read returned the previous
  `41dda91cc` — an edge-cache lag, investigated with a cache-busting re-query
  (api_exit 0, `updated_at` 2026-12-22T14:44:40Z): `headRefOid` =
  **`9e5a8db26ac2e1257d483ed3d75a050cea95849c`** = remote branch SHA ✓,
  `baseRefName` = `qwen4-5070` ✓, `headRefName` = `nightly/rtx5070-optimization` ✓,
  state open — no discrepancy; no force-push or history rewrite was used.
- Push #7 (SHA-record commit): non-force fast-forward `9e5a8db26..a9bf04da8`,
  exit 0 — documentation-only; it adds exactly the §2 record lines and nothing else.
- Verified remote HEAD after push #7 (ls-remote at that point, exit 0 — NOT
  claimed as a final head; later pushes supersede it):
  `git ls-remote fork refs/heads/nightly/rtx5070-optimization` =
  `a9bf04da836da544ceb0ecc9821bacdf8a1600ad`.
- PR #1 re-verification at `a9bf04da8` (authenticated REST via the git credential
  mechanism, token never printed, api_exit 0, cache-busted): `headRefOid` =
  `a9bf04da836da544ceb0ecc9821bacdf8a1600ad` = remote branch SHA ✓,
  `baseRefName` = `qwen4-5070` ✓, `headRefName` = `nightly/rtx5070-optimization` ✓,
  state = open ✓ — no discrepancy.
- Push #8 (Final Closure Pass, findings 1-3: S1 PLE-selection rule + this
  history correction): non-force fast-forward `a9bf04da8..497842d33`, exit 0
  (2 commits: 3-document S1 rule, handoff corrections);
  `ls-remote` = `497842d339507de2b1ee0c9daaa3efc80a78ad1d` (exit 0).
- PR #1 verification after push #8 — BOTH responses reported: the first
  cache-busted query (api_exit 0) returned the previous
  `a9bf04da836da544ceb0ecc9821bacdf8a1600ad` (edge-cache lag); the retry after
  8 s (api_exit 0, `updated_at` 2026-12-22T15:06:06Z) returned `headRefOid` =
  `497842d339507de2b1ee0c9daaa3efc80a78ad1d` = remote branch SHA ✓,
  `baseRefName` = `qwen4-5070` ✓, `headRefName` = `nightly/rtx5070-optimization` ✓,
  state = open ✓ — no discrepancy; no PR metadata was modified and no history
  rewritten.
- Push #9 (SHA-record-only commit): non-force fast-forward `497842d33..aeaee8a79`,
  exit 0 — documentation-only record lines (the push #8 range/head and both PR API
  responses above), no product content. Independently verified after the push:
  `ls-remote` = `aeaee8a792b89f48bb71addbbc265aae9e5a522d` (exit 0), and PR #1
  (authenticated REST, token never printed, cache-busted, api_exit 0):
  `headRefOid` = `aeaee8a792b89f48bb71addbbc265aae9e5a522d` = remote branch SHA ✓,
  `baseRefName` = `qwen4-5070` ✓, `headRefName` = `nightly/rtx5070-optimization` ✓,
  state = open ✓.
- Push #10 (Final Audit Closure, findings 1-2: this handoff history + plan row 6):
  non-force fast-forward `aeaee8a79..5165f3fa5`, exit 0 (2 commits: `caf267e76`
  handoff, `5165f3fa5` optimization-plan). `ls-remote` = `5165f3fa5cabe40a06ddb4e20c98f0743374e860`
  (exit 0). PR #1 after the push — both responses: attempt 1 (cache-busted,
  api_exit 0) returned the previous `aeaee8a79…` (edge-cache lag); attempt 2
  (api_exit 0) returned `headRefOid` = `5165f3fa5cabe40a06ddb4e20c98f0743374e860`
  = remote branch SHA ✓, `baseRefName` = `qwen4-5070` ✓,
  `headRefName` = `nightly/rtx5070-optimization` ✓, state = open ✓.
- Push #11 (SHA-record-only commit): non-force fast-forward `5165f3fa5..148f45678`,
  exit 0 — documentation-only record lines (the push #10 range/head and both PR API
  responses above), no product content. Independently verified after the push:
  `ls-remote` = `148f45678ffa59047b51d005505bcac0f9057123` (exit 0); PR #1
  (authenticated REST, token never printed, cache-busted, api_exit 0):
  `headRefOid` = `148f45678ffa59047b51d005505bcac0f9057123` = remote branch SHA ✓,
  `baseRefName` = `qwen4-5070` ✓, `headRefName` = `nightly/rtx5070-optimization` ✓,
  state = open ✓.
- State before the Final Handoff Consistency Fix content push (command-verified):
  `ls-remote` = `148f45678ffa59047b51d005505bcac0f9057123` (exit 0); PR #1
  (cache-busted, api_exit 0, attempt 1 MATCH): `headRefOid` = remote ✓,
  `baseRefName` = `qwen4-5070` ✓, `headRefName` = `nightly/rtx5070-optimization` ✓,
  state = open ✓.
- Self-reference limitation (stated accurately): **a commit cannot contain its
  own final SHA in a file it commits** — the SHA is computed over the file's
  bytes, so writing it in would change it. Record commits therefore cite the
  previous push's exact range and head (`9e5a8db26..a9bf04da8`,
  `a9bf04da8..497842d33`, `497842d33..aeaee8a79`, `aeaee8a79..5165f3fa5`,
  `5165f3fa5..148f45678` above); each record commit is itself docs-only on top
  of the head it records, and no earlier SHA is labelled the current final
  head. For the Final Handoff Consistency Fix NO follow-up record-only commit
  is created: this content commit updates the history, and the exact final
  HEAD is verified externally after the push with `git ls-remote` and reported
  in the session's final response.
- Never pushed: `qwen4-5070`, upstream remote, any force, any rebase. PR #1 untouched
  beyond the head advancing with this branch.

## 3. Final repository state

- `git status --porcelain` at handoff time: **empty (clean tracked tree)** —
  re-checked immediately before each push (command-verified).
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
  (that log, and every other `/tmp` log from earlier in this session, was lost to a
  sandbox `/tmp` reset — re-runs after the reset live under
  `/home/user/evidence-logs/`): **78 failed, 3359 passed, 58 skipped, 5946 subtests,
  586.71 s, exit 1**, command
  `pytest -q serve/tests tools --ignore=tools/quality_suite/test_score.py -p no:randomly`.
  The 78 bucketed as doctor 34 + documents 22 + parts 3 + check_file_lines 1
  (+ subtest instances); `audit.md` root-caused the first three as **environment**
  (no `uv`, `pypdf` missing, JuiceFS `[Errno 22]`, safetensors missing), and
  check_file_lines 1 is what A3-F3 fixed.
- Collection measured on a temp worktree at `cd7cf7641`: **3477 tests collected**
  (command-verified; worktree removed afterwards).
- A session-start confirmation run of the same suite (pre-A2) **hung** at 79% in a
  spawned-child deadlock (child pytest `futex_wait_queue`, 0 CPU, parent `do_wait`);
  the agent stopped it. Reported as a hung run, NOT as counts — the overnight
  numbers above are the baseline.
- **Pre-existence proof for the4 residual failures (corrective pass):**
  `tools/convert/test_parts.py` run in the SAME fork venv on a temp worktree at
  `cd7cf7641` → **identical `4 failed, 17 passed`** (same four test IDs), exit 1 —
  log `/home/user/evidence-logs/parts-baseline-cd7cf7641.log`; isolated re-run on
  the current tree → same4, log `parts-after-current.log`. Valid same-environment
  baseline comparison: the failures pre-date this mission.

**After (this mission's changes; raw logs this session):**

| Run | Result | Log |
|---|---|---|
| A2 contract + thinking budget | **46 passed, 85 subtests, exit 0** | in-session |
| A2 collateral (context_overflow, responses, server, concurrency, dialects ×2, inkling2) | **238 passed, 2 skipped, 305 subtests, exit 0** | in-session |
| F2 salty after fix | **18 passed, 57 subtests, exit 0** | in-session (raw log was under `/tmp`, wiped) |
| F3 check_file_lines test (with new scripts staged) | **15 passed, exit 0** | in-session (raw log was under `/tmp`, wiped) |
| A2 fixed-fork probe (2×54 subtests) | exit 0, floor 1/2047 → cap 2048, absent = 3840 = upstream | in-session (raw log was under `/tmp`, wiped) |
| F5 trial merge | exit 1 → 1 conflict (Windows.json),8/9 auto-merged; resolution proven; worktree removed | in-session |
| `cmake --list-presets=all` | **exit 0** (Linux include parsed; Windows.json JSON-valid — schema check owner-side) | in-session |
| Contract core (thinking + contract + salty + check_file_lines), after corrective pass | **79 passed, 142 subtests, exit 0** | `/home/user/evidence-logs/targeted-core.log` |
| Convert targeted (checkpoint + qwen4moe checkpoint: PLE / NVFP4 / MTP) | **80 passed, 2 skipped, 22 subtests, exit 0** | `/home/user/evidence-logs/convert-targeted.log` |
| P1-10 byte-400 test (both trees) | fork **1 passed** / upstream **1 passed** — one test, green in BOTH tree-runs (2 passed runs total), cmp exit 0, 2760 B each | `byte400-fork-run.log`, `byte400-upstream-run.log`, `byte400-{fork,upstream}.txt` |
| ps1-syntax battery after the P0 rewrite, re-run after the final audit edits | **21 passed, 0 failed, exit 0** both times (AST parse OK) | `/home/user/evidence-logs/ps1-battery.log`, `ps1-battery-final.log` |
| Final-audit targeted re-run (contract + thinking budget + salty + check_file_lines + byte-400 dump) | **80 passed, 142 subtests, exit 0** | `/home/user/evidence-logs/final-targeted.log` |
| Validation-script behavior smokes (Linux, no GPU, read-only): mandatory telemetry missing → **exit 4**; existing `-OutFile` → **exit 2**; `-OutFile` outside `-LogDir` → **exit 2**; two mode switches → **exit 2** (refusal message); stderr clean after the `modeCount` cast fix | `/home/user/evidence-logs/final-smoke*/` |
| Doc-pass smokes (Linux, no GPU): Sample validity rule (90% of expected, min 3, both fields joint) → no-GPU run **exit 4** with the threshold message, stderr empty; existing `-OutFile` → **exit 2**; `-OutFile` outside `-LogDir` → **exit 2**; dual mode switch → **exit 2**; standalone threshold-math smoke (8 cases + joint TryParse probe) → **PASS, exit 0**; battery re-run **21/21, exit 0**; targeted pytest **80 passed, 142 subtests, exit 0** | `ps1-battery-docpass.log`, `docpass-targeted.log`, `evidence-logs/docpass-smoke*` |
| P2-12 baseline reproduction at `cd7cf7641` (temp worktree, same venv) | **4 failed, 17 passed, 3 subtests** — same four `test_parts` IDs as current tree | `parts-baseline-cd7cf7641.log`; current tree: `parts-after-current.log` |
| Full suite **after corrective pass** (`pytest -v serve tools --ignore=tools/quality_suite/test_score.py`) | **collected 3480; 4 failed, 3419 passed, 58 skipped, 6021 subtests, 592.36 s, EXIT=1** — all 4 in `tools/convert/test_parts.py` (3 direct + 1 SUBFAILED `tail_empty`), byte-400 test collected | `/home/user/evidence-logs/after-full-pytest-v.log` |
| Collection: baseline `cd7cf7641` vs after (A2 → corrective) | **3477 → 3479 (+2 = `test_max_tokens_contract.py`) → 3480 (+1 = `test_a2_byte400_dump.py`)** | temp worktree + `--collect-only`, exit 0 |
| B1–B7 warm-up/measured alignment pass (static only, no GPU): `git diff --check` exit 0; structural greps — the 10 `call :run` sites unchanged in order/args, two-phase `:run` present, `logs\warmup\` and `logs\measured\` labels in script and test; `scripts/tests/test-bench-bat.bat` updated (10 → 20 invocations + warm-up/measured/order assertions) | static checks exit 0; **bat test suite delivered NOT RUN here** (no `cmd.exe` in this sandbox — run on the Windows bench per its header) | `git diff` review; no benchmark executed |

Full-suite classification: **BASELINE-EQUIVALENT (exit 1, 4 pre-existing
failures, proven)** — the four failures are byte-identical in name to a clean
`cd7cf7641` checkout run in the same venv (P2-12, logs above), and none of the
files this mission touched contain `tools/convert/test_parts.py`. The raw suite
is therefore NOT green and is never reported as such.

Hang history (recorded, not repeated): three full-suite invocations this
session died before completing — (1) the original post-A2 run hung with a
spawned same-argv child pytest in `futex_wait_queue` (0 CPU) and was killed;
(2) the first corrective-pass rerun died mid-`serve/tests` with SIGTERM;
(3) the second rerun hung at ~79% with the same child-pytest pattern and was
killed. The completed numbers above come from the fourth invocation (`-v`,
which names every test) and finished clean (EXIT line appended by the runner).
No hanging test was found in the `-v` output's final state; if a future run
reproduces the child deadlock, capture it with `-v` the same way.

Baseline → after delta (raw): failed 78 → 4, passed 3359 → 3419, subtests
5946 → 6021, skipped 58 → 58 (unchanged), collected 3477 → 3480. The drop is
explained, not claimed as a code win: (a) `pypdf` and the other declared pins
were installed into the venvs at A0 (exit 0 each — the `audit.md` environment
bucket), (b) A3-F3 fixed the check_file_lines failure, (c) the
doctor/documents environmental buckets now pass. The residual 4 failures
reproduce standalone in `tools/convert/test_parts.py`, which this mission
never touched (baseline-worktree proof above). Limitation: the overnight
78-failure log itself did not survive (it lived under the wiped `/tmp`); only
its summary numbers were recorded — the pre-existence proof for the current 4
rests on the P2-12 clean-checkout run instead.

Skipped items: the `2 skipped` in the convert-targeted run, the 58 `skipped`
printed by both full-suite runs (identical count); nothing else was skipped or
suppressed this mission. Forbidden suppressions: none used.

## 6. Per-task statuses

| Task | Status | Note |
|---|---|---|
| A0 | DONE (grade A) | PR #1 open @ `cd7cf7641…`; SHAs recorded §1; A0.7 push = §2 |
| A2 | DONE (commit `412a77744`) | contract per spec points 1–7; tests green (§5) |
| A3-F2 | DONE (verified this session) | no new commit needed — root fix already in `bc9d26c2d`; evidence below §8 |
| A3-F3 | DONE (`ff524270a`) | before/after table in the commit body; no exclusion list — extension classification only |
| A3-F4 | DONE (`6b5a4e7bc`), **reworked by the corrective pass** | still **not executed** on Windows/GPU (NOT RUN / OWNER VALIDATION REQUIRED): static review + pwsh 7.4.6 AST parse + battery. Corrective pass fixed the F4/R6 mismatch (standalone `basalt-bench` model, no server/PID), the idle gate (util+VRAM vs idle reference with owner tolerances, fail-closed) and `BENCH_OUT_ROOT` redirection |
| A3-F5 | DONE | overlaps recomputed (9 files); trial merge in temp worktree; upstream available → not blocked |
| A4 | DONE (`eee8358a2`) | defect proven (upstream `1d42575be` quote + fork file); `cmake --list-presets=all` exit 0; `presets/qwen4-5070.json` untouched |
| A1 | DONE (`695a9289f`) | both reports, size-limited |
| A5 | DONE (`2a64004ee`) | component + mechanism grades with file:line |
| A6 | DONE (`91f217609` + row-3 fix in `0100271d4`) | hypotheses only; existing mechanisms dropped |
| A6b | DONE (`0100271d4`) | R0–R11, scripts PRIMARY/FALLBACK, flag citations |
| A6c | DONE (`f5172436e`) | empty tables incl. pre-registration + both medians + deferred markers |
| A7 | DONE (`fef6384a9`) | handoff (first version) |
| A8 corrective | DONE (push #3, this handoff) | F4/R6 standalone-model fix (validation script rewrite), idle gate + tolerances, LOG_DIR redirection, X1/X10 + R7/R10 restoration, A5 grades restored, byte-400 evidence + test, P2-12 baseline proof, §5 honest numbers |
| Corrective pass (P0–P2) | DONE (this version of the file) | F4/R6 execution model, idle gate, X1/R10/R7 restored, grades re-applied, byte-400 evidence, honest suite classification |
| B1–B7 warm-up/measured alignment | DONE (static; **not run on GPU**) | `scripts\bench-5070.bat` executes each configuration exactly twice per `BASELINE.md` §2: warm-up (excluded from reported measurements, `logs\warmup\<TAG>\`) then measured (retained, `logs\measured\<TAG>\`); console + `bench-raw.log` sections labelled `[WARMUP 1/2]`/`[MEASURED 2/2]`; `test-bench-bat.bat` expectations 10 → 20 invocations + order/label assertions; runbook R6 documents the two-run procedure; configs/order/args, `BASELINE.md` and the bench implementation untouched |

## 7. The 2048-floor divergence (deliberate, owner-visible)

Fork behavior after `412a77744` (grade **A**: the contract matrix is a test actually
run this mission — `serve/tests/test_max_tokens_contract.py`, re-run in the corrective
pass, exit 0, log `/home/user/evidence-logs/targeted-core.log`; both endpoints, stream
and non-stream):

- **absent / null / non-explicit** → full context (cap = room, e.g. 3840 at CTX 4096)
  = **upstream-identical**; the old `OUTPUT_FLOOR_ABSENT = 4096` is gone.
- **explicit** `max_tokens`/`max_output_tokens` that is an `int`, not `bool`, in
  `(0, 2048)` → floored to `min(2048, available)` (Claude Desktop's `max_tokens: 1`
  ping gets a real2048-token budget instead of a1-token stall). ≥2048, ≤0, bool, other
  types, overflow → unchanged. **400 responses vs upstream (corrective pass, P1-10):**
  a byte-for-byte comparison of status + response BODY bytes over all 12 invalid-value
  cases (5 anthropic, 7 responses) between this fork and upstream/main `ddeec9a1a`
  → `cmp` **exit 0**, both dumps 2760 bytes
  (`/home/user/evidence-logs/byte400-{fork,upstream}.txt`, method in
  `serve/tests/test_a2_byte400_dump.py`, run logs alongside). Scope of the claim:
  **status codes and body bytes only** — response HEADERS (e.g. `Date`) are not
  compared and are not claimed identical.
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

All four mechanisms **EXISTS, grade B** (code paths found by reading, NOT
runtime-tested this mission — static discovery earns B): prefill batch ≠ `--prefill`
flag (`cache_fill.cpp:184-238`, `kv_batch.hpp` vs `flags.toml:278`), expert placement ≠
resident budget (`model_file.hpp:129` + `expert_layout.cpp` vs `flags.toml:395` +
`device.hpp:49,72`), CUDA graph capture (`graph.hpp:45,80-81`, `window_sync.hpp:39-41`),
async expert prefetch (`expert_source.hpp:177,585`, `pool.hpp:223-236`).

**X7–X9 all made the runbook** (mechanism grade B + parser line each):
X7 `--prefill auto:N` (`flags.toml:278-280`), X8 `--prefill-cpu-share` (`:371-372`),
X9 `--pool-workers`/`--pool-affinity p-cores` (`:382`, `:384`).

**X1 restored to its original definition** (corrective pass): Stage 1 =
`--ple-io direct|ram` × `--prefill auto|8192` × context 16K/64K (8 cells × 3 repeats);
Stage 2 = prefill 4096/6144/16384 for the winning PLE mode at BOTH context
sizes (16K and 64K); Stage 3 = top two configs, each measured at BOTH context
sizes, 5 measured repeats per context, ABBA interleaving; pre-registered winner rule
(64K prefill throughput primary, 16K guardrail, spread gate, `needs more data`
fallback) in runbook R8. The **resident-experts experiment is separate (X10)** and
never substitutes for X1. X5 (ncu) is owner-side only (external tool, UNVERIFIED by
agent).

## 11. `[OWNER CONFIRM]` items and risks (complete list)

`[OWNER CONFIRM]`:
1. Removal of the owner's local `None → 4096` patch (outside repo — untouched).
2. A4 commit `eee8358a2` (preset fix) — flagged in its subject for owner sign-off.
3. Target pack identity/size/SHA (`Swift-Qwen4-35B-A3B-NVFP4.basalt`, size example
   `34330883482`, SHA `e8b3afdd…` from the card) — verify in runbook R3.
4. R0b: the owner's existing **8085** server args vs `presets/qwen4-5070.json` rows.
5. R6: owner's idle-gate tolerances `-IdleUtilTolerancePct` / `-IdleVramToleranceMiB` (both required, >= 0) chosen from the R5 idle
   reference medians (the old `-VramThresholdMiB` parameter no longer exists).
6. BASELINE.md B7 `--pool-affinity pcores` vs parser `p-cores` (`flags.toml:384`) —
   parser wins in the runbook; the doc row is stale [OWNER CONFIRM].
7. BASELINE.md §0 `cmake --workflow … -DBASALT_MODELS=…` vs `cmake --workflow` taking
   no `-D` (grade B — static reading of root `CMakePresets.json`; static-only never
   earns A; `cmake --list-presets=all` ran exit 0 but does not prove this claim) —
   doc left unedited, outside file list.
8. X1 ladder points (runbook R8 pre-registration card).
9. Whether the target pack ships vision weights (A5 row).

Risks:
- Upstream is **7799 commits** ahead; the F5 trial merge shows **1 conflict**
  (`cmake/presets/Windows.json`, structural; proven strict-superset resolution). No
  merge was performed into `qwen4-5070` or the nightly branch — merging upstream is a
  deliberate future owner decision.
- Nine files now overlap fork∩ upstream (`upstream-delta.md` §2) — future merges must
  re-check each.
- Sandbox has **no GPU/Windows**: the F4 scripts, the runbook and all benchmarks are
  validated statically only (pwsh parser, battery, JSON, cmake list-presets) —
  Windows/GPU execution remains **NOT RUN / OWNER VALIDATION REQUIRED**.
- The F4 benchmark path was reworked in the corrective pass: standalone
  `basalt-bench` model (no server/PID), idle gate with owner tolerances,
  `BENCH_OUT_ROOT` redirect. Its behavior on the owner's PC is still NOT RUN.
- A sandbox `/tmp` reset destroyed the earlier raw logs; retained evidence now lives
  under `/home/user/evidence-logs/` (paths cited above).
- `nvidia-smi`/`ncu`/`vswhere` behavior is UNVERIFIED by agent; scripts resolve fields
  at runtime and print `UNAVAILABLE` rather than guessing.
- The session-start baseline confirmation run hung (spawn deadlock) and was stopped;
  baseline numbers come from the committed overnight report + a `--collect-only`
  measurement at `cd7cf7641` (§5). The full post-A2 run finished: 4 residual
  failures, all pre-existing in `tools/convert/test_parts.py` (reproduced
  standalone). No number in this file is estimated.

## 12. Safe owner steps (never destructive)

**Git safety rules — hard requirements:**

1. **Never run `git merge` without first explicitly switching to the branch and
   verifying it.** Step A, always before any merge:

   ```bat
   git switch nightly/rtx5070-optimization
   git branch --show-current
   ```

   **HARD STOP:** if `git branch --show-current` does not print exactly
   `nightly/rtx5070-optimization`, do **not** merge, do **not** proceed — the
   branch differs; stop and ask.

2. Only after that verification, step B (fast-forward only):

   ```bat
   git fetch fork
   git merge --ff-only fork/nightly/rtx5070-optimization   (or: git pull --ff-only fork nightly/rtx5070-optimization)
   ```

   If the fast-forward ever refuses, STOP and ask.

3. **Never** merge into `qwen4-5070`, **never** rebase, **never** force-push,
   never push upstream. Review via PR #1.

## 13. Owner verification checklist (explicit)

1. `git log --oneline cd7cf7641..` shows the commits in §3 plus the corrective-pass
   commits; `git status` clean.
2. Run the full test suite on the owner's PC and compare with §5's retained
   "after" run — expect the same profile: only `tools/convert/test_parts.py`
   failing (proven pre-existing), everything else green; targeted runs:
   contract+thinking+salty+check_file_lines = 79 passed/142 subtests, convert
   targeted = 80 passed/22 subtests, byte-400 dump test = 1 passed per tree (run it
   once per tree for the comparison — both runs pass).
3. `cmake --list-presets=all` on **Windows** (schema-validates `Windows.json` after A4).
4. Build via runbook R2 (`cmake --workflow --preset qwen4-5070`).
5. Pack verify R3 (size/SHA vs card).
6. A2 live check on GPU: explicit `max_tokens:1`/`2047` → cap 2048 end_turn; absent →
   full context; `0`/`-1`/bool/`"abc"` → 400 with the SAME status+body bytes as
   upstream (contract test + byte-400 dump; headers not part of the claim).
7. Confirm or reject the `[OWNER CONFIRM]` list in §11 (esp. #1 and #2).
8. Execute runbook R0–R11 — R10 restored sequence: R0b → R2 → R3 → R4 → R5 → R6 →
   X1 Stage 1 → X4 (R6 is the idle-gated standalone benchmark; the owner stops 8085
   manually after R0b) — and fill `owner-results-template.md`.
9. Decide the upstream-merge future (F5 evidence in `upstream-delta.md` §3).
10. LoRA stays untouched (§9).
