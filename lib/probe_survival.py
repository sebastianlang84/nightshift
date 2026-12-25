#!/usr/bin/env python3
"""Did a merged fix stay? Deterministic, no model, no network, never writes the ledger.

A `merged` verdict says a fix entered the base; it does not say the fix was right. This probe
measures what happened to it afterwards, for every item whose latest verdict is `merged`:

    reverted   a later base commit says it reverts the fix's commit or the merge that brought it in
    added      lines the fix added
    kept       of those, lines the base still attributes to the fix (`git blame -M`)
    removed    most added lines sat in files deleted later: the code is gone, which says
               nothing about the fix, so it counts neither way
    held       not reverted, and at least half of the added lines in surviving files kept (a fix
               that only deletes lines is held unless reverted)

Each fix is measured on the base as it stood WINDOW days (default 30) after the verdict, once that
much time has passed; until then it is `pending`. A fix whose commit is not in the base is measured
on the base commit with the same `git patch-id` (a squash or rebase merge of the fix alone; recorded
as `landed_as`). A fix whose sha is gone, or that landed neither way, is `unknown`, never guessed.
A matured measurement uses a fixed cutoff commit, so it is cached in the snapshot and not
recomputed.

Fixes that held are measured again LATER days (default 90 and 180) after the verdict (ADR 0051),
because corrections keep coming after a month. The snapshot keeps these under `later`, one entry per
window, over the fixes that held at WINDOW only.

Output is a derived snapshot (state/fix-survival.json), like the findings probe beside it.

    probe_survival.py --ledger L --out S [--base REPO REF]... [--window DAYS] [--later DAYS...]
                      [--print]
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timedelta, timezone

from ledger import read_rows_skipping_bad, repo_labels, verdict_item_key

LATER_WINDOWS = (90, 180)
SCHEMA_VERSION = 3   # 3: a squash-merged fix is found by patch-id; 2: git's own revert line, base
HUNK = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@")


def git(repo: str, *args: str) -> subprocess.CompletedProcess:
    # Unquoted paths, and no decoding error on a Latin-1 diff: one odd file must not stop the probe.
    return subprocess.run(["git", "-C", repo, "-c", "core.quotePath=false", *args],
                          capture_output=True, text=True, errors="replace")


def resolve_base_ref(repo: str, configured: str) -> str | None:
    """The Runner's shared resolver (lib/base_resolution.sh), so every probe sees one base."""
    helper = os.path.join(os.path.dirname(os.path.abspath(__file__)), "base_resolution.sh")
    p = subprocess.run(["bash", "-c", 'source "$1"; resolve_base "$2" "$3"',
                        "survival-base", helper, repo, configured], capture_output=True, text=True)
    ref = p.stdout.strip()
    return ref if p.returncode == 0 and ref else None


def merged_items(ledger: str) -> list[dict]:
    """Latest verdict per item; keep those that are `merged` and carry a sha.

    `ts` is that of the fix's first `merged` verdict: a later correction must not restart the
    window (ADR 0052).
    """
    last: dict[tuple, dict] = {}
    first_seen: dict[tuple, str | None] = {}
    # Unparsable lines are skipped; a line holding a non-object still fails on .get below.
    for row in read_rows_skipping_bad(ledger, strip=False):
        if row.get("outcome") == "verdict" and (key := verdict_item_key(row)):
            last[key] = row
            if row.get("verdict") == "merged":
                first_seen.setdefault((key, row.get("sha")), row.get("ts"))
    return [{**r, "ts": first_seen[key, r["sha"]]} for key, r in last.items()
            if r.get("verdict") == "merged" and r.get("sha")]


def added_ranges(repo: str, sha: str) -> dict[str, list[tuple[int, int]]]:
    """path at sha -> [(start, count)] of lines the commit added."""
    p = git(repo, "diff", "-U0", "--no-color", "--no-ext-diff", "-M", f"{sha}^", sha)
    if p.returncode != 0:
        return {}
    out: dict[str, list[tuple[int, int]]] = {}
    path = None
    for line in p.stdout.splitlines():
        if line.startswith("+++ "):
            # Git ends the header with a tab when the path holds a space.
            path = line[6:].rstrip("\t") if line.startswith("+++ b/") else None
        elif path and (m := HUNK.match(line)):
            count = int(m.group(2)) if m.group(2) is not None else 1
            if count:
                out.setdefault(path, []).append((int(m.group(1)), count))
    return out


def fate(repo: str, sha: str, cutoff: str, ranges: dict[str, list[tuple[int, int]]]) -> tuple[int, int]:
    """-> (kept, removed): added lines still attributed to the fix at cutoff (`git blame -M`, which
    follows moved lines), and added lines whose whole file was deleted by then. Deleted code says
    nothing about the fix; a feature that was removed later is not a fix that failed."""
    status: dict[str, str | None] = {}
    # Whole tree, not just the fix's paths: a path filter hides a rename's destination.
    p = git(repo, "diff", "--name-status", "-M", sha, cutoff)
    for line in p.stdout.splitlines():
        f = line.split("\t")
        if f[0] == "D" and f[1] in ranges:
            status[f[1]] = None
        elif f[0].startswith("R") and len(f) == 3 and f[1] in ranges:
            status[f[1]] = f[2]
    kept = removed = 0
    for path, rs in ranges.items():
        n = sum(c for _, c in rs)
        now = status.get(path, path)
        if now is None:
            removed += n
            continue
        b = git(repo, "blame", "-M", "--porcelain", cutoff, "--", now)
        own = sum(1 for line in b.stdout.splitlines() if line.startswith(sha + " "))
        kept += min(own, n)
    return kept, removed


def patch_id(repo: str, rev_range: list[str]) -> list[tuple[str, str]] | None:
    """(patch-id, commit) for each non-merge commit `git log -p` lists for REV_RANGE; None when
    git failed, so a failure is not mistaken for "no such patch"."""
    log = git(repo, "log", "-p", "--no-merges", "--no-color", "--no-ext-diff", "--format=commit %H",
              *rev_range)
    if log.returncode != 0:
        return None
    if not log.stdout:
        return []
    p = subprocess.run(["git", "-C", repo, "patch-id", "--stable"], input=log.stdout,
                       capture_output=True, text=True, errors="replace")
    if p.returncode != 0:
        return None
    return [tuple(line.split()[:2]) for line in p.stdout.splitlines() if len(line.split()) >= 2]


NO_PATCH = "fix not in the base at the cutoff, nor a commit with its patch"


def landed_commit(repo: str, sha: str, cutoff: str) -> tuple[str | None, bool]:
    """(the base commit up to CUTOFF whose patch equals the fix's, or None; whether the search
    ran). A squash of the fix alone keeps its patch; a squash that adds other changes does not,
    and stays unknown. Only a search that ran may be cached as a final miss."""
    own = patch_id(repo, ["-1", sha])
    if own is None:
        return None, False
    if not own:
        return None, True
    mb = git(repo, "merge-base", sha, cutoff)
    if mb.returncode != 0:
        return None, mb.returncode == 1     # 1 = no common ancestor, a final answer
    found = patch_id(repo, [f"{mb.stdout.strip()}..{cutoff}"])
    if found is None:
        return None, False
    return next((commit for pid, commit in found if pid == own[0][0]), None), True


# The line `git revert` writes, also for a merge (`..., reversing changes made to ...`).
REVERTS = re.compile(r"^This reverts commit ([0-9a-f]{7,40})", re.MULTILINE)


def reverted(repo: str, sha: str, cutoff: str) -> bool:
    """A later commit says it reverts the fix or the merge that brought it in (`git revert -m`)."""
    targets = [sha]
    merge = git(repo, "rev-list", "--first-parent", "--ancestry-path", f"{sha}..{cutoff}").stdout.split()
    # The merge that brought the fix in: the first first-parent commit after it, if that is a merge
    # whose first parent did not already contain the fix (else the fix came by fast-forward).
    if merge and len(git(repo, "rev-list", "--parents", "-n1", merge[-1]).stdout.split()) > 2 \
            and git(repo, "merge-base", "--is-ancestor", sha, f"{merge[-1]}^1").returncode != 0:
        targets.append(merge[-1])
    p = git(repo, "log", "--format=%B%x00", f"{sha}..{cutoff}")
    for msg in p.stdout.split("\x00"):
        for named in REVERTS.findall(msg):
            if any(t.startswith(named.lower()) for t in targets):
                return True
    return False


def measure(row: dict, base_ref: str | None, window: int, now: datetime) -> dict:
    repo, sha = row["repo"], row["sha"]
    rec = {"item": row["item"], "repo": repo, "branch": row.get("branch"),
           "sha": sha, "merged_seen": row.get("ts"),
           "base": base_ref, "fingerprint": row.get("fingerprint")}
    try:
        seen = datetime.fromisoformat(row["ts"])
    except (KeyError, TypeError, ValueError):
        return {**rec, "state": "unknown", "why": "verdict has no timestamp"}
    due = seen + timedelta(days=window)
    if now < due:
        return {**rec, "state": "pending", "due": due.isoformat()}
    if not base_ref:
        return {**rec, "state": "unknown", "why": "repo not in the rulebook or base unresolved"}
    if git(repo, "cat-file", "-e", f"{sha}^{{commit}}").returncode != 0:
        return {**rec, "state": "unknown", "why": "fix commit no longer in the repository"}
    cutoff = git(repo, "rev-list", "-1", "--first-parent", f"--before={due.isoformat()}",
                 base_ref).stdout.strip()
    if not cutoff:
        return {**rec, "state": "unknown", "why": "base has no commit before the cutoff"}
    if git(repo, "merge-base", "--is-ancestor", sha, cutoff).returncode != 0:
        landed, searched = landed_commit(repo, sha, cutoff)
        if not searched:
            return {**rec, "state": "unknown", "why": "the patch search failed"}
        if not landed:
            # The cutoff no longer moves, so this answer is final and cached like a measurement.
            return {**rec, "state": "unknown", "window_days": window, "cutoff": cutoff,
                    "why": NO_PATCH}
        rec["landed_as"] = sha = landed
    ranges = added_ranges(repo, sha)
    added = sum(c for rs in ranges.values() for _, c in rs)
    kept, removed = fate(repo, sha, cutoff, ranges)
    rev = reverted(repo, sha, cutoff)
    common = {"window_days": window, "cutoff": cutoff, "added": added, "kept": kept,
              "removed": removed, "reverted": rev}
    live = added - removed
    if not rev and added and live * 2 < added:
        return {**rec, **common, "state": "removed"}
    held = not rev and (live == 0 or kept * 2 >= live)
    return {**rec, **common, "state": "measured", "held": held}


def summarize(items: list[dict], labels: dict[str, str]) -> dict:
    by: dict[str, dict] = {}
    for it in items:
        s = by.setdefault(it["repo"],
                          {"measured": 0, "held": 0, "reverted": 0, "added": 0, "kept": 0,
                           "pending": 0, "unknown": 0, "removed": 0})
        if it["state"] == "measured":
            s["measured"] += 1
            s["held"] += it["held"]
            s["reverted"] += it["reverted"]
            s["added"] += it["added"] - it["removed"]
            s["kept"] += it["kept"]
        else:
            s[it["state"]] += 1
    return {labels[repo]: counts for repo, counts in by.items()}


def probe(ledger: str, out: str, bases: dict[str, str], window: int, later: list[int]) -> dict:
    now = datetime.now(timezone.utc)
    cache: dict[tuple, dict] = {}
    try:
        with open(out, encoding="utf-8") as f:
            old = json.load(f)
        if old.get("schema_version") == SCHEMA_VERSION:
            old_items = old.get("items", []) + [i for w in old.get("later", []) for i in w["items"]]
            cache = {(i.get("window_days"), i.get("repo"), i.get("item"), i.get("sha"),
                      i.get("merged_seen"), i.get("base")): i
                     for i in old_items
                     if i.get("state") in ("measured", "removed") or i.get("why") == NO_PATCH}
    except (OSError, ValueError):
        pass
    refs: dict[str, str | None] = {}

    def outcome(row: dict, days: int) -> dict:
        repo = row["repo"]
        if repo not in refs:
            refs[repo] = resolve_base_ref(repo, bases[repo]) if repo in bases else None
        # A measurement depends on the fix commit and cutoff, so old snapshots without a
        # branch can be reused when the repository, verdict and current base all match.
        hit = cache.get((days, repo, row["item"], row["sha"], row.get("ts"), refs[repo]))
        if hit and refs[repo]:
            return {**hit, "branch": row.get("branch"), "fingerprint": row.get("fingerprint")}
        return measure(row, refs[repo], days, now)

    rows = merged_items(ledger)
    items = [outcome(row, window) for row in rows]
    held = [row for row, item in zip(rows, items) if item.get("held")]
    labels = repo_labels({row["repo"] for row in rows})
    rechecks = []
    for days in later:
        again = [outcome(row, days) for row in held]
        rechecks.append({"window_days": days, "repos": summarize(again, labels), "items": again})
    snap = {"schema_version": SCHEMA_VERSION, "generated": now.isoformat(), "window_days": window,
            "repos": summarize(items, labels), "items": items, "later": rechecks}
    tmp = out + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(snap, f, indent=1)
    os.chmod(tmp, 0o644)
    os.replace(tmp, out)
    return snap


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--ledger", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--base", nargs=2, action="append", default=[], metavar=("REPO", "REF"))
    ap.add_argument("--window", type=int, default=30)
    ap.add_argument("--later", type=int, nargs="*", default=list(LATER_WINDOWS), metavar="DAYS")
    ap.add_argument("--print", action="store_true")
    a = ap.parse_args(argv)
    snap = probe(a.ledger, a.out, {r: ref for r, ref in a.base}, a.window, a.later)
    if a.print:
        for repo, s in sorted(snap["repos"].items()):
            print(f"{repo}\theld {s['held']}/{s['measured']}\treverted {s['reverted']}"
                  f"\tlines kept {s['kept']}/{s['added']}\tcode removed {s['removed']}"
                  f"\tpending {s['pending']}\tunknown {s['unknown']}")
        for w in snap["later"]:
            for repo, s in sorted(w["repos"].items()):
                print(f"{repo}\tof those, held after {w['window_days']} days {s['held']}/{s['measured']}"
                      f"\treverted {s['reverted']}\tcode removed {s['removed']}"
                      f"\tpending {s['pending']}\tunknown {s['unknown']}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
