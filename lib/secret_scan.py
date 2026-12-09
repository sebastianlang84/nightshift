#!/usr/bin/env python3
"""Find credentials in what a push would disclose: the commit message and the added lines.

Reads `git show --text --format=%B -U0 <sha>` on stdin. Removed lines and diff headers are not
disclosed by the push, so they are skipped. Only formats with a fixed shape are matched (private
key blocks and the token prefixes of the providers this host uses), so a hit is almost never a
false alarm; a secret without such a shape (a bare password in a .env file) passes.

Prints one line per hit as `<path>:<line in the new file> <kind>` and never the matched text.
Exit 0 = clean, 1 = a hit, 2 = the input could not be read.
"""
from __future__ import annotations

import re
import sys

PATTERNS = (
    ("private key block", re.compile(r"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----")),
    ("AWS access key id", re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b")),
    ("GitHub token", re.compile(r"\bgh[pousr]_[A-Za-z0-9]{36,}\b")),
    ("GitHub fine-grained token", re.compile(r"\bgithub_pat_[A-Za-z0-9_]{60,}\b")),
    ("Anthropic API key", re.compile(r"\bsk-ant-[A-Za-z0-9_-]{32,}")),
    ("OpenAI API key", re.compile(r"\bsk-(?:proj-|svcacct-|admin-)?[A-Za-z0-9_-]{40,}")),
    ("Slack token", re.compile(r"\bxox[abposr]-[A-Za-z0-9-]{10,}")),
    ("Google API key", re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b")),
    ("Telegram bot token", re.compile(r"\b[0-9]{8,10}:AA[A-Za-z0-9_-]{33}\b")),
    ("OpenRouter API key", re.compile(r"\bsk-or-v1-[0-9a-f]{64}\b")),
)
HUNK = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@")


def scan(text: str) -> list[str]:
    hits = []
    path, line = "(message)", 0
    in_diff = False
    for raw in text.splitlines():
        if raw.startswith("diff --git "):
            in_diff, path, line = True, "?", 0
            continue
        if in_diff:
            if raw.startswith("+++ "):
                path = raw[6:] if raw.startswith("+++ b/") else raw[4:]
                continue
            if raw.startswith(("--- ", "index ", "new file", "deleted file", "old mode", "new mode",
                               "similarity", "rename ", "copy ", "Binary files")):
                continue
            m = HUNK.match(raw)
            if m:
                line = int(m.group(1))
                continue
            if not raw.startswith("+"):
                continue
            content, where = raw[1:], f"{path}:{line}"
            line += 1
        else:
            line += 1
            content, where = raw, f"{path}:{line}"
        for kind, rx in PATTERNS:
            if rx.search(content):
                hits.append(f"{where} {kind}")
    return hits


def main() -> int:
    try:
        text = sys.stdin.buffer.read().decode("utf-8", errors="replace")
    except OSError:
        return 2
    hits = scan(text)
    for h in hits:
        print(h)
    return 1 if hits else 0


if __name__ == "__main__":
    sys.exit(main())
