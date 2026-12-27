#!/usr/bin/env bash
set -euo pipefail
unset GIT_CONFIG_COUNT  # a Fix stage exports the pre-push confinement hook this way; fixtures push main

# Secret scan before the push (ADR 0049): when a commit the push sends carries a credential in its
# message, a path or an added line, it is not pushed, is recorded as `secret-blocked`, and the log
# names place and kind but not the text. A key already on a line the commit removes is no new
# disclosure, so a clean fix next to it ships. Unit cases pin the parser against crafted input.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# The host's global and system config stay out: a global core.hooksPath (a machine-wide secret
# scan) would run its own hooks in these fixture repos.
: > "$TMP/gitconfig"
export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
fail() { echo "test-secret-scan: $1" >&2; [ -z "${2:-}" ] || cat "$TMP/err.$2" >&2; exit 1; }
SCAN="$ROOT/lib/secret_scan.py"
G=(-c user.name=test -c user.email=test@localhost)

key="AKIA$(printf 'Q%.0s' {1..16})"
gh="ghp_$(printf 'a%.0s' {1..36})"
goog="AIza$(printf 'b%.0s' {1..34})-"
tg="$(printf '1%.0s' {1..10}):AA$(printf 'c%.0s' {1..33})"

# --- the scanner on its own: each case is one commit on top of a "pushed" base ---
U="$TMP/unit"
git init -q -b main "$U"
printf 'one\ntwo\nold %s\n' "$gh" > "$U/f"
git -C "$U" "${G[@]}" add -A && git -C "$U" "${G[@]}" commit -q -m base
git -C "$U" update-ref refs/remotes/origin/main HEAD
case_commit() { # message -> commits the working tree and prints the scanner's output; resets after
  git -C "$U" "${G[@]}" add -A
  git -C "$U" "${G[@]}" commit -q --allow-empty -m "$1"
  local rc=0; out="$(python3 "$SCAN" "$U" HEAD)" || rc=$?
  git -C "$U" reset -q --hard origin/main
  return "$rc"
}
expect_hit() { [[ "$out" == *"$1"* ]] || fail "$2: got '$out'"; [[ "$out" != *"$key"* && "$out" != *"$gh"* && "$out" != *"$goog"* && "$out" != *"$tg"* ]] || fail "$2: printed the secret"; }

printf 'one\nnew %s\ntwo\nold %s\n' "$key" "$gh" > "$U/f"
case_commit fix && fail "an added AWS key passed"; expect_hit " f:2 AWS access key id" "added key"
printf 'one\ntwo\n' > "$U/f"
case_commit fix || fail "a removed line counted: $out"
sed -i 's/^old /older /' "$U/f"
case_commit fix || fail "a key already on an edited line counted: $out"
case_commit "$(printf 'subject\n\ntoken %s' "$gh")" && fail "a token in the message passed"; expect_hit "(message):3 GitHub token" "message"
case_commit "$(printf 'subject\n\ndiff --git a/x b/x\n%s' "$gh")" && fail "a diff line in the message hid the rest"
expect_hit "(message):4 GitHub token" "message with a diff header"
printf '++ token %s\n' "$key" > "$U/g"
case_commit fix && fail "an added line starting with ++ passed"; expect_hit "g:1 AWS access key id" "++ line"
printf 'x\f%s\ny\r%s\n' "$key" "$key" > "$U/g"
case_commit fix && fail "a key after a form feed passed"; [ "$(grep -c "g:" <<<"$out")" = 2 ] || fail "form feed or CR: $out"
printf 'k = "%s"\n' "$goog" > "$U/g"
case_commit fix && fail "a Google key ending in - passed"; expect_hit "g:1 Google API key" "google"
printf 'token = "%s"\n' "$tg" > "$U/g"
case_commit fix && fail "a Telegram token passed"; expect_hit "g:1 Telegram bot token" "telegram"
printf 'curl https://api.telegram.org/bot%s/getMe\n' "$tg" > "$U/g"
case_commit fix && fail "a Telegram token in a Bot API URL passed"; expect_hit "g:1 Telegram bot token" "telegram url"
printf 'id 1%s\n' "$tg" > "$U/g"
case_commit fix || fail "a longer number before :AA counted as a Telegram token: $out"
printf 'x\n' > "$U/notes-$gh.md"
case_commit fix && fail "a token in a path passed"; expect_hit "(path of file 1) GitHub token" "path"
printf -- '-----BEGIN OPENSSH %s KEY-----\n' PRIVATE > "$U/g"
case_commit fix && fail "a private key block passed"; expect_hit "g:1 private key block" "pem"
# A private key block's match is only its header: replacing a fixture key with another still counts.
printf -- '-----BEGIN OPENSSH %s KEY-----\nfixture\n' PRIVATE > "$U/id"
git -C "$U" "${G[@]}" add -A; git -C "$U" "${G[@]}" commit -q -m fixture; git -C "$U" update-ref refs/remotes/origin/main HEAD
printf -- '-----BEGIN OPENSSH %s KEY-----\nreal\n' PRIVATE > "$U/id"
case_commit swap && fail "a replaced private key passed"; expect_hit "id:1 private key block" "pem swap"
# An unrelated edit to a file whose key block stays the same ships.
sed -i '1i typo teh' "$U/id"   # the block has no END line, so it runs to the file's end
case_commit typo || fail "an unchanged key block blocked an unrelated edit: $out"
# Host config cannot change what is scanned: a textconv driver hides nothing, inter-hunk context breaks nothing.
git -C "$U" config diff.hide.textconv true; git -C "$U" config diff.interHunkContext 5
printf 'creds.txt diff=hide\n' > "$U/.gitattributes"; printf 'k %s\n' "$key" > "$U/creds.txt"
case_commit fix && fail "a textconv driver hid a key"; expect_hit "creds.txt:1 AWS access key id" "textconv"
printf 'a\nb\nc\nd\n' > "$U/h"; git -C "$U" "${G[@]}" add -A; git -C "$U" "${G[@]}" commit -q -m h
git -C "$U" update-ref refs/remotes/origin/main HEAD
printf 'A\nb\nc\nD\n' > "$U/h"
case_commit near || fail "close hunks with inter-hunk context failed the scan: $out"
git -C "$U" config --unset diff.hide.textconv; git -C "$U" config --unset diff.interHunkContext
# A flagged path with a space is never printed, also not next to a content hit.
printf 'k %s\n' "$key" > "$U/my notes-$gh.md"
case_commit fix && fail "a key in a flagged file passed"; expect_hit "(a flagged path):1 AWS access key id" "flagged path"
# More unpushed commits than the limit fail the scan.
for i in $(seq 51); do git -C "$U" "${G[@]}" commit -q --allow-empty -m "c$i"; done
rc=0; python3 "$SCAN" "$U" HEAD >/dev/null 2>&1 || rc=$?
git -C "$U" reset -q --hard origin/main
[ "$rc" = 2 ] || fail "51 unpushed commits gave rc $rc, not 2"
printf 'sk-test\nAKIA123\n-----BEGIN PUBLIC KEY-----\nghp_short\n' > "$U/g"
case_commit fix || fail "a look-alike counted as a secret: $out"
# Every unpushed commit is scanned, not only the tip.
printf 'k %s\n' "$key" > "$U/g"; git -C "$U" "${G[@]}" add -A; git -C "$U" "${G[@]}" commit -q -m one
rm "$U/g"; case_commit two && fail "an earlier unpushed commit passed"; expect_hit "g:1 AWS access key id" "ancestor"
# Text that leaves with the pull request is scanned whole.
printf 'summary\nevidence %s\n' "$gh" > "$TMP/pr.txt"
git -C "$U" "${G[@]}" commit -q --allow-empty -m clean
out="$(python3 "$SCAN" "$U" HEAD "$TMP/pr.txt")" && fail "a token in the PR text passed"
expect_hit "(pull request) pr.txt:2 GitHub token" "pr text"
git -C "$U" reset -q --hard origin/main
# A scan that cannot run says so with rc 2.
rc=0; python3 "$SCAN" "$U" no-such-rev >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "an unreadable commit gave rc $rc, not 2"

# --- the runner ---
night() { # name base-branch
  local d="$TMP/$1"
  mkdir -p "$d/state" "$d/runs" "$d/digests" "$d/worktrees"
  cat > "$d/rulebook.yaml" <<EOF
branch_prefix: nightshift/
limits:
  max_open_branches: 5
recon:
  enabled: false
dimensions:
  - docs
repos:
  - path: $d/repo
    mode: branch-fix
    base: $2
    test_cmd: true
EOF
  RULEBOOK="$d/rulebook.yaml" NIGHTSHIFT_AGENT=mock NIGHTSHIFT_OPEN_PR=0 \
  NIGHTSHIFT_STATE_DIR="$d/state" NIGHTSHIFT_RUNS_DIR="$d/runs" \
  NIGHTSHIFT_DIGEST_DIR="$d/digests" NIGHTSHIFT_WORKTREES="$d/worktrees" \
    "$ROOT/bin/nightshift.sh" >"$TMP/out.$1" 2>"$TMP/err.$1" || true
}
repo() { # name readme-line
  local d="$TMP/$1"
  git init -q --bare "$d/remote.git"
  git init -q -b main "$d/repo"
  git -C "$d/repo" remote add origin "$d/remote.git"
  printf '# Demo\n\n%s\n' "$2" > "$d/repo/README.md"
  git -C "$d/repo" "${G[@]}" add -A && git -C "$d/repo" "${G[@]}" commit -q -m initial
  git -C "$d/repo" push -q -u origin main
}
pushed() { git --git-dir="$TMP/$1/remote.git" for-each-ref 'refs/heads/nightshift/*' | wc -l; }

# A) The repo's own commit-msg hook writes a key into the message; the push would send it.
repo A "This is teh demo."
printf '#!/bin/sh\nprintf "aws %%s\\n" %s >> "$1"\n' "$key" > "$TMP/A/repo/.git/hooks/commit-msg"
chmod +x "$TMP/A/repo/.git/hooks/commit-msg"
night A main
[ "$(pushed A)" -eq 0 ] || fail "a push carrying a key was sent" A
grep -q "secret scan found credentials in the commit — NOT pushed" "$TMP/err.A" || fail "no block in the log" A
grep -qE "secret: [0-9a-f]{12} \(message\):[0-9]+ AWS access key id" "$TMP/err.A" || fail "the log does not name place and kind" A
! grep -q "$key" "$TMP/err.A" || fail "the log printed the secret" A
jq -se 'any(.[]; .outcome == "secret-blocked")' "$TMP/A/state/ledger.jsonl" >/dev/null || fail "no secret-blocked row" A
[ -z "$(git -C "$TMP/A/repo" for-each-ref 'refs/heads/nightshift/*')" ] || fail "the local branch was left behind" A
grep -q "secret-blocked" "$(ls -t "$TMP/A/digests"/*.md | head -1)" || fail "the digest does not list the block" A

# B) A key already on the fixed line is in the base: the clean fix ships.
repo B "This is teh demo. $key"
night B main
[ "$(pushed B)" -eq 1 ] || fail "a clean fix next to an existing key was not pushed" B
! grep -q "secret scan" "$TMP/err.B" || fail "the clean fix was flagged" B

echo "test-secret-scan: ok"
