#!/usr/bin/env bash
set -euo pipefail
unset GIT_CONFIG_COUNT  # a Fix stage exports the pre-push confinement hook this way; fixtures push main

# Secret scan before the push (ADR 0049): a commit whose added lines or message carry a credential
# is not pushed, is recorded as `secret-blocked`, and the log names place and kind but not the text.
# A clean commit ships as before. Unit cases pin the scanner's shapes and its silence on look-alikes.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "test-secret-scan: $1" >&2; [ -z "${2:-}" ] || cat "$TMP/err.$2" >&2; exit 1; }
SCAN="$ROOT/lib/secret_scan.py"

# --- the scanner on its own ---
key="AKIA$(printf 'Q%.0s' {1..16})"
gh="ghp_$(printf 'a%.0s' {1..36})"
diff_with() { printf 'subject\n\n%s\n\ndiff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -3 +3,2 @@\n-%s\n+%s\n+%s\n' "$1" "$2" "$3" "$4"; }
out="$(diff_with "body" "old $gh" "kept" "new $key" | python3 "$SCAN")" && fail "an added AWS key passed"
[ "$out" = "f:4 AWS access key id" ] || fail "wrong place or kind: $out"
[[ "$out" != *"$key"* ]] || fail "the scanner printed the secret"
diff_with "body" "removed $gh" "kept" "plain" | python3 "$SCAN" >/dev/null || fail "a removed line counted"
out="$(diff_with "token $gh" "x" "y" "z" | python3 "$SCAN")" && fail "a token in the message passed"
[ "$out" = "(message):3 GitHub token" ] || fail "message hit wrong: $out"
printf -- '-----BEGIN OPENSSH %s KEY-----\n' PRIVATE | python3 "$SCAN" >/dev/null && fail "a private key block passed"
# Look-alikes: a short sk- word, an AKIA without 16 characters, a PUBLIC key header.
printf 'sk-test\nAKIA123\n-----BEGIN PUBLIC KEY-----\nghp_short\n' | python3 "$SCAN" >/dev/null \
  || fail "a look-alike counted as a secret"

# --- the runner: a fix whose changed line carries a key is not pushed ---
mkdir -p "$TMP/state" "$TMP/runs" "$TMP/digests" "$TMP/worktrees"
git init -q --bare "$TMP/remote.git"
git init -q -b main "$TMP/repo"
git -C "$TMP/repo" remote add origin "$TMP/remote.git"
printf '# Demo\n\nThis is teh demo. %s\n' "$key" > "$TMP/repo/README.md"
git -C "$TMP/repo" -c user.name=test -c user.email=test@localhost add -A
git -C "$TMP/repo" -c user.name=test -c user.email=test@localhost commit -q -m initial
git -C "$TMP/repo" push -q -u origin main
cat > "$TMP/rulebook.yaml" <<EOF
branch_prefix: nightshift/
limits:
  max_open_branches: 5
recon:
  enabled: false
dimensions:
  - docs
repos:
  - path: $TMP/repo
    mode: branch-fix
    test_cmd: true
EOF
RULEBOOK="$TMP/rulebook.yaml" NIGHTSHIFT_AGENT=mock NIGHTSHIFT_OPEN_PR=0 \
NIGHTSHIFT_STATE_DIR="$TMP/state" NIGHTSHIFT_RUNS_DIR="$TMP/runs" \
NIGHTSHIFT_DIGEST_DIR="$TMP/digests" NIGHTSHIFT_WORKTREES="$TMP/worktrees" \
  "$ROOT/bin/nightshift.sh" >"$TMP/out.A" 2>"$TMP/err.A" || true
[ "$(git --git-dir="$TMP/remote.git" for-each-ref 'refs/heads/nightshift/*' | wc -l)" -eq 0 ] \
  || fail "a commit with a key was pushed" A
grep -q "secret scan found credentials in the commit — NOT pushed" "$TMP/err.A" || fail "no block in the log" A
grep -q "secret: README.md:3 AWS access key id" "$TMP/err.A" || fail "the log does not name place and kind" A
! grep -q "$key" "$TMP/err.A" || fail "the log printed the secret" A
jq -se 'any(.[]; .outcome == "secret-blocked")' "$TMP/state/ledger.jsonl" >/dev/null || fail "no secret-blocked row" A
[ -z "$(git -C "$TMP/repo" for-each-ref 'refs/heads/nightshift/*')" ] || fail "the local branch was left behind" A
grep -q "secret-blocked" "$(ls -t "$TMP/digests"/*.md | head -1)" || fail "the digest does not list the block" A

echo "test-secret-scan: ok"
