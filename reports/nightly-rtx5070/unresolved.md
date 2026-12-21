# Unresolved, blockers, risks, [OWNER CONFIRM]

Escalation log per mission §7.5.

## [OWNER CONFIRM] items

- [ ] **Anthropic/Responses minimum output floor** (commit `90344bafd`):
      the fork had NO equivalent (grep before the fix; reproduction was
      red with the exact reported symptom). Implemented as specified:
      present cap `0 < c < 2048` → 2048 (room-clamped), absent → 4096
      (min with the room), OpenAI chat exempt. **Confirm the values and
      the OpenAI exemption against your local fix.** 3 regression tests
      pin it; 8 existing cut-tests were adapted (commit `b3efe9b63`,
      listed in audit.md §7.4) — confirm those expectation changes too.

## Open findings not fixed this run

- [ ] **F3 — `tools/check_file_lines.py` does not classify 11 fork
      files** (P1, grade A): the file-line policy check fails on the
      fork's own added files (docs/fork-5070/*, reports/*, …). Fix
      designed (teach the classifier the fork's top-level additions);
      NOT applied — deliberately left rather than half-done at the end
      of the run. Next session: small commit + re-run of
      `tools/quality_suite` file-lines check.
- [ ] **F4 — mission-named Windows scripts missing**:
      `windows-release-build.ps1` and `windows-rtx5070-validation.ps1`
      do not exist in the worktree, any git ref, or upstream. If they
      were supposed to ship with this branch, they must be authored on
      the owner's side (or the mission doc corrected). The 6 .ps1 files
      that DO exist parse clean under PowerShell 7.4.6.

## Blockers (environment — cannot be removed here)

- No nvcc/CUDA → full build, all GPU tests, bench matrix B1..B7:
  BLOCKED / HARDWARE VALIDATION REQUIRED.
- No GPU, no model pack (32.02 GiB > 20 GB disk) → no real inference,
  ever, in this sandbox (mission §2).
- No Windows/cmd.exe → .bat and Windows-PS checks NOT RUN.
- Missing tools (uv, shellcheck, clang-tidy, ruff, gh, …) → NOT RUN per
  mission §7.2 (no installing).

## Risks for the next sync

- Upstream overlap = 7 files (3 of them edited by this branch:
  serve/handler_chat.py, serve/tests/test_concurrency.py,
  serve/tests/test_salty_api.py) → conflicts expected; keep the contract
  tests when resolving (see environment-and-git.md §3).
