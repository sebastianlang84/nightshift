#!/usr/bin/env python3
"""Find credentials in what a push would disclose (ADR 0049).

    secret_scan.py REPO SHA [TEXT_FILE...]

Scans every commit the push of SHA sends (those not on any `origin/*` ref, at most MAX_COMMITS):
its message, the paths it adds or changes, and the lines it adds against its first parent. Each
TEXT_FILE (text that leaves the host with the push, such as the pull request's title and body) is
scanned whole. A match that also stands on a line the same commit removes was already in the
base, so it is no new disclosure and does not count. A private key block's match is only its
header, which a changed key keeps, so any file with added lines is searched whole for key blocks
(header through END line), and a block counts unless the same block is in the parent's file. The diff is read with plumbing and
without textconv, so host git config and in-tree attributes cannot change what is scanned.

Only formats with a fixed shape are matched (private key blocks and the token prefixes of the
providers this host uses), so a hit is almost never a false alarm; a secret without such a shape
(a bare password in a .env file) passes.

Prints one line per hit as `<commit> <place> <kind>` and never the matched text; a path that
itself matches is shown as `(path of file N)` or `(a flagged path)`. Exit 0 = clean, 1 = a hit, 2 = the scan could not
run (any error, or more than MAX_COMMITS unpushed commits).
"""
from __future__ import annotations

import re
import subprocess
import sys

MAX_COMMITS = 50
END = r"(?![A-Za-z0-9_-])"
PATTERNS = (
    ("private key block", re.compile(r"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----")),
    ("AWS access key id", re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b")),
    ("GitHub token", re.compile(r"\bgh[pousr]_[A-Za-z0-9]{36,}\b")),
    ("GitHub fine-grained token", re.compile(r"\bgithub_pat_[A-Za-z0-9_]{60,}\b")),
    ("Anthropic API key", re.compile(r"\bsk-ant-[A-Za-z0-9_-]{32,}")),
    ("OpenAI API key", re.compile(r"\bsk-(?:proj-|svcacct-|admin-)?[A-Za-z0-9_-]{40,}")),
    ("Slack token", re.compile(r"\bxox[abposr]-[A-Za-z0-9-]{10,}")),
    ("Google API key", re.compile(r"\bAIza[0-9A-Za-z_-]{35}" + END)),
    # No \b: in a Bot API URL the id directly follows the letters of `/bot`.
    ("Telegram bot token", re.compile(r"(?<![0-9])[0-9]{8,10}:AA[A-Za-z0-9_-]{33}" + END)),
    ("OpenRouter API key", re.compile(r"\bsk-or-v1-[0-9a-f]{64}\b")),
)
HUNK = re.compile(r"^@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")
EMPTY_TREE = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"


def lines(data: bytes) -> list[str]:
    """Split on newline only: str.splitlines() also splits on \\r, \\f and other separators, which
    would cut an added line in two and drop the tail's `+`."""
    out = data.decode("utf-8", errors="replace").split("\n")
    if out and out[-1] == "":
        out.pop()
    return [s[:-1] if s.endswith("\r") else s for s in out]


def matches(text: str):
    for kind, rx in PATTERNS:
        for m in rx.finditer(text):
            yield kind, m.group(0)


def scan_text(text_lines: list[str], label: str) -> list[str]:
    return [f"{label}:{n} {kind}" for n, s in enumerate(text_lines, 1) for kind, _ in matches(s)]


def parse_diff(diff: list[str]) -> tuple[list[tuple[str, int, str]], set[str]]:
    """(path, line, content) for each added line, and the text of all removed lines. Header lines
    are only read outside a hunk; inside one, exactly the counts from its `@@` line are consumed."""
    added, removed = [], []
    path, line, old_left, new_left = "?", 0, 0, 0
    for raw in diff:
        if old_left or new_left:
            if raw.startswith("\\"):          # "\ No newline at end of file"
                continue
            if raw.startswith("-") and old_left:
                removed.append(raw[1:]); old_left -= 1
            elif raw.startswith("+") and new_left:
                added.append((path, line, raw[1:])); line += 1; new_left -= 1
            else:
                raise ValueError("diff hunk does not match its header")
            continue
        m = HUNK.match(raw)
        if m:
            old_left = int(m.group(1)) if m.group(1) is not None else 1
            line = int(m.group(2))
            new_left = int(m.group(3)) if m.group(3) is not None else 1
        elif raw.startswith("diff --git "):
            path = "?"
        elif raw.startswith("+++ "):
            p = raw[4:].rstrip("\t").strip('"')
            path = p[2:] if p.startswith("b/") else p
    return added, {s for s in removed}


# Matched in the whole new file, not per added line: the header stays when only the key changes.
HEADER_ONLY = {"private key block"}


def git(repo: str, *args: str) -> bytes:
    return subprocess.run(["git", "-c", "core.quotePath=false", "-C", repo, *args],
                          check=True, capture_output=True).stdout


PEM = PATTERNS[0][1]
PEM_END = re.compile(r"-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----")


def key_blocks(text_lines: list[str]) -> list[tuple[int, str]]:
    """(line, block text) for each private key block, from its header through its END line (or
    the file's end when it has none)."""
    out = []
    for i, s in enumerate(text_lines):
        if PEM.search(s):
            j = next((k for k in range(i, len(text_lines)) if PEM_END.search(text_lines[k])),
                     len(text_lines) - 1)
            out.append((i + 1, "\n".join(text_lines[i:j + 1])))
    return out


def old_blob(repo: str, parent: str, path: str) -> list[str]:
    """The file at PARENT, or nothing when it did not exist there."""
    if parent == EMPTY_TREE:
        return []
    r = subprocess.run(["git", "-C", repo, "cat-file", "-e", f"{parent}:{path}"], capture_output=True)
    return lines(git(repo, "cat-file", "blob", f"{parent}:{path}")) if r.returncode == 0 else []


def scan_commit(repo: str, sha: str) -> list[str]:
    short = sha[:12]
    parents = git(repo, "rev-list", "--parents", "-n1", sha).decode().split()[1:]
    parent = parents[0] if parents else EMPTY_TREE
    hits = [f"{short} {h}" for h in
            scan_text(lines(git(repo, "log", "-1", "--format=%B", sha)), "(message)")]
    plumbing = ("diff-tree", "-r", "--no-commit-id", "--no-renames", "--no-textconv", "--no-ext-diff")
    paths = git(repo, *plumbing, "--name-only", "-z", "--diff-filter=d",
                parent, sha).decode("utf-8", errors="replace").split("\0")
    for n, p in enumerate((p for p in paths if p), 1):
        for kind, _ in matches(p):
            hits.append(f"{short} (path of file {n}) {kind}")
    diff = git(repo, *plumbing, "-p", "--text", "--no-color", "-U0", "--inter-hunk-context=0",
               "--src-prefix=a/", "--dst-prefix=b/", parent, sha)
    added, removed = parse_diff(lines(diff))
    old = "\n".join(removed)
    for path, n, content in added:
        where = "(a flagged path)" if any(matches(path)) else path
        for kind, found in matches(content):
            if kind not in HEADER_ONLY and found not in old:
                hits.append(f"{short} {where}:{n} {kind}")
    for path in dict.fromkeys(p for p, _, _ in added):
        where = "(a flagged path)" if any(matches(path)) else path
        before = {b for _, b in key_blocks(old_blob(repo, parent, path))}
        hits += [f"{short} {where}:{n} private key block"
                 for n, b in key_blocks(lines(git(repo, "cat-file", "blob", f"{sha}:{path}")))
                 if b not in before]
    return hits


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        return 2
    repo, sha, texts = argv[0], argv[1], argv[2:]
    try:
        commits = git(repo, "rev-list", sha, "--not", "--remotes=origin").decode().split()
        if len(commits) > MAX_COMMITS:
            print(f"{len(commits)} unpushed commits exceed the limit of {MAX_COMMITS}", file=sys.stderr)
            return 2
        hits = [h for c in commits for h in scan_commit(repo, c)]
        for t in texts:
            with open(t, "rb") as f:
                hits += [f"(pull request) {h}" for h in scan_text(lines(f.read()), t.rsplit("/", 1)[-1])]
    except Exception as e:  # noqa: BLE001 — any failure must block, and must say it is not a hit
        print(f"scan failed: {type(e).__name__}", file=sys.stderr)
        return 2
    for h in hits:
        print(h)
    return 1 if hits else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
