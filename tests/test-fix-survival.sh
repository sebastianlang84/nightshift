#!/usr/bin/env bash
set -euo pipefail
unset GIT_CONFIG_COUNT

# lib/probe_survival.py (ADR 0043): whether a merged fix held WINDOW days after its verdict.
# One repo, one fix per case, commits back-dated so the 30-day cutoff falls between them:
#   held      later unrelated change              -> held
#   reworked  most added lines rewritten in time  -> not held
#   reverted  `git revert` in time                -> reverted, not held
#   removed   the file deleted in time            -> removed, counted neither way
#   late      rewritten only after the cutoff     -> held
#   fresh     verdict younger than the window     -> pending
#   gone      sha unknown to the repo             -> unknown
#   renamed   file moved unchanged in time        -> held (the lines moved with it)
#   unmerged  its merge commit reverted (-m 1)    -> reverted
#   squashed  replayed on main as a new commit    -> held, measured on the replay (patch-id)
#   (late is held at 30 days and lost at the later checkpoint of ADR 0051)
#   mixed     squashed together with other lines  -> unknown (no equal patch in the base)

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "$ROOT/.test-survival.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "test-fix-survival: $*" >&2; exit 1; }

R="$TMP/repo"
git init -q -b main "$R"
day() { date -u -d "$1 days ago" +%Y-%m-%dT12:00:00Z; }
commit() { # days-ago message
  GIT_AUTHOR_DATE="$(day "$1")" GIT_COMMITTER_DATE="$(day "$1")" \
    git -C "$R" -c user.name=t -c user.email=t@l commit -qam "$2"
}
for f in held reworked reverted removed late fresh other renamed unmerged squashed mixed; do printf 'base of %s\n' "$f" > "$R/$f.txt"; done
git -C "$R" add -A; commit 100 base
for f in held reworked reverted removed late renamed; do printf '%s one\n%s two\n%s three\n%s four\n' $f $f $f $f >> "$R/$f.txt"; commit 90 "fix $f"; done
# A fix that arrives through a merge commit, as the merge job lands them.
git -C "$R" checkout -q -b side
printf 'one\ntwo\nthree\nfour\n' >> "$R/unmerged.txt"; commit 90 "fix unmerged"
git -C "$R" checkout -q main
echo y >> "$R/other.txt"; commit 90 "main moves"
GIT_AUTHOR_DATE="$(day 90)" GIT_COMMITTER_DATE="$(day 90)" \
  git -C "$R" -c user.name=t -c user.email=t@l merge -q --no-ff -m "merge side" side
# Squash merges: the fix commits stay on their own branches; main gets new commits instead.
for f in squashed mixed; do
  git -C "$R" checkout -q -b "sq-$f" main
  printf 'one\ntwo\nthree\nfour\n' >> "$R/$f.txt"; commit 90 "fix $f"
  git -C "$R" checkout -q main
done
echo z >> "$R/other.txt"; commit 90 "main moves again"
GIT_AUTHOR_DATE="$(day 90)" GIT_COMMITTER_DATE="$(day 90)" \
  git -C "$R" -c user.name=t -c user.email=t@l cherry-pick "$(git -C "$R" rev-parse sq-squashed)" >/dev/null
printf 'one\ntwo\nthree\nfour\nfive\n' >> "$R/mixed.txt"; commit 90 "squash mixed with more"
printf 'one\ntwo\n' >> "$R/fresh.txt"; commit 5 "fix fresh"
sha() { # the fix commit; a squashed fix's own commit stays on its branch
  case "$1" in
    squashed|mixed) git -C "$R" rev-parse "sq-$1" ;;
    *) git -C "$R" log --format=%H -1 --grep="^fix $1\$" ;;
  esac
}

echo x >> "$R/other.txt"; commit 80 unrelated
sed -i 's/two/TWO/; s/three/THREE/; s/four/FOUR/' "$R/reworked.txt"; commit 80 rework
GIT_AUTHOR_DATE="$(day 80)" GIT_COMMITTER_DATE="$(day 80)" \
  git -C "$R" -c user.name=t -c user.email=t@l revert --no-edit "$(sha reverted)" >/dev/null
git -C "$R" rm -q removed.txt; commit 80 "drop removed"
git -C "$R" mv renamed.txt moved.txt; commit 80 "move renamed"
GIT_AUTHOR_DATE="$(day 80)" GIT_COMMITTER_DATE="$(day 80)" \
  git -C "$R" -c user.name=t -c user.email=t@l revert --no-edit -m 1 "$(git -C "$R" log --format=%H -1 --grep="^merge side$")" >/dev/null 2>&1 \
  || fail "fixture: could not revert the merge"
# Only git's own revert line counts: a message that merely mentions reverting the held fix does not.
GIT_AUTHOR_DATE="$(day 80)" GIT_COMMITTER_DATE="$(day 80)" git -C "$R" -c user.name=t -c user.email=t@l \
  commit -q --allow-empty -m "note" -m "Do not revert commit $(sha held); it is still needed."
sed -i 's/two/TWO/; s/three/THREE/; s/four/FOUR/' "$R/late.txt"; commit 10 "late rewrite"

L="$TMP/ledger.jsonl"
for f in held reworked reverted removed late renamed unmerged squashed mixed; do
  printf '{"outcome":"verdict","verdict":"merged","item":"i-%s","repo":"%s","sha":"%s","ts":"%s"}\n' \
    "$f" "$R" "$(sha "$f")" "$(day 89)" >> "$L"
done
printf '{"outcome":"verdict","verdict":"merged","item":"i-fresh","repo":"%s","sha":"%s","ts":"%s"}\n' \
  "$R" "$(sha fresh)" "$(day 4)" >> "$L"
printf '{"outcome":"verdict","verdict":"merged","item":"i-gone","repo":"%s","sha":"%s","ts":"%s"}\n' \
  "$R" "0123456789012345678901234567890123456789" "$(day 89)" >> "$L"
# A later verdict decides: a merged item that was then dropped is not measured.
printf '{"outcome":"verdict","verdict":"merged","item":"i-undone","repo":"%s","sha":"%s","ts":"%s"}\n' \
  "$R" "$(sha held)" "$(day 89)" >> "$L"
printf '{"outcome":"verdict","verdict":"dropped","item":"i-undone","repo":"%s","sha":"%s","ts":"%s"}\n' \
  "$R" "$(sha held)" "$(day 88)" >> "$L"

S="$TMP/survival.json"
python3 "$ROOT/lib/probe_survival.py" --ledger "$L" --out "$S" --base "$R" main >/dev/null
got() { jq -r --arg i "i-$1" '.items[] | select(.item==$i) | [.state, (.held|tostring), (.reverted|tostring)] | join(" ")' "$S"; }
[ "$(got held)" = "measured true false" ]       || fail "held: $(got held)"
[ "$(got reworked)" = "measured false false" ]  || fail "reworked: $(got reworked)"
[ "$(got reverted)" = "measured false true" ]   || fail "reverted: $(got reverted)"
[ "$(got removed)" = "removed null false" ]     || fail "removed: $(got removed)"
[ "$(got late)" = "measured true false" ]       || fail "late: $(got late)"
[ "$(got fresh)" = "pending null null" ]        || fail "fresh: $(got fresh)"
[ "$(got gone)" = "unknown null null" ]         || fail "gone: $(got gone)"
[ "$(got renamed)" = "measured true false" ]    || fail "renamed: $(got renamed)"
[ "$(got unmerged)" = "measured false true" ]   || fail "unmerged: $(got unmerged)"
[ "$(got squashed)" = "measured true false" ]   || fail "squashed: $(got squashed)"
[ "$(jq -r '.items[] | select(.item=="i-squashed") | .landed_as' "$S")" = "$(git -C "$R" log --format=%H -1 --grep='^fix squashed$' main)" ] \
  || fail "squashed: not measured on its replay in main"
[ "$(got mixed)" = "unknown null null" ]        || fail "mixed: $(got mixed)"
[ -z "$(got undone)" ]                          || fail "a dropped item was measured"
# A merge taken back by mistake and corrected today keeps its first date (ADR 0052): measured now, not
# pending for another window.
for v in "merged $(day 89)" "dropped $(day 60)" "merged $(day 0)"; do
  printf '{"outcome":"verdict","verdict":"%s","item":"i-corrected","repo":"%s","sha":"%s","ts":"%s"}\n' \
    "${v% *}" "$R" "$(sha held)" "${v#* }" >> "$TMP/corrected.jsonl"
done
python3 "$ROOT/lib/probe_survival.py" --ledger "$TMP/corrected.jsonl" --out "$TMP/corrected.json" --base "$R" main >/dev/null
[ "$(jq -r '.items[0].state' "$TMP/corrected.json")" = measured ] \
  || fail "a corrected verdict restarted the window: $(jq -c '.items[0]' "$TMP/corrected.json")"
jq -e '.repos.repo | .measured==7 and .held==4 and .reverted==2 and .removed==1 and .pending==1 and .unknown==2' "$S" >/dev/null \
  || { jq .repos "$S" >&2; fail "summary counts are wrong"; }

# The fixes that held are followed to the later checkpoints (ADR 0051), and only those.
jq -e '[.later[].window_days] == [90, 180] and all(.later[]; .repos.repo.pending == 4 and .repos.repo.measured == 0)' \
  "$S" >/dev/null || fail "default later checkpoints: $(jq -c '[.later[] | {window_days, repos}]' "$S")"
python3 "$ROOT/lib/probe_survival.py" --ledger "$L" --out "$S" --base "$R" main --later 85 >/dev/null
later() { jq -r --arg i "i-$1" '.later[0].items[] | select(.item==$i) | "\(.state) \(.held)"' "$S"; }
[ "$(later held)" = "measured true" ]  || fail "held at 85 days: $(later held)"
[ "$(later late)" = "measured false" ] || fail "late at 85 days: $(later late)"
[ -z "$(later reworked)" ]             || fail "a fix that did not hold was followed further"
[ "$(got late)" = "measured true false" ] || fail "the later checkpoint changed the 30-day result"
jq -e '.later[0].repos.repo | .measured==4 and .held==3' "$S" >/dev/null || fail "later summary counts are wrong"
jq '(.later[0].items[] | select(.item=="i-late")) += {marker: 1}' "$S" > "$S.m" && mv "$S.m" "$S"
python3 "$ROOT/lib/probe_survival.py" --ledger "$L" --out "$S" --base "$R" main --later 85 >/dev/null
jq -e '.later[0].items[] | select(.item=="i-late") | .marker == 1' "$S" >/dev/null \
  || fail "a matured later measurement was recomputed"

# A matured measurement is cached: rewriting history after it does not change it.
cutoff="$(jq -r '.items[] | select(.item=="i-held") | .cutoff' "$S")"
printf 'x\n' > "$R/held.txt"; commit 1 "wipe held"
# A matured patch-id miss is final too: a marker in its cached record survives the next probe.
jq '(.items[] | select(.item=="i-mixed")) += {marker: 1}' "$S" > "$S.m" && mv "$S.m" "$S"
python3 "$ROOT/lib/probe_survival.py" --ledger "$L" --out "$S" --base "$R" main >/dev/null
jq -e '.items[] | select(.item=="i-mixed") | .marker == 1 and .cutoff != null' "$S" >/dev/null \
  || fail "a matured patch-id miss was recomputed"
[ "$(got held)" = "measured true false" ] || fail "a matured measurement was recomputed"
[ "$(jq -r '.items[] | select(.item=="i-held") | .cutoff' "$S")" = "$cutoff" ] || fail "the cutoff moved"

# The digest's survival line (lib/digest.sh) names unmeasurable fixes, also when none was measured.
prog="$(python3 -c 'import sys; t=open(sys.argv[1]).read(); a=t.index("[ -f \"$SURVIVAL_SNAPSHOT\" ] && jq -r \x27")+len("[ -f \"$SURVIVAL_SNAPSHOT\" ] && jq -r \x27"); print(t[a:t.index("\x27 \"$SURVIVAL_SNAPSHOT\"", a)])' "$ROOT/lib/digest.sh")"
line() { jq -r "$prog" <<<"$1"; }
z='"held":0,"reverted":0,"removed":0'
[ "$(line '{"window_days":30,"repos":{"a":{"measured":0,'"$z"',"unknown":2}}}')" \
  = "- fixes that held 30 days after merge: none measured yet — 2 not measurable (\`harvest.sh survival\` says why)" ] \
  || fail "digest line with unknowns only: $(line '{"window_days":30,"repos":{"a":{"measured":0,'"$z"',"unknown":2}}}')"
[ "$(line '{"window_days":30,"repos":{"a":{"measured":2,"held":1,"reverted":0,"removed":0,"unknown":1}}}')" \
  = "- fixes that held 30 days after merge: a 1/2 — 1 not measurable (\`harvest.sh survival\` says why)" ] \
  || fail "digest line with measured and unknown"
[ -z "$(line '{"window_days":30,"repos":{"a":{"measured":0,'"$z"',"unknown":0}}}')" ] || fail "digest line without data"

[ "$(line '{"window_days":30,"repos":{"a":{"measured":2,"held":2,"reverted":0,"removed":0,"unknown":0}},"later":[{"window_days":90,"repos":{"a":{"measured":2,"held":1}}},{"window_days":180,"repos":{"a":{"measured":0,"held":0}}}]}')" \
  = "- fixes that held 30 days after merge: a 2/2
- of the fixes that held, still in place after 90 days a 1/2" ] || fail "digest line for later checkpoints"

# A repo outside the rulebook is unknown, never guessed.
python3 "$ROOT/lib/probe_survival.py" --ledger "$L" --out "$TMP/none.json" >/dev/null
[ "$(jq '[.items[] | select(.state=="measured")] | length' "$TMP/none.json")" -eq 0 ] \
  || fail "a repo without a base was measured"

# Old adoptions all shared one item id, and old snapshots did not record the branch.
# Rewrite the original repo's base so only its matching frozen measurement can still be used.
other="$TMP/other/repo"
git clone -q "$R" "$other"
L="$TMP/adoptions.jsonl"
S_LEGACY="$TMP/adopted-survival.json"
jq '{schema_version, items: [.items[] | select(.item == "i-held")
  | .item = "orphan-adopt" | del(.branch)]}' "$S" > "$S_LEGACY"
adopted_verdict() { # repo branch sha verdict
  jq -nc --arg r "$1" --arg b "$2" --arg sha "$3" --arg v "$4" --arg ts "$(day 89)" \
    '{outcome:"verdict",item:"orphan-adopt",repo:$r,branch:$b,sha:$sha,verdict:$v,ts:$ts}' >> "$L"
}
adopted_verdict "$R" nightshift/held "$(sha held)" merged
adopted_verdict "$R" nightshift/dropped "$(sha held)" dropped
adopted_verdict "$other" nightshift/reworked "$(sha reworked)" merged
git -C "$R" update-ref refs/heads/main "$(git -C "$R" rev-list --max-parents=0 main)"
report="$(python3 "$ROOT/lib/probe_survival.py" --ledger "$L" --out "$S_LEGACY" \
  --base "$R" main --base "$other" main --print)"
jq -e --arg r "$R" --arg other "$other" --arg cutoff "$cutoff" '
  (.items | length == 2)
  and any(.items[]; .repo == $r and .branch == "nightshift/held"
                   and .state == "measured" and .held and .cutoff == $cutoff)
  and (.repos[$r] | .held == 1 and .measured == 1)
  and (.repos[$other] | .held == 0 and .measured == 1)
' "$S_LEGACY" >/dev/null || fail "legacy adoptions lost their own verdicts or frozen measurement"
[[ "$report" == *"$R"$'\theld 1/1'* && "$report" == *"$other"$'\theld 0/1'* ]] \
  || fail "same-named repositories are not distinguishable in the survival report"

echo "test-fix-survival: ok"
