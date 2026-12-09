#!/usr/bin/env bash
set -euo pipefail

# Repeat report (ADR 0050): pairs rows of one repo that share a target file and either match by
# anchor (any type) or by type with enough file overlap; anchor matches first; each row shows its
# own item's verdict history only; it never writes the ledger and fails on an unreadable one.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
LEDGER="$TMP/ledger.jsonl"
REPORT="$ROOT/lib/finding_repeats.py"
fail() { echo "FAIL: $*" >&2; exit 1; }

row() { # item repo fingerprint outcome summary
  jq -nc --arg i "$1" --arg r "$2" --arg fp "$3" --arg o "$4" --arg s "$5" \
    '{night:"2026-12-01",item:$i,repo:$r,fingerprint:$fp,branch:null,sha:null,outcome:$o,
      summary:$s,ts:"2026-12-01T02:00:00+01:00",schema_version:2}' >> "$LEDGER"
}
verdict() { # item repo fingerprint verdict
  jq -nc --arg i "$1" --arg r "$2" --arg fp "$3" --arg v "$4" \
    '{night:"2026-12-02",item:$i,repo:$r,fingerprint:$fp,outcome:"verdict",verdict:$v,
      ts:"2026-12-02T09:00:00+01:00"}' >> "$LEDGER"
}
row i1 /r/a "x.py:bug:parse"            shipped   "parse drops a quoted tail"
row i2 /r/a "x.py,t.py:bug:read_value"  finding   "files pair, overlap 0.5"
row i3 /r/a "x.py,y.py,z.py:doc:parse"  finding   "anchor pair across types"
row i4 /r/b "x.py:bug:parse"            finding   "same fingerprint, other repo"
row i5 /r/a "x.py,y.py,z.py:bug:go"     abandoned "same type, overlap 1/3"
row i6 /r/a "q.py:bug:gone"             finding   "retracted row"
jq -nc '{night:"2026-12-01",item:"i6",outcome:"retracted",ts:"2026-12-01T03:00:00+01:00"}' >> "$LEDGER"
row i7 /r/a "q.py:bug:gone2"            finding   "anchor-prefix of the retracted row only"
row i8 /r/c "m.py:bug:run"              shipped   "first attempt"
row i9 /r/c "m.py:bug:run"              shipped   "second attempt, no verdict yet"
row i10 /r/c "m.py:bug:run_all"         finding   "prefix of the attempts"
verdict i1 /r/a "x.py:bug:parse" merged
verdict i8 /r/c "m.py:bug:run" merged
verdict i8 /r/c "m.py:bug:run" dropped
before=$(sha1sum < "$LEDGER")

out=$(python3 "$REPORT" --ledger "$LEDGER")
grep -q '^5 candidate pairs among 9 finding rows$' <<<"$out" || fail "pair count: $out"
[ "$(grep -c '^anchor ' <<<"$out")" -eq 2 ] || fail "two anchor pairs (x.py parse, m.py run): $out"
grep -q '^anchor 0.33 a  x.py:bug:parse  ~  x.py,y.py,z.py:doc:parse$' <<<"$out" \
  || fail "an anchor pair across types: $out"
grep -q '^anchor 1.00 c  m.py:bug:run  ~  m.py:bug:run (same fingerprint)$' <<<"$out" \
  || fail "same-fingerprint marker: $out"
[ "$(grep -c '^anchor-prefix ' <<<"$out")" -eq 2 ] || fail "two prefix pairs for run_all: $out"
grep -q '^files 0.50 a  x.py:bug:parse  ~  x.py,t.py:bug:read_value$' <<<"$out" || fail "files pair: $out"
grep -q 'gone2' <<<"$out" && fail "a retracted row must not pair: $out"
grep -q '/r/b\|^.* b  ' <<<"$out" && fail "pairs stay within one repo: $out"
[ "$(head -1 <<<"$out" | cut -d' ' -f1)" = anchor ] || fail "anchor matches first: $out"
grep -q 'shipped   merged         parse drops a quoted tail' <<<"$out" || fail "own verdict: $out"
grep -q 'shipped   merged→dropped first attempt' <<<"$out" || fail "verdict history: $out"
grep -q 'shipped   -              second attempt, no verdict yet' <<<"$out" \
  || fail "another item's verdict on the same fingerprint must not be borrowed: $out"
[ "$(sha1sum < "$LEDGER")" = "$before" ] || fail "the report wrote the ledger"

out=$(python3 "$REPORT" --ledger "$LEDGER" --min-overlap 0.3)
grep -q '^files 0.33 a  x.py:bug:parse  ~  x.py,y.py,z.py:bug:go$' <<<"$out" \
  || fail "a lower threshold adds the 1/3 same-type overlap: $out"

out=$(python3 "$REPORT" --ledger "$LEDGER" --repo /r/c)
grep -q '^3 candidate pairs among 3 finding rows$' <<<"$out" || fail "repo filter and its count: $out"

rc=0; python3 "$REPORT" --ledger "$TMP/none.jsonl" 2>/dev/null || rc=$?
[ "$rc" -eq 2 ] || fail "a missing ledger exits 2, got $rc"
printf '{"outcome":"finding",\n' >> "$LEDGER"
rc=0; python3 "$REPORT" --ledger "$LEDGER" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 5 ] || fail "a malformed ledger exits 5, got $rc"
echo "PASS: finding repeats"
