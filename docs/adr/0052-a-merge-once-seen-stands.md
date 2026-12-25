# ADR 0052 — A merge once seen stands

- Status: accepted
- Date: 2026-12-25
- Amends: [ADR 0016](0016-reconcile-detects-squash-merges-and-fails-closed.md) (the ladder's `dropped` and `open` no longer replace `merged`)
- Touches: [ADR 0007](0007-human-verdicts-outrank-machine-reconcile.md) (human verdicts outrank the machine) · [ADR 0043](0043-merged-fixes-are-measured-after-thirty-days.md) (the clock of the 30-day check) · [ADR 0050](0050-a-reworded-repeat-is-measured-not-suppressed.md) (left open whether the drops were right)

## Context

Reconcile asks on every harvest whether a fix is in the base **now**. On 2026-11-18 nightshift's
history was replaced by one fresh root commit for the public repository; the old history lives on in
a private archive. The old fix commits were still readable, but neither they nor an equal patch were
in the new base, and their branches were gone. The next harvest therefore read them as deleted
without a merge.

Checked on the production ledger on 2026-12-25 (724 rows). In 72 cases a machine `merged` was
followed by `dropped`, and all 72 were wrong:

| Repo | `merged` turned to `dropped` | Evidence that the fix was merged |
|---|---|---|
| nightshift, 2026-11-19 | 67 | 63 commits in the archived history, 3 as an equal patch, 1 in a merged pull request that reworded it |
| market-digest, 2026-09-08 and 2026-10-07 | 5 | 4 merged pull requests, 1 commit with the same fix in today's base |

Two more nightshift branches were first judged after the replacement and went straight to `dropped`;
both commits are in the archived history.

The false drops lowered the merge rate, hid the fixes from the 30-day check, and made merged work
look rejected.

## Decision

**A machine `merged` is not replaced by a later `dropped` or `open`.** That a fix is missing from
today's base says nothing about whether it was merged: history can be rewritten, a fix can be
reworked, and a branch can be pushed again. Whether a merged fix lasted is a separate question,
answered by ADR 0043.

- One exception: `the branch carries no nightshift commit`. That is evidence that there was never
  anything to merge, so it still corrects `merged` to `dropped`.
- An equal patch in the base counts only when it is the fix commit's own. Before, any commit of the
  branch could match, and a `merged` read from it would now stand for good.
- A human verdict still replaces `merged` (ADR 0007): `bin/harvest.sh verdict <selector> dropped`.
- A branch never seen as merged is judged as before, so one first judged after its history was
  replaced still reads `dropped`. Reconcile cannot tell the two apart; a person can.
- The ledger stays append-only. The 74 rows were corrected by new `merged` rows with source
  `reconcile` and a reason naming the evidence.
- The 30-day check starts at the **first** `merged` verdict of a fix, not at the last one. A
  correction written months later would otherwise restart its clock.

## Consequences

- A `merged` the machine recorded wrongly for another reason no longer corrects itself. In the
  ledger there was no such case; it takes a human verdict.
- The corrected nightshift fixes appear in the 30-day check as `unknown` where their commit is not
  in today's base. They are not counted as held or lost. The two without an earlier `merged` have no
  recorded merge date, so they first wait out 30 days from their correction as `pending`.
