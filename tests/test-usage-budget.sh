#!/usr/bin/env bash
set -euo pipefail
unset GIT_CONFIG_COUNT  # a Fix stage exports the pre-push confinement hook this way; fixtures push main

# Subscription usage cap (ADR 0047): the host's usage command is asked before each pass, repo and
# fix; usage at or above the cap, or an unreadable answer, stops the night before the next
# mutation with the reason in log and digest. A cap without a command refuses the night.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

setup() {
  rm -rf "$TMP/state" "$TMP/runs" "$TMP/digests" "$TMP/worktrees" "$TMP/remote.git" "$TMP/repo"
  mkdir -p "$TMP/state" "$TMP/runs" "$TMP/digests" "$TMP/worktrees"
  git init -q --bare "$TMP/remote.git"
  git init -q -b main "$TMP/repo"
  git -C "$TMP/repo" remote add origin "$TMP/remote.git"
  printf '# Demo\n\nThis is teh demo.\n' > "$TMP/repo/README.md"
  git -C "$TMP/repo" -c user.name=test -c user.email=test@localhost add -A
  git -C "$TMP/repo" -c user.name=test -c user.email=test@localhost commit -q -m initial
  git -C "$TMP/repo" push -q -u origin main
  : > "$TMP/calls"
}

cat > "$TMP/rulebook.yaml" <<EOF
branch_prefix: nightshift/
limits:
  max_open_branches: 5
  max_usage_percent: 90
recon:
  enabled: false
dimensions:
  - docs
repos:
  - path: $TMP/repo
    mode: branch-fix
    test_cmd: true
EOF

# The usage command answers line N of $TMP/answers on its Nth call; past the end, the last line.
cat > "$TMP/usage.sh" <<'EOF'
#!/bin/sh
echo x >> "$T/calls"
n=$(wc -l < "$T/calls")
line=$(sed -n "${n}p" "$T/answers")
[ -n "$line" ] || line=$(tail -n 1 "$T/answers")
[ "$line" != FAIL ] || exit 1
echo "$line"
EOF
chmod +x "$TMP/usage.sh"

run() { # tag [env...] — the extra assignments come last, so they win
  local tag="$1"; shift
  env T="$TMP" NIGHTSHIFT_USAGE_CMD="$TMP/usage.sh" NIGHTSHIFT_USAGE_INTERVAL=0 NIGHTSHIFT_USAGE_RETRY_DELAY=0 \
  RULEBOOK="$TMP/rulebook.yaml" NIGHTSHIFT_AGENT=mock NIGHTSHIFT_OPEN_PR=0 \
  NIGHTSHIFT_STATE_DIR="$TMP/state" NIGHTSHIFT_RUNS_DIR="$TMP/runs" \
  NIGHTSHIFT_DIGEST_DIR="$TMP/digests" NIGHTSHIFT_WORKTREES="$TMP/worktrees" "$@" \
  "$ROOT/bin/nightshift.sh" >"$TMP/out.$tag" 2>"$TMP/err.$tag"
}
branch_count() { git --git-dir="$TMP/remote.git" for-each-ref 'refs/heads/nightshift/*' | wc -l; }
digest() { ls -t "$TMP/digests"/*.md | head -1; }
fail() { echo "test-usage-budget: $1" >&2; cat "$TMP/err.$2" >&2; exit 1; }

# Usage at the cap: stop before any work, reason in log and digest.
setup; echo 90 > "$TMP/answers"
run A
[ "$(branch_count)" -eq 0 ] || fail "shipped at the usage cap" A
grep -q "subscription usage 90% reached the cap of 90% — stop" "$TMP/err.A" || fail "missing usage stop log" A
grep -q "Stopped: subscription usage 90% reached the cap of 90%" "$(digest)" || fail "digest missing usage note" A

# A fraction below the cap rounds up onto it.
setup; echo '89.2 %' > "$TMP/answers"
run B
[ "$(branch_count)" -eq 0 ] || fail "89.2% passed a 90% cap" B
grep -q "subscription usage 89.2% reached the cap of 90% — stop" "$TMP/err.B" || fail "89.2 % not read as 89.2" B

# A whole reading below the cap, written with zero decimals, does not round up.
setup; echo '89.00' > "$TMP/answers"
run B2
[ "$(branch_count)" -eq 1 ] || fail "89.00% stopped a 90% cap" B2

# Low usage at the pass, the cap reached before the repo or before the fix: neither starts.
setup; printf '10\n95\n' > "$TMP/answers"
run C0
[ "$(branch_count)" -eq 0 ] || fail "a repo started past the cap" C0
grep -q "subscription usage 95% reached the cap of 90% — stop before repo" "$TMP/err.C0" || fail "no stop before the repo" C0
setup; printf '10\n10\n95\n' > "$TMP/answers"
run C
[ "$(branch_count)" -eq 0 ] || fail "a fix started past the cap" C
grep -q "subscription usage 95% reached the cap of 90% — stop before fix" "$TMP/err.C" || fail "no stop before fix" C

# The cap reached between two fix rounds: the second round does not start, no ledger row, and the
# night skips the branch advice. The suite passes on the base and fails on the mock's typo fix, so
# the first round goes back to Fix.
setup; printf '10\n10\n10\n95\n' > "$TMP/answers"
sed 's/test_cmd: true/test_cmd: grep -q teh README.md/' "$TMP/rulebook.yaml" > "$TMP/rulebook-red.yaml"
run K RULEBOOK="$TMP/rulebook-red.yaml" NIGHTSHIFT_ADVISORS=mock
[ "$(branch_count)" -eq 0 ] || fail "a second fix round shipped past the cap" K
grep -q "subscription usage 95% reached the cap of 90% — fix stopped after 1 round(s)" "$TMP/err.K" || fail "no stop between fix rounds" K
grep -q "branch advice skipped" "$TMP/err.K" || fail "branch advice ran after a budget stop" K
grep -q "Stopped: subscription usage 95%" "$(digest)" || fail "digest missing the fix-round stop" K
grep -q "_Skipped: subscription usage 95% reached the cap of 90%._" "$(digest)" || fail "digest does not say the advice was skipped" K
[ "$(jq -sr '[.[] | select(.fingerprint != null and .outcome != "finding")] | map(.outcome) | join(",")' "$TMP/state/ledger.jsonl")" = stage-failed ] \
  || fail "a budget-stopped fix is not recorded as one retryable stage-failed row" K

# A wall-clock stop keeps the branch advice.
setup; echo 10 > "$TMP/answers"
run L NIGHTSHIFT_MAX_RUN_SECONDS=0 NIGHTSHIFT_ADVISORS=mock
! grep -q "branch advice skipped" "$TMP/err.L" || fail "a wall-clock stop skipped the branch advice" L

# Low usage throughout: the night ships as usual.
setup; echo 10 > "$TMP/answers"
run D
[ "$(branch_count)" -eq 1 ] || fail "low usage blocked shipping" D
! grep -q "Stopped:" "$(digest)" || fail "stop note under low usage" D

# The interval throttles the command: one call for the whole night.
setup; echo 10 > "$TMP/answers"
run E NIGHTSHIFT_USAGE_INTERVAL=3600
[ "$(wc -l < "$TMP/calls")" -eq 1 ] || fail "usage command ran $(wc -l < "$TMP/calls") times inside one interval" E

# A failing command counts as spent.
setup; echo FAIL > "$TMP/answers"
run F
[ "$(branch_count)" -eq 0 ] || fail "shipped on unreadable usage" F
grep -q "Stopped: subscription usage unreadable" "$(digest)" || fail "digest missing unreadable note" F
grep -q "retrying in 0s" "$TMP/err.F" || fail "no retry before the unreadable stop" F

# A number-less answer with exit 0 is unreadable too.
setup; echo 'about half' > "$TMP/answers"
run F2
[ "$(branch_count)" -eq 0 ] || fail "shipped on a number-less answer" F2

# One failed read followed by a good one: the retry rescues the night.
setup; printf 'FAIL\n10\n' > "$TMP/answers"
run F3
[ "$(branch_count)" -eq 1 ] || fail "a single failed read stopped the night" F3

# Both budgets spent: the time budget, checked first, is the named reason.
setup; echo 95 > "$TMP/answers"
run F4 NIGHTSHIFT_MAX_RUN_SECONDS=0
grep -q "Stopped: time budget (0s) exhausted" "$(digest)" || fail "wrong reason with both budgets spent" F4

# The env cap wins; an empty one switches the cap off.
setup; echo 50 > "$TMP/answers"
run G NIGHTSHIFT_MAX_USAGE_PERCENT=40
[ "$(branch_count)" -eq 0 ] || fail "env cap 40 ignored at 50%" G
grep -q "subscription usage 50% reached the cap of 40%" "$TMP/err.G" || fail "env cap 40 not the named cap" G
setup; echo FAIL > "$TMP/answers"
run H NIGHTSHIFT_MAX_USAGE_PERCENT=
[ "$(branch_count)" -eq 1 ] || fail "empty env cap did not switch the cap off" H

# A cap without a command refuses the night.
setup
rc=0; run I NIGHTSHIFT_USAGE_CMD= || rc=$?
[ "$rc" -eq 2 ] || fail "cap without command: rc=$rc, want 2" I
grep -q "NIGHTSHIFT_USAGE_CMD is not" "$TMP/err.I" || fail "cap without command: no reason" I

# An env cap outside 1..100 or with a leading zero refuses the night.
for bad in 0 090 101 x; do
  setup
  rc=0; run J NIGHTSHIFT_MAX_USAGE_PERCENT="$bad" || rc=$?
  [ "$rc" -eq 2 ] || fail "env cap $bad: rc=$rc, want 2" J
done

# The parser refuses a cap outside 1..100.
for bad in 0 101 high; do
  printf 'limits:\n  max_usage_percent: %s\nrepos:\n  - path: /srv/x\n    mode: branch-fix\n    test_cmd: true\n' "$bad" > "$TMP/bad.yaml"
  if python3 "$ROOT/lib/parse_rulebook.py" "$TMP/bad.yaml" >/dev/null 2>"$TMP/perr"; then
    echo "test-usage-budget: parser accepted max_usage_percent: $bad" >&2; exit 1
  fi
  grep -q "limits.max_usage_percent must be an integer from 1 to 100" "$TMP/perr"
done

echo "test-usage-budget: ok"
