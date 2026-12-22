# A1 — Original upstream audit (anchors, SHAs, resolution)

Scope: record the *original* (untouched) upstream anchors this fork is measured
against, how each value was obtained, and the ahead/behind arithmetic. Size-limited
by design: this file pins identities, not file contents. All commands were run in
this session in `qwen4-5070-runtime/` (grade A = raw git output).

## 1. SHA table

| Ref | Full SHA | How obtained | Grade |
|---|---|---|---|
| merge-base(qwen4-5070, upstream/main) | `a4cfc94f798402d9895a55a68fdd3fafcc6ec429` | `git merge-base qwen4-5070 upstream/main` (exit 0) | A |
| merge-base(HEAD, upstream/main) | `a4cfc94f798402d9895a55a68fdd3fafcc6ec429` | `git merge-base HEAD upstream/main` (exit 0) — identical | A |
| upstream/main | `ddeec9a1afbad838c5af2d14dbd84dae3260e474` | `refs/remotes/upstream/main`, fetched at A0 with `git fetch upstream main:refs/remotes/upstream/main` (exit 0) | A |
| qwen4-5070 (fork base branch) | `fa69ef20d989079bdfa322fe27f09852a691e3ed` | `git rev-parse qwen4-5070` (exit 0) | A |
| nightly/rtx5070-optimization (HEAD at this report) | `6b5a4e7bc2ac412f229f1d98ad401bd743aec45f` | `git rev-parse HEAD` (exit 0) | A |

## 2. `a4cfc94` resolution

`a4cfc94` is a **commit**, and it is what the **annotated tag `v0.10.0`** points to:

- `git rev-parse v0.10.0` → `cad2bacda0aa37ff0b4276546ebbce1ceda7e03a` (type: `tag`)
- `git rev-parse 'v0.10.0^{commit}'` → `a4cfc94f798402d9895a55a68fdd3fafcc6ec429` (type: `commit`)
- `git tag -l v0.10.0 --format=...` → annotated tag object `cad2bacd`, deref `a4cfc94f7`,
  subject **"Basalt 0.10.0"**

So: tag object `cad2bacd` → commit `a4cfc94f7` = **Basalt v0.10.0 release commit** =
the fork's merge-base with upstream/main. Grade A (git metadata, this session).

## 3. Ahead/behind arithmetic (re-run this session, exit 0)

| Comparison | Left | Right | Meaning |
|---|---|---|---|
| `qwen4-5070...upstream/main` | **13** | **7799** | base branch carries 13 own commits (the stage-1/2 audit + PLE tooling work, `a9beb7890`..`fa69ef20d`); upstream is 7799 commits past the merge-base |
| `a4cfc94...upstream/main` | 0 | **7799** | pure upstream delta from the release commit |
| `qwen4-5070..HEAD` (nightly over base) | — | **9** | A0 recorded 5; +4 this session: A2 `412a77744`, F3 `ff524270a`, A4 `eee8358a2`, F4 `6b5a4e7bc` |
| `a4cfc94..HEAD` | — | **22** | 13 (base branch) + 9 (nightly) |

PR #1 state (A0, grade A): open, head `cd7cf76417…` at A0 — the PR head advances
with each push of this branch; base `qwen4-5070`, not merged. `a4cfc94`..HEAD is
always fast-forwardable from the merge-base (left side of both three-dot counts is
the fork side and never contains upstream commits).

## 4. Worktree evidence

- `wt-upstream` @ `ddeec9a1a` — tracked immutable; `git status --porcelain --ignored`
  empty and `git diff` empty after probe removal (A2 hygiene, grade A).
- `wt-base` @ `fa69ef20d` — same pristine state (grade A).

## 5. What this file deliberately does NOT contain

File-by-file content of upstream (belongs to the overnight audit reports),
the delta table (see `upstream-delta.md`), and any claim about upstream behaviour
not re-verified in this session.
