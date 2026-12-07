#!/usr/bin/env bash
# oneai-managed: Stop hook. Runs `checks.sh fast` when the working tree changed since the last
# pass; silent when they pass. In an agent worktree it also refuses to finish with uncommitted
# changes. Failures: exit 2 with the trimmed output. After 3 rounds in a row it lets the turn end
# and tells the person that checks still fail.
set -u
input="$(cat)"
cwd="$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)"
if [ -n "$cwd" ] && [ -d "$cwd" ]; then cd "$cwd" || exit 0; fi
git rev-parse --git-dir >/dev/null 2>&1 || exit 0
cd "$(git rev-parse --show-toplevel)" || exit 0
linked=0
[ "$(cd "$(git rev-parse --git-dir)" && pwd -P)" = "$(cd "$(git rev-parse --git-common-dir)" && pwd -P)" ] || linked=1
state="$(git rev-parse --absolute-git-dir)/oneai-stop" # per worktree
mkdir -p "$state"

active="$(printf '%s' "$input" | jq -r '.stop_hook_active // false' 2>/dev/null)"
rounds="$(cat "$state/rounds" 2>/dev/null || echo 0)"
[ "$active" = true ] || rounds=0
fail() { # MESSAGE
  rounds=$((rounds + 1))
  echo "$rounds" >"$state/rounds"
  if [ "$rounds" -gt 3 ]; then # let the turn end; the person decides
    jq -nc --arg m "oneai: gave up after 3 rounds, still failing: $(printf '%s' "$1" | head -n 1)" '{systemMessage: $m}'
    exit 0
  fi
  printf '%s\n' "$1" >&2
  exit 2
}

# Fingerprint of the work: tracked diff plus untracked file contents.
fp="$({
  git diff HEAD 2>/dev/null
  git ls-files --others --exclude-standard -z 2>/dev/null | xargs -0 cat 2>/dev/null
} | cksum)"
if [ "$fp" != "$(cat "$state/pass" 2>/dev/null)" ]; then
  if out="$(bash .claude/hooks/checks.sh fast 2>&1)"; then
    printf '%s' "$fp" >"$state/pass"
  else
    fail "Fast checks failed (round $((rounds + 1)) of 3). Fix the code, then stop again:
$out"
  fi
fi

if [ "$linked" -eq 1 ] && [ -n "$(git status --porcelain)" ]; then
  fail "This is an agent worktree: commit all your work before you finish (Conventional Commits).
$(git status --short | head -n 20)"
fi
echo 0 >"$state/rounds"
exit 0
