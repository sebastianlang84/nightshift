#!/usr/bin/env bash
set -euo pipefail
unset GIT_CONFIG_COUNT

# `ledger merge-sources` (ADR 0048): who merged each shipped branch whose latest verdict is merged.
# A verdict's own source wins; a verdict without one counts for the merge job when the job's state
# records that branch as merged, and so does a `reconcile` verdict (the job may have merged after
# that harvest), for the shipped sha when the state names one; a dropped branch and a
# later-dropped merge are not counted.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
L="$TMP/ledger.jsonl"

row() { # outcome repo branch [verdict source]
  jq -nc --arg o "$1" --arg r "$2" --arg b "$3" --arg v "${4:-}" --arg s "${5:-}" \
    '{night:"2026-12-01",item:("i-"+$b),repo:$r,branch:$b,sha:"abc",outcome:$o,ts:"2026-12-01T00:00:00+00:00"}
     + (if $o == "verdict" then {verdict:$v, source:(if $s == "" then null else $s end)} else {} end)' >> "$L"
}
for b in human job legacy-job legacy git late other dropped undone; do row shipped /srv/a "$b"; done
row verdict /srv/a human merged manual
row verdict /srv/a job merged merge-job
row verdict /srv/a legacy-job merged
row verdict /srv/a legacy merged
row verdict /srv/a git merged reconcile
row verdict /srv/a late merged reconcile
row verdict /srv/a other merged
row verdict /srv/a dropped dropped reconcile
row verdict /srv/a undone merged reconcile
row verdict /srv/a undone dropped manual
jq -n '{"/srv/a\tlegacy-job": {result: "merged"}, "/srv/a\tlegacy": {result: "fix"},
         "/srv/a\tlate": {result: "merged", sha: "abc"}, "/srv/a\tother": {result: "merged", sha: "zzz"}}' \
  > "$TMP/merge.json"

out="$(python3 "$ROOT/lib/ledger.py" --ledger "$L" merge-sources "$TMP/merge.json")"
want=$'\n## Merges by source (all-time)\n- a human verdict: 1\n- the merge job: 3\n- found in git, merger not recorded: 1\n- no source recorded: 2'
[ "$out" = "$want" ] || { printf 'test-merge-sources: got\n%s\n' "$out" >&2; exit 1; }

# Without the job's state the legacy merge stays unattributed; a missing file is no error.
out="$(python3 "$ROOT/lib/ledger.py" --ledger "$L" merge-sources "$TMP/missing.json")"
[[ "$out" == *"- the merge job: 1"* && "$out" == *"- found in git, merger not recorded: 2"* \
   && "$out" == *"- no source recorded: 3"* ]] \
  || { printf 'test-merge-sources: without state got\n%s\n' "$out" >&2; exit 1; }

echo "test-merge-sources: ok"
