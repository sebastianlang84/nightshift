#!/usr/bin/env bash
set -euo pipefail
unset GIT_CONFIG_COUNT  # a Fix stage exports the pre-push confinement hook this way; fixtures push main

# A pass that fills the open-branch cap stops with `backpressure`. When a merge frees the slot before
# the next pass, that pass must visit the whole queue and the digest must not claim a FULL STOP.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/state" "$TMP/runs" "$TMP/digests" "$TMP/worktrees"

cat > "$TMP/rulebook.yaml" <<EOF
branch_prefix: nightshift/
limits:
  max_open_branches: 1
recon:
  enabled: false
dimensions:
  - docs
repos:
EOF

# Newest commit first is the cold-start queue order: a-ships, b-surfaces, c-clean.
add_repo() { # name commit-date file content
  git init -q --bare -b main "$TMP/$1.git"
  git init -q -b main "$TMP/$1"
  git -C "$TMP/$1" remote add origin "$TMP/$1.git"
  printf '%s\n' "$4" > "$TMP/$1/$3"
  git -C "$TMP/$1" add -A
  GIT_AUTHOR_DATE="$2" GIT_COMMITTER_DATE="$2" \
    git -C "$TMP/$1" -c user.name=test -c user.email=test@localhost commit -q -m initial
  git -C "$TMP/$1" push -q -u origin main
  printf '  - path: %s\n    mode: branch-fix\n    test_cmd: true\n    base: main\n' "$TMP/$1" \
    >> "$TMP/rulebook.yaml"
}
add_repo a-ships    2026-01-03T00:00:00Z README.md 'This is teh demo.'
add_repo b-surfaces 2026-01-02T00:00:00Z NOTES.md  'AMBIGUOUS'
add_repo c-clean    2026-01-01T00:00:00Z README.md 'This is the demo.'

export RULEBOOK="$TMP/rulebook.yaml" NIGHTSHIFT_AGENT=mock NIGHTSHIFT_OPEN_PR=0
export NIGHTSHIFT_STATE_DIR="$TMP/state" NIGHTSHIFT_RUNS_DIR="$TMP/runs"
export NIGHTSHIFT_DIGEST_DIR="$TMP/digests" NIGHTSHIFT_WORKTREES="$TMP/worktrees"
NIGHTSHIFT_SOURCED=1 source "$ROOT/bin/nightshift.sh"

# Every pass boundary starts here, just before origin is fetched. Merge whatever has shipped by then,
# as a human or the external merge job would. Before pass 1 there is nothing to merge.
eval "real_$(declare -f refresh_settled_branches)"
refresh_settled_branches() {
  local ref
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    git -C "$TMP/a-ships.git" update-ref refs/heads/main "$ref"
  done <<< "$(git -C "$TMP/a-ships.git" for-each-ref --format='%(refname)' refs/heads/nightshift/)"
  real_refresh_settled_branches
}

# Called bare: `main || …` would switch errexit off inside the run.
main >"$TMP/out" 2>"$TMP/err"

fail() { echo "$1" >&2; cat "$TMP/err" >&2; exit 1; }
# Preconditions: pass 1 hit the cap, and pass 2 got through a findings loop without shipping.
grep -qF 'open-branch cap reached (1/1)' "$TMP/err" || fail "pass 1 never reached the cap"
grep -qF 'b-surfaces [branch-fix]: surfaced, not auto-fixed' "$TMP/err" \
  || fail "the pass after the merge did not reach b-surfaces"

grep -qF 'c-clean [branch-fix]: nothing worth doing' "$TMP/err" \
  || fail "a stale stop reason cut the queue before c-clean"

digest=""; for d in "$TMP/digests"/*.md; do digest="$d"; done
[ -f "$digest" ] || fail "no digest written"
! grep -q 'FULL STOP' "$digest" \
  || { echo "digest claims FULL STOP although the slot was free" >&2; cat "$digest" >&2; exit 1; }

echo "test-stop-reason-reset: ok"
