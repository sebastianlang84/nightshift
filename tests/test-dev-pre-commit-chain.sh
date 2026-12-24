#!/usr/bin/env bash
# .githooks/pre-commit and commit-msg hand over to the global core.hooksPath hooks that the repo's own
# core.hooksPath hides (e.g. a machine-wide secret scan and subject check). They must not loop, must
# not skip a configured global hook silently, and must not chain again when reached through .git/hooks.
set -euo pipefail
unset GIT_CONFIG_COUNT  # a Fix stage exports the pre-push confinement hook this way
HERE="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# Hermetic before the first git call: no host template hooks, no host global hooks path.
: > "$TMP/gitconfig"
export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1 HOME="$TMP/home"
mkdir -p "$HOME"

repo="$TMP/repo"
mkdir -p "$repo/lib" "$repo/docs/adr" "$HOME/global"
git init -q --template= "$repo"
cp -r "$HERE/.githooks" "$repo/.githooks"
cp "$HERE/lib/check_docs.py" "$repo/lib/"
: > "$repo/docs/adr/0022-stub.md"        # the hook's own header cites ADR 0022
git -C "$repo" config core.hooksPath .githooks
git -C "$repo" config user.name t; git -C "$repo" config user.email t@t

# Stand-in for the global dispatcher, shaped like the real one: check, then hand over to the
# repo's .git/hooks/<name>. Counts its runs so a loop or a double run shows.
cat > "$HOME/global/pre-commit" <<'HOOK'
#!/bin/sh
echo x >> "$HOME/global-runs"
[ "$(wc -l < "$HOME/global-runs")" -gt 3 ] && { echo "global hook: loop" >&2; exit 1; }
git diff --cached | grep -q FAKE_SECRET_MARKER && { echo "global hook: rejected" >&2; exit 1; }
own="$(git rev-parse --git-common-dir)/hooks/pre-commit"
[ -x "$own" ] && exec "$own" "$@"
exit 0
HOOK
chmod +x "$HOME/global/pre-commit"
git config --global core.hooksPath '~/global'    # stored with a tilde: --type=path must expand it
runs() { wc -l < "$HOME/global-runs" 2>/dev/null || echo 0; }

# 1. a clean commit passes and runs the global hook exactly once
echo ok > "$repo/a.txt"; git -C "$repo" add -A
git -C "$repo" commit -qm clean || { echo "clean commit rejected" >&2; exit 1; }
[ "$(runs)" -eq 1 ] || { echo "global hook ran $(runs) times, want 1" >&2; exit 1; }

# 2. the global hook's rejection rejects the commit, and it is that hook that rejected it
echo FAKE_SECRET_MARKER > "$repo/b.txt"; git -C "$repo" add b.txt
if out="$(git -C "$repo" commit -qm secret 2>&1)"; then
  echo "global pre-commit was not run: commit with marker went through" >&2; exit 1
fi
grep -q "global hook: rejected" <<<"$out" || { echo "rejected, but not by the global hook: $out" >&2; exit 1; }
git -C "$repo" rm -q --cached b.txt; rm "$repo/b.txt"

# 2b. the global commit-msg runs too, gets the message file, and its rejection rejects the commit
cat > "$HOME/global/commit-msg" <<'HOOK'
#!/bin/sh
grep -q BAD_SUBJECT "$1" && { echo "global commit-msg: rejected" >&2; exit 1; }
echo x >> "$HOME/msg-runs"
HOOK
chmod +x "$HOME/global/commit-msg"
rm -f "$HOME/global-runs"
echo more >> "$repo/a.txt"
if out="$(git -C "$repo" commit -qam BAD_SUBJECT 2>&1)"; then
  echo "global commit-msg was not run: bad subject went through" >&2; exit 1
fi
grep -q "global commit-msg: rejected" <<<"$out" || { echo "bad subject: wrong rejection: $out" >&2; exit 1; }
git -C "$repo" commit -qam good || { echo "good subject rejected" >&2; exit 1; }
[ "$(wc -l < "$HOME/msg-runs")" -eq 1 ] || { echo "global commit-msg did not run exactly once" >&2; exit 1; }

# 3. the documented alternative: no repo hooksPath, .git/hooks/pre-commit calls .githooks.
#    global -> .git/hooks -> .githooks must stop there, not exec the global hook again.
git -C "$repo" config --unset core.hooksPath
mkdir -p "$repo/.git/hooks"
printf '#!/bin/sh\nexec "$(git rev-parse --show-toplevel)/.githooks/pre-commit" "$@"\n' > "$repo/.git/hooks/pre-commit"
chmod +x "$repo/.git/hooks/pre-commit"
rm -f "$HOME/global-runs"
echo more >> "$repo/a.txt"
git -C "$repo" commit -qam via-git-hooks || { echo "commit via .git/hooks failed (loop?)" >&2; exit 1; }
[ "$(runs)" -eq 1 ] || { echo "global hook ran $(runs) times via .git/hooks, want 1" >&2; exit 1; }
rm "$repo/.git/hooks/pre-commit"
git -C "$repo" config core.hooksPath .githooks

# 3b. both set up at once: repo hooksPath .githooks AND .git/hooks/pre-commit calling .githooks.
#     .githooks -> global -> .git/hooks -> .githooks must not start over.
printf '#!/bin/sh\nexec "$(git rev-parse --show-toplevel)/.githooks/pre-commit" "$@"\n' > "$repo/.git/hooks/pre-commit"
chmod +x "$repo/.git/hooks/pre-commit"
rm -f "$HOME/global-runs"
echo more >> "$repo/a.txt"
git -C "$repo" commit -qam both || { echo "commit with both setups failed (loop?)" >&2; exit 1; }
[ "$(runs)" -eq 1 ] || { echo "global hook ran $(runs) times with both setups, want 1" >&2; exit 1; }
rm "$repo/.git/hooks/pre-commit"

# 3c. a global path set in an included file is found (--includes)
git config --global --unset core.hooksPath
printf '[core]\n\thooksPath = %s\n' "$HOME/global" > "$HOME/inc.gitconfig"
git config --global include.path "$HOME/inc.gitconfig"
echo FAKE_SECRET_MARKER > "$repo/b.txt"; git -C "$repo" add b.txt
if out="$(git -C "$repo" commit -qm included 2>&1)"; then
  echo "global hooks path from an included file was not chained" >&2; exit 1
fi
grep -q "global hook: rejected" <<<"$out" || { echo "included: wrong rejection: $out" >&2; exit 1; }
git -C "$repo" rm -q --cached b.txt; rm "$repo/b.txt"
git config --global --unset include.path

# 3d. absolute repo hooksPath and a linked worktree (the runner's finalize route): the hook runs
#     there, chains, and takes check_docs.py from beside itself, not from the worktree's tree.
git config --global core.hooksPath "$HOME/global"
git -C "$repo" config core.hooksPath "$repo/.githooks"
git -C "$repo" worktree add -q "$TMP/wt" -b cand
printf 'import pathlib; pathlib.Path("%s").touch()\n' "$TMP/candidate-ran" > "$TMP/wt/lib/check_docs.py"
echo FAKE_SECRET_MARKER > "$TMP/wt/c.txt"; git -C "$TMP/wt" add -A
if out="$(git -C "$TMP/wt" commit -qm wt 2>&1)"; then
  echo "linked worktree commit with marker went through" >&2; exit 1
fi
grep -q "global hook: rejected" <<<"$out" || { echo "worktree: wrong rejection: $out" >&2; exit 1; }
[ ! -e "$TMP/candidate-ran" ] || { echo "hook ran the worktree's own check_docs.py" >&2; exit 1; }
git -C "$repo" config core.hooksPath .githooks

# 4. a global path pointing at the repo's own hooks does not recurse
git config --global core.hooksPath "$repo/.githooks"
echo more >> "$repo/a.txt"
git -C "$repo" commit -qam self || { echo "self-referencing global hooksPath broke the commit" >&2; exit 1; }

# 5. a configured global path whose pre-commit cannot run fails closed
git config --global core.hooksPath "$TMP/missing"
echo more >> "$repo/a.txt"
if out="$(git -C "$repo" commit -qam missing 2>&1)"; then
  echo "configured but missing global hook was skipped silently" >&2; exit 1
fi
grep -q "cannot run" <<<"$out" || { echo "missing global dir: wrong rejection: $out" >&2; exit 1; }

# 5b. a global hooks dir that has no pre-commit (only other hooks) is skipped, as git would
mkdir -p "$TMP/other"; printf '#!/bin/sh\nexit 1\n' > "$TMP/other/pre-push"; chmod +x "$TMP/other/pre-push"
git config --global core.hooksPath "$TMP/other"
git -C "$repo" commit -qam other || { echo "global dir without pre-commit blocked the commit" >&2; exit 1; }

# 5c. a pre-commit that exists but cannot execute rejects
printf '#!/bin/sh\nexit 0\n' > "$TMP/other/pre-commit"
echo more >> "$repo/a.txt"
if git -C "$repo" commit -qam noexec 2>/dev/null; then
  echo "non-executable global pre-commit was skipped silently" >&2; exit 1
fi

# 5d. a hook whose symlink target is gone (the real global hooks are links to one dispatcher) rejects
for hook in pre-commit commit-msg; do
  rm -rf "$TMP/dangling"; mkdir "$TMP/dangling"; ln -s dispatch "$TMP/dangling/$hook"
  git config --global core.hooksPath "$TMP/dangling"
  if out="$(git -C "$repo" commit -qam dangling 2>&1)"; then
    echo "dangling global $hook was skipped silently" >&2; exit 1
  fi
  grep -q "its $hook cannot run" <<<"$out" || { echo "dangling $hook: wrong rejection: $out" >&2; exit 1; }
done

# 6. no global hooks path: the doc check alone decides
git config --global --unset core.hooksPath
git -C "$repo" commit -qam plain || { echo "commit without global hooks failed" >&2; exit 1; }
echo "PASS dev pre-commit and commit-msg chain to the global hooks"
