# Influences — what shaped nightshift's decisions

Findings from outside a single bug that demonstrably shaped a decision: our own experiments and
measurements, and external work. [prior-art.md](prior-art.md) compares tools; this page says what
was taken from them and from our own evidence.

**Rule for an entry.** The decision record, or its history, must show that the source was known
and used when the decision was made. A source found later never becomes an influence on an earlier
decision. A new source is opened before it is cited, and it is named in the ADR as well as here.
A published result is a reason to test something here, not proof that it holds here.

**The first academic paper with a documented influence is from 2026-12-25**
([ADR 0051](adr/0051-fixes-that-held-are-measured-again.md)). A search of the docs, code and commit
history that day found no earlier citation of one. Assumptions that sound like research findings
are listed under [Assumptions without a source](#assumptions-without-a-source).

## Own experiments

| Experiment | What it showed | Decision | Adopted | Not adopted, limits |
|---|---|---|---|---|
| Deep-review replay, 2026-08-19: four historical snapshots with known root causes ([record](../evals/deep-review/experiments/2026-08-19.json)) | Known root causes in the top three findings: 1 of 4 before, 1 of 4 with a coverage receipt, 3 of 4 with an invariant matrix. A larger findings budget alone did not help. | [ADR 0029](adr/0029-a-serviced-lens-needs-depth-evidence.md) | The invariant matrix; the receipt, only as an honesty gate | Four cases on one model. The first-ranked finding was right in 1 of 4 before and after. |
| Reflection prototype, 2026-09-16: one day of session transcripts, two runs | A report that read well contained quotes that contradicted their source. The same model checked quotes correctly in the six cases examined. | [ADR 0035](adr/0035-a-reflection-finding-is-verified-before-it-becomes-a-rule.md) | Separate generation, citation check and judgment | Not reproducible: the material is private. The tool was removed unused on 2026-11-18. |

## Own measurements

Counts from real runs, taken before or while the decision was made. The numbers are in the ADRs.

| Measured | What it showed | Decision |
|---|---|---|
| Order of repositories in the run of 2026-07-11 | Sorting by newest commit favored nightshift's own repository | [ADR 0008](adr/0008-fair-repo-selection-least-recently-serviced.md): least recently serviced first |
| Verdicts against GitHub, 2026-07-13 | Three squash-merged branches were recorded as dropped | [ADR 0016](adr/0016-reconcile-detects-squash-merges-and-fails-closed.md): detect squash merges, fail closed |
| Marker text in the operator's personal instruction files, 2026-08-01 | Personal instructions reached the stages, on Claude and on Codex | [ADR 0019](adr/0019-stage-context-excludes-operator-config.md): stages do not load operator context |
| Ledger, 2026-08-02 | 22 of 22 findings had no verdict | [ADR 0021](adr/0021-closing-open-findings.md): close open findings by evidence |
| Ledger, August 2026 | Four findings were discarded after a full cycle because a commit hook refused them | [ADR 0024](adr/0024-the-commit-subject-declares-the-change-type.md): the commit subject declares the change type |
| Memory limits on a real test suite | An address-space limit broke the suite even at 16 GiB; a data limit of 2 GiB passed | [ADR 0026](adr/0026-the-ship-gate-runs-in-a-sandbox.md): `RLIMIT_DATA`, not `RLIMIT_AS` |
| Side effects of four repositories' test suites | None touched tracked files or left files that are not ignored | [ADR 0027](adr/0027-the-reviewed-tree-is-what-ships.md): such a side effect may block the ship |
| Explore run of 2026-08-24 | One stray comma cost a finding and seven minutes of work | [ADR 0030](adr/0030-a-mismatched-closer-is-repaired-not-refused.md): repair small JSON slips |
| Ledger, 2026-11-25 | One overall merge rate hid 5 of 77 in one repository and 106 of 127 in the others | [ADR 0048](adr/0048-merge-metrics-name-repo-source-and-squash.md): merge rates per repository and source |
| Ledger, 2026-12-09 | Ten problems came back reworded; no cheap signal separated them from different problems | [ADR 0050](adr/0050-a-reworded-repeat-is-measured-not-suppressed.md): measure repeats, do not suppress them |

## External work

| Source | What it offered | Decision | Adopted | Not adopted |
|---|---|---|---|---|
| Geoffrey Huntley, [Ralph](https://ghuntley.com/ralph/), through the tool survey of 2026-07-08 | An agent in a loop, one item per loop, to spend little of the context window. The survey noted files and Git as its memory. | [ADR 0002](adr/0002-build-the-brain-borrow-the-body.md), [ADR 0004](adr/0004-v1-scope-branch-isolated-steward.md) | A fresh agent call per stage, handoff through files and Git | An agent that decides on its own next run; the runner sets the limits |
| [MartinLoop](https://github.com/Keesan12/martin-loop), same survey | A budget and verification wrapper around an agent run | [ADR 0002](adr/0002-build-the-brain-borrow-the-body.md), replaced by [ADR 0004](adr/0004-v1-scope-branch-isolated-steward.md) | Nothing as a component | The wrapper; nightshift has its own limits and gate |
| [oss-autopilot](https://github.com/costajohnt/oss-autopilot), same survey | A score per repository | [ADR 0002](adr/0002-build-the-brain-borrow-the-body.md) planned to adapt it | No trace in the code | Selection follows [ADR 0008](adr/0008-fair-repo-selection-least-recently-serviced.md) and [ADR 0015](adr/0015-recon-reprioritizes-never-excludes.md), which do not refer to it |
| [Open Knowledge Format 0.2](https://github.com/GoogleCloudPlatform/knowledge-catalog/blob/main/okf/SPEC.md) | A format for linked knowledge files with provenance, trust and lifecycle | [ADR 0029](adr/0029-a-serviced-lens-needs-depth-evidence.md) | The structure checks of the opt-in `knowledge` lens (`lib/knowledge_probe.py`) | Requiring the format: other Markdown gets generic link checks |
| Tool survey of 2026-07-08 ([prior-art.md](prior-art.md)) | No surveyed tool covered all seven requirements; third-party tools using the subscription outside Claude Code were shut down | [ADR 0002](adr/0002-build-the-brain-borrow-the-body.md), [ADR 0003](adr/0003-subscription-safe-execution.md) | Build only selection and ledger; run only the first-party CLI | A web survey by a language model, partly superseded in December |
| Market review of 2026-11-25, by another agent ([prior-art.md](prior-art.md#update-2026-12)) | Proposed marking similar findings as duplicates | [ADR 0050](adr/0050-a-reworded-repeat-is-measured-not-suppressed.md) | The question, as a measurement | The proposed marking; the measurement spoke against it |
| Xia, Miller et al., [arXiv 2607.09902](https://arxiv.org/abs/2607.09902), 182 repositories | Corrections of agent-written code keep coming: 3.5 % of lines after 30 days, 4.6 % after 180 | [ADR 0051](adr/0051-fixes-that-held-are-measured-again.md) | Measuring the fixes that held again after 90 and 180 days | The rate itself: it counts lines in other projects. Our first check found no late loss among 30 fixes at 90 days. |

## Design reviews by a second model

These are opinions, not measurements. The full texts are in the private history from before the
public release, so a reader of this repository cannot check them.

| Review | Decision | Adopted |
|---|---|---|
| Two reviews of the first design, 2026-07-08 | [ADR 0004](adr/0004-v1-scope-branch-isolated-steward.md), [hook-spec.md](design/hook-spec.md) | Dropping agent-planned chains and parallel runs; a cap on open branches; a mechanical check that only `nightshift/*` is pushed |
| Review of the first draft, 2026-07-19 | [ADR 0017](adr/0017-warn-on-state-remote-incoherence.md) | Abort instead of a warning nobody reads |

## Examined, not adopted

A result that was judged and changed nothing for now, with what would reopen the question.

| Source | What it showed | Decision | Why, and what would reopen it |
|---|---|---|---|
| Our lessons pilot, December 2026: 12 older snapshots of three applications, each searched once without and once with lessons condensed from earlier findings ([report](https://github.com/sebastianlang84/agentic-research/blob/main/reports/2026-12-ai-found-no-more-code-defects-with-lessons-from-earlier-runs.pdf)) | 4.92 valid findings per run without lessons, 4.50 with them; 95% interval of the difference −0.84 to 0.01. The judge rejected none; three findings were excluded because of the run date. | No learning step for now, 2026-12-25 | No sign of a benefit, and no proof that lessons are useless: the limit was five findings per run, and 59 of 60 places were already filled without lessons. Both assignments also contained the rules nightshift already passes on. A new test needs known defects and a limit the usual assignment cannot fill. |
| PROBE, [arXiv 2610.35987](https://arxiv.org/abs/2610.35987): 2,457 later-fixed bugs in 20 repositories | Splitting the search into many passes raised the share of known bugs found from 0.6 to 7.9 % with Sonnet 5. Reports rose from 86 to 3,472, cost from $94 to $421, and the share of reports that matched a known bug fell from 17.4 to 5.8 %. | No split search for now, 2026-12-25 | Findings were not the bottleneck: from 2026-10-28 to 2026-11-21 the ship gate blocked 52 findings (13 rows name a base that was already red, 39 give no cause) and 42 shipped; 8 nights ended at the limit of four branches. [ADR 0041](adr/0041-a-red-base-skips-the-repo.md) now skips red bases. Reopen when nights with green bases regularly end below the branch limit. |
| Song, [arXiv 2610.01471](https://arxiv.org/abs/2610.01471): 150 planted bugs | One own and one other model found 56.7 %, the own model twice 42.7 %. The mixed pair was not significantly better than the stronger other model twice. | Reviewers unchanged, 2026-12-25 | It does not separate a different model from a better one, so the assumption below stays unproven. A test of our own needs known defects in our repositories. |

The earlier tool for rules from sessions was a different one and was removed because nobody used it
([ADR 0035](adr/0035-a-reflection-finding-is-verified-before-it-becomes-a-rule.md)); this pilot did
not influence that decision.

## Assumptions without a source

These decisions rest on a plausible assumption. No study is cited because none was used.

- An author and a reviewer on the same model share blind spots:
  [ADR 0031](adr/0031-the-reviewer-may-be-another-vendor.md),
  [ADR 0038](adr/0038-every-open-branch-gets-two-vendors-advice.md),
  [ADR 0044](adr/0044-claude-only-opus-works-a-review-model-reviews.md).
- Free search raises yield or quality: [ADR 0033](adr/0033-free-search-is-an-opt-in-dimension.md),
  which calls this a hypothesis itself.
- A fix that survives thirty days was a good fix:
  [ADR 0043](adr/0043-merged-fixes-are-measured-after-thirty-days.md), which calls the measure a proxy.
  [ADR 0051](adr/0051-fixes-that-held-are-measured-again.md) checks part of it.
