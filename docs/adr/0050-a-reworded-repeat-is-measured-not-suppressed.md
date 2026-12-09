# ADR 0050 — A reworded repeat finding is measured, not suppressed

- Status: accepted
- Date: 2026-12-09
- Touches: [ADR 0014](0014-finding-identity-and-lifecycle.md) (finding identity and lifecycle) · [ADR 0044](0044-claude-only-opus-works-a-review-model-reviews.md) (review by a second Claude model)

## Context

The runner suppresses a finding it has handled before only by exact fingerprint
(`files:type:anchor`, ADR 0014). The file set changes when the model names other files, and the
anchor is a symbol the model picks, so the same problem can come back as new. A market review on
2026-11-25 proposed a similarity check of new findings against open and closed ones (file, type,
description) that marks hits as duplicates.

Measured on the production ledger on 2026-12-09: 724 rows, 261 `finding`/`shipped`/`abandoned`
rows, 250 of them with a fingerprint, 243 distinct. Read by hand: the 40 pairs of one repo that
share a target file and an anchor (or one anchor is a prefix of the other), all rows grouped by
identical file set and type, and the 30 pairs with the highest word overlap. The review of this
ADR found a tenth return among the remaining same-type pairs, so more may be there.

A verdict history counts by its first terminal verdict: on 2026-11-19, 69 verdict rows set
`dropped` without a reason, including items merged weeks before, so the last verdict understates
merged work. Whether those drops are right is open.

- Most pairs are different problems in the same files, for example five different
  `telegram_bot.py` bugs. Ten problems came back: the dropped non-December fiscal facts, the
  valuation ranking's renamed curator, the scheduler dry-run's mock adapter, the formation
  detectors' dependencies (after a later code change), unknown rulebook keys (same fingerprint,
  reported again), the status report's settled-verdict set (the clutter check the
  first fix left out), the Transcript Miner exit code, the orphaned `SeriesChart`, the
  staleness-audit check page, and the brain's attestation type mismatch.
- Six of the ten returns ended in a merge or a human resolution; the first attempt had been
  abandoned, partial, or overtaken by a later code change. Three were wasted passes:
  `SeriesChart` and the staleness page were abandoned twice, and the exit-code finding came back
  after its fix had merged. One, the attestation mismatch, was a second human TODO for the same
  problem.
- No cheap signal separates them:
  - Word overlap of the summaries: the highest-scoring pair (0.53) is two different rulebook bugs
    (unknown keys, duplicate keys); the nine returns checked score 0.09 to 0.35.
  - Same type and target files overlapping by at least half: 163 pairs, seven of the ten returns.
  - Same anchor or anchor prefix, any type: 40 pairs, eight of the ten returns. The pairs touch
    31 later findings, 23 of them different problems (for example four different `write_digest`
    bugs).

## Decision

**A finding that may repeat an earlier one is reported for measurement, neither suppressed nor
marked.**

- Suppression stays exact fingerprint plus content signature (ADR 0014).
- `lib/finding_repeats.py` lists candidate pairs: one repo, a shared target file, and the same
  anchor (or a prefix) or the same type with file overlap of at least 0.5. Anchor matches come
  first. Each row shows its night, outcome, its own item's verdict history and its summary. It
  reads the ledger strictly and writes nothing. A reader labels the pairs; labels are not stored.
- Suppressing by the best signal, the anchor, would have blocked four of the six useful returns
  along with the three wasted passes and the duplicate TODO. Marking by it would mark about three
  different problems for each real repeat.
- Revisit when a labelled run finds more wasted returns (a duplicate TODO counts as wasted) than
  useful ones, and a signal whose marked findings are at least 80 % real repeats on those labels.
  If the 2026-11-19 drops are right, the count above is four useful against six wasted and the
  first condition already holds; the second does not (the anchor marks 8 real repeats among 31
  findings, about 26 %).

## Consequences

- Three wasted passes and one duplicate TODO in five months stay possible; they are cheaper than
  blocking a real second attempt or a different bug in the same file.
- The false-positive rate of Explore and Review is not measured yet. Whether the review should go
  back to a second vendor (ADR 0044) needs that measurement, not this one.
