#!/usr/bin/env python3
"""Lists finding pairs that may be one problem reported twice — no model, never writes the ledger.

The runner suppresses a repeat only by exact fingerprint (ADR 0014), and the fingerprint holds the
target file set, which changes when the model names other files, and a symbol the model picks.
The same problem in another file set or under another symbol passes as new. ADR 0050 decided to
measure such repeats instead of suppressing them by similarity; this report is that measurement.

A candidate pair: two `finding`, `shipped` or `abandoned` rows of one repo that share a target file
and either have the same anchor (or one anchor is a prefix of the other), whatever their type, or
have the same type and target file sets overlapping by at least `--min-overlap` (shared files / all
files of both; default 0.5). Anchor matches print first, then by overlap. Each pair shows both
nights, outcomes, the verdict history of that item (`merged→dropped`: a later verdict overrode an
earlier one), and summaries, so a reader labels it: the
same problem again, or a different problem in the same files. The pair count overstates repeats
on purpose; the labels decide.

    finding_repeats.py [--ledger PATH] [--repo SUBSTRING] [--min-overlap 0..1]

Exit 0 with the report; 2 for a missing ledger, 5 for an unreadable one (as lib/ledger.py).
"""
from __future__ import annotations

import argparse
import os
import sys
from itertools import combinations

from ledger import LedgerError, read_values, unretracted_rows

WORK_OUTCOMES = ("finding", "shipped", "abandoned")


def split_fingerprint(fp: str) -> tuple[frozenset[str], str, str]:
    """`files:type:anchor` -> (files, type, anchor); missing segments are empty."""
    parts = fp.split(":", 2)
    if len(parts) < 2:
        return frozenset(), "", ""
    files = frozenset(f for f in parts[0].split(",") if f)
    return files, parts[1], parts[2] if len(parts) > 2 else ""


def item_verdicts(rows: list[dict]) -> dict:
    """Verdict history per (repo, item), in ledger order. A verdict for another item on the same
    fingerprint belongs to that item's attempt and is not borrowed."""
    out: dict = {}
    for r in rows:
        if r.get("outcome") == "verdict" and r.get("verdict") and r.get("item"):
            out.setdefault((r.get("repo"), r["item"]), []).append(str(r["verdict"]))
    return out


def overlap(a: frozenset[str], b: frozenset[str]) -> float:
    return len(a & b) / len(a | b) if a | b else 0.0


def anchor_match(a: str, b: str) -> str:
    if not a or not b:
        return ""
    if a == b:
        return "anchor"
    return "anchor-prefix" if a.startswith(b) or b.startswith(a) else ""


def work_rows(rows: list[dict], repo_filter: str = "") -> list[dict]:
    return [r for r in rows
            if r.get("outcome") in WORK_OUTCOMES and isinstance(r.get("fingerprint"), str)
            and r["fingerprint"] and repo_filter in str(r.get("repo") or "")]


def candidate_pairs(rows: list[dict], repo_filter: str = "",
                    min_overlap: float = 0.5) -> list[tuple[str, float, dict, dict]]:
    """(match, overlap, a, b): match is `anchor`, `anchor-prefix` or `files`."""
    pairs = []
    for a, b in combinations(work_rows(rows, repo_filter), 2):
        if a.get("repo") != b.get("repo"):
            continue
        fa, ta, xa = split_fingerprint(a["fingerprint"])
        fb, tb, xb = split_fingerprint(b["fingerprint"])
        share = overlap(fa, fb)
        if share == 0:
            continue
        match = anchor_match(xa, xb)
        if not match and ta and ta == tb and share >= min_overlap:
            match = "files"
        if match:
            pairs.append((match, share, a, b))
    rank = {"anchor": 0, "anchor-prefix": 1, "files": 2}
    pairs.sort(key=lambda p: (rank[p[0]], -p[1]))  # stable: ties keep ledger order
    return pairs


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--ledger", default=os.environ.get("LEDGER", "state/ledger.jsonl"))
    ap.add_argument("--repo", default="", help="only repos whose path contains this text")
    ap.add_argument("--min-overlap", type=float, default=0.5,
                    help="least overlap of the target file sets for a same-type pair (default 0.5)")
    args = ap.parse_args(argv)
    try:
        rows = unretracted_rows([v for v in read_values(args.ledger) if isinstance(v, dict)])
    except LedgerError as e:
        print(f"finding_repeats: {e}", file=sys.stderr)
        return e.code
    verdicts = item_verdicts(rows)
    pairs = candidate_pairs(rows, args.repo, args.min_overlap)

    def line(r: dict) -> str:
        verdict = "→".join(verdicts.get((r.get("repo"), r.get("item")), ["-"]))
        summary = " ".join(str(r.get("summary") or "").split())
        return f"  {r.get('night', '?')}  {r['outcome']:<9} {verdict:<14} {summary}"

    for match, share, a, b in pairs:
        same = " (same fingerprint)" if a["fingerprint"] == b["fingerprint"] else ""
        print(f"{match} {share:.2f} {os.path.basename(str(a.get('repo')))}  {a['fingerprint']}  ~  "
              f"{b['fingerprint']}{same}")
        print(line(a))
        print(line(b))
    print(f"{len(pairs)} candidate pairs among {len(work_rows(rows, args.repo))} finding rows")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
