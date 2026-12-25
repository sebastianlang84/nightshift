# ADR 0051 — fixes that held are measured again after 90 and 180 days

- Status: accepted
- Date: 2026-12-25
- Touches: [ADR 0043](0043-merged-fixes-are-measured-after-thirty-days.md) (merged fixes are measured thirty days later)

## Context

ADR 0043 treats a fix that survived thirty days as one that held, and calls the measure a proxy.
A study of 182 repositories followed merged code further: Xia, Miller et al., *Do These Violent
Delights Have Violent Ends? Measuring the Post-Merge Fate of Agentic Code*
([arXiv 2607.09902](https://arxiv.org/abs/2607.09902)). Of the lines written by agents, 2.6, 3.5,
4.0 and 4.6 % had been changed or removed by corrective work after 10, 30, 90 and 180 days. About a
quarter of the corrections seen by day 180 came after day 30, so a single check at thirty days can
miss late ones. The study counts lines in other people's projects, not fixes in ours.

## Decision

1. A fix that held at 30 days is measured again as the base stood 90 and 180 days after the verdict,
   with the same rules. The 30-day result does not change.
2. `state/fix-survival.json` keeps the later results under `later`, one entry per window. They are
   cached like the first measurement. The digest adds one line once a later result exists;
   `bin/harvest.sh survival` prints them too.

## Consequences

The first measurement, on 2026-12-25 with the ledger of 2026-11-21: of 32 fixes that held and were
old enough, 30 were still in place after 90 days and 2 sat in files deleted since. None was lost, so
thirty days has not misled us so far. None was old enough for 180 days. Thirty cases cannot rule out
a loss of a few percent.

If later checkpoints keep finding no loss, they can go. If they find some, thirty days is too early
to judge a kind of fix by, and the merge job's rules should use the later number.

It stays a proxy: a rewrite for another reason counts as a loss, and a wrong fix nobody touched
counts as held. No model call and no network access is added.

Regression coverage: `tests/test-fix-survival.sh`.
