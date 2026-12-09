# ADR 0049 — A push waits for a secret scan

- Status: accepted
- Date: 2026-12-09
- Touches: [threat model](../design/risk-analysis.md) R1 and M3 · [ADR 0027](0027-the-reviewed-tree-is-what-ships.md) (the reviewed tree is what ships)

## Context

The runner pushes each reviewed fix to a `nightshift/*` branch before a human sees it. The pre-push
hook checks which ref is pushed, not what the commit holds. An agent stage can read files the host
account can read, and a hostile finding can ask Fix to copy a credential into a tracked file
(threat model R1). Once pushed, the text is disclosed; deleting the branch does not undo that. The
threat model listed a content scan before the push as open (M3). No scanner such as gitleaks is
installed on the host.

## Decision

**Finalize scans the commit it is about to push and pushes only a clean one.**

- Input: `git show --text -U0 --format=%B` of the commit, i.e. the message, which also becomes the
  PR body, and every added line, binary files included as text. Removed lines and diff headers are
  not disclosed by the push and are skipped.
- `lib/secret_scan.py` matches fixed shapes only: private key blocks and the token formats of AWS,
  GitHub, Anthropic, OpenAI, OpenRouter, Slack, Google and Telegram. A shaped match is almost never a
  false alarm.
- A hit, or a scan that cannot run, blocks the push. The commit and its local branch are removed,
  the ledger gets a `secret-blocked` row, the digest lists it under "Considered but not shipped",
  and the log names file, line and kind, never the matched text.
- `secret-blocked` does not latch the finding: a later night may try a fix that does not carry the
  credential.

## Consequences

- A credential with a known shape no longer leaves the host through a nightshift push.
- A secret without such a shape (a bare password, a private URL) still passes. The threat model's
  remaining measures stay open: a dedicated service account (M1), an OS sandbox around the agent
  stages (M2), and a forge identity that can push only `nightshift/*` with `main` protected on the
  server.
- A repository whose own fixtures hold shaped test keys can have a fix blocked when the fix touches
  such a line; the digest shows it.

Regression coverage: `tests/test-secret-scan.sh`.
