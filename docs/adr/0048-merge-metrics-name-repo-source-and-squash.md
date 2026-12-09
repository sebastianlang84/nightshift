# ADR 0048 — Merge metrics name the repo, the merger and squash-merged fixes

- Status: accepted
- Date: 2026-12-09
- Amends: [ADR 0043](0043-merged-fixes-are-measured-after-thirty-days.md) (a squash-merged fix was `unknown`) ·
  [ADR 0007](0007-human-verdicts-outrank-machine-reconcile.md) (reconcile verdicts carried no source)
- Touches: [ADR 0040](0040-optional-external-merge-job.md) (the external merge job)

## Context

A recount of the ledger on 2026-11-25 found 111 merged, 92 dropped and 6 open branches. The
digest's one all-time merge rate hid that nightshift's own repo merged 5 of 77 and the other repos
106 of 127. 97 of the 111 `merged` verdicts carried neither a source nor a reason, so a merge by the
external merge job (since 2026-10-29) looked like a human's. The survival probe measured 35 of the
111 merges; 18 of the rest were `unknown` because a squash merge left the fix commit outside the
base, and the digest did not show the unknown count at all.

## Decision

1. The digest's merge-rate sections start with one line per repo, by checkout name.
2. Every reconcile verdict names its evidence in `reason` (for example "an equal patch is in the
   base (squash or rebase merge)" or "the pull request was closed unmerged") and carries a source:
   `merge-job` when the merge job's state (`NIGHTSHIFT_MERGE_STATE`, default
   `~/.agents/state/nightshift-merge/state.json`) records the branch as merged by it with the
   shipped sha (the job stores the full fix sha it merged: 28 of 28 merged entries on 2026-12-09
   matched the ledger; an entry without a sha matches by branch), else
   `reconcile` — git shows that the fix landed, not who merged it. Manual verdicts keep `manual`.
   The held rules of ADR 0007 still look only at `manual`.
3. The digest adds "Merges by source": a human verdict, the merge job, found in git with the merger
   not recorded, and no source recorded. A verdict with no source or with `reconcile` counts for
   the merge job when the job's state names its branch and sha, since the job may record a merge
   after the harvest that wrote the verdict.
4. The survival probe measures a fix whose commit is not in the base on the base commit with the
   same `git patch-id` and records it as `landed_as`. A squash that adds other changes has no equal
   patch and stays `unknown`; that answer is cached once the window has matured, a failed search
   is not. The digest's survival line names the unknown count, also when nothing was measured.

## Consequences

- Merges by the merge job are counted apart from human ones, also for history the job's state still
  covers. A merge outside both stays "merger not recorded"; the ledger cannot tell a human merge
  from another tool's.
- A squash-merged single-commit fix enters the survival figures. A merge job that adds its own
  follow-up commit before squashing still yields `unknown`.
- Not decided here: a regular human sample of the merge job's merges, and follow-up fixes to the
  same lines within 30 days as a failure signal.

Regression coverage: `tests/test-harvest-reconcile.sh`, `tests/test-fix-survival.sh`,
`tests/test-ledger-module.sh`, `tests/test-merge-sources.sh`.
