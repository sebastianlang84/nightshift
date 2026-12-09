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

- Input: every commit the push sends, that is each commit not on an `origin/*` ref (at most 50; more
  fails the scan). Per commit: the message (read on its own, so a quoted diff in it cannot end the
  scan), the paths it adds or changes, and each added line against its first parent, binary files
  included as text. With pull requests on, their title and body text (summary, claim, how to
  verify, the reviewer's evidence) is scanned too: finalize renders the title and body before the
  scan, and `open_pr` sends those same files. A failed rendering fails the scan.
- The diff is read with `git diff-tree` without textconv or external diff and with fixed prefixes, so
  host git config and in-tree attributes cannot change what is scanned. It is read hunk by hunk with
  the counts from each `@@` line, and lines are split on `\n` only, so crafted content (`++ `, form
  feeds, a lone `\r`) cannot pass as a header or lose its `+`.
- A match that also stands on a line the same commit removes was already in the base: it is no new
  disclosure and does not count. A fix next to a fixture's test key therefore still ships. A
  private key block is the exception: its match is only the header, which stays when the key
  under it is swapped, so every file with added lines is searched whole for key blocks; a block
  counts unless the same block, header through END line, is in the parent's version of the file.
- `lib/secret_scan.py` matches fixed shapes only: private key blocks and the token formats of AWS,
  GitHub, Anthropic, OpenAI, OpenRouter, Slack, Google and Telegram. A shaped match is almost never a
  false alarm.
- A hit, or a scan that cannot run, blocks the push. The commit and its local branch are removed,
  the ledger gets a `secret-blocked` row, the digest lists it under "Considered but not shipped",
  and the log names commit, file, line and kind, never the matched text. A path that itself matches
  is shown as `(path of file N)`.
- `secret-blocked` does not latch the finding: since a key already in the base does not count, a
  block means the fix itself added one, and a later night may try a fix that does not.

## Consequences

- A credential with a known shape no longer leaves the host through a nightshift push.
- A secret without such a shape (a bare password, a private URL) still passes. The threat model's
  remaining measures stay open: a dedicated service account (M1), an OS sandbox around the agent
  stages (M2), and a forge identity that can push only `nightshift/*` with `main` protected on the
  server.
- A fix that moves an existing test key to a new line in another commit, or copies it, is blocked,
  and so is a change inside a key block, or to a block without an END line; the digest shows it.

Regression coverage: `tests/test-secret-scan.sh`.
