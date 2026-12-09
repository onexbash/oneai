#!/usr/bin/env bash
# hk-gate.sh: formatting, linting and type checks for Claude Code, run by hk (installed by oneai).
#   mark  (PostToolUse Edit|Write|NotebookEdit)  remember that this session changed files
#   stop  (Stop)  only after changes: hk fixes what it can, then Claude is sent back only for
#                 what is left. The same failures never block twice, missing tools never block.
#                 Waits while a background subagent (test-writer, docs-writer) still writes files.
set -u
input=$(cat)
sid=$(jq -r '.session_id // "default"' <<<"$input")
dir="${XDG_STATE_HOME:-$HOME/.local/state}/claude-hk-gate"
mkdir -p "$dir"
dirty="$dir/$sid.dirty"
last="$dir/$sid.lastfail"
# Output of a step whose program is not installed: the user's job, not Claude's.
not_installed='No such file or directory \(os error 2\)|command not found|: not found|No version is set for shim'

case "${1:-}" in
  mark)
    : >"$dirty"
    exit 0
    ;;
  stop) ;;
  *) exit 0 ;;
esac

find "$dir" -type f -mtime +7 -delete 2>/dev/null # markers of old sessions
# Nothing edited since the last clean run, or no hk on this machine: done.
[ -e "$dirty" ] || exit 0
# A background subagent is still writing: keep the marker, its report resumes Claude and the
# next Stop checks everything. Background shells (a dev server) don't count.
jq -e 'any(.background_tasks[]?; .type == "subagent" and .status == "running")' <<<"$input" >/dev/null 2>&1 && exit 0
command -v hk >/dev/null 2>&1 || exit 0
cwd=$(jq -r '.cwd // empty' <<<"$input")
cd "${cwd:-.}" 2>/dev/null || exit 0
# Not a git repo, or no hk config at its root: nothing to enforce.
root=$(git rev-parse --show-toplevel 2>/dev/null) || root=/nonexistent
config=""
for f in hk.pkl .config/hk.pkl hk.local.pkl .config/hk.local.pkl; do [ ! -e "$root/$f" ] || config=1; done
if [ -z "$config" ]; then
  rm -f "$dirty"
  exit 0
fi

# One pass over the changed files: fixers fix, check-only steps (type checks) check.
if out=$(hk fix --stash none --no-stage --no-fail-fast --format jsonl 2>/dev/null); then
  rm -f "$dirty" "$last"
  exit 0
fi
result=$(jq -c 'select(.event == "run_completed") | .data' <<<"$out" 2>/dev/null | tail -n 1)
# No hk config here, or hk could not start: nothing to enforce.
if [ -z "$result" ]; then
  rm -f "$dirty" "$last"
  exit 0
fi

failed=$(jq -c '[.steps[]? | select(.status == "failed")]' <<<"$result")
missing=$(jq -r --arg m "$not_installed" '[.[] | select((.output // "") | test($m)) | .name] | join(", ")' <<<"$failed")
report=$(jq -r --arg m "$not_installed" '[.[] | select((.output // "") | test($m) | not)
  | "### \(.name)\n\(.output // "(no output)")"] | join("\n\n")' <<<"$failed")
report=$(head -c 8000 <<<"$report")
note=""
[ -z "$missing" ] || note="hk: not installed, so not run: $missing. Install them or remove them from hk.pkl."
# No step failed, so hk itself did (a broken hk.pkl, say): the user's to fix, not Claude's.
if [ -z "$report" ] && [ -z "$missing" ]; then note="hk could not run: $(jq -r '.failure // "unknown error"' <<<"$result"). Run 'hk check' to see why."; fi
sig=$(printf '%s\n%s' "$report" "$missing" | cksum | cut -d' ' -f1)

# Same result as the last stop: Claude couldn't or shouldn't fix it. Let it stop, tell the user.
if [ -f "$last" ] && [ "$(cat "$last")" = "$sig" ]; then
  rm -f "$dirty"
  [ -z "$report" ] || jq -n '{systemMessage: "hk: checks still fail after one retry. Run `hk check` to see them."}'
  exit 0
fi
printf '%s' "$sig" >"$last"
if [ -z "$report" ]; then
  rm -f "$dirty"
  jq -n --arg m "$note" '{systemMessage: $m}'
  exit 0
fi

reason="hk auto-fixed what it could. These checks still fail:

$report

Fix the failures your changes caused, then finish. If a failure was already there before your change, don't fix it. Say so in your summary and finish."
jq -n --arg r "$reason" --arg m "$note" '{decision: "block", reason: $r} + (if $m == "" then {} else {systemMessage: $m} end)'
exit 0
