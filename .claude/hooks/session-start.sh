#!/usr/bin/env bash
# oneai-managed: SessionStart hook. Prints a short repo snapshot and the project record
# (.claude/STATE.md) once, so the session starts oriented without spending tool calls.
git rev-parse --git-dir >/dev/null 2>&1 || exit 0
cd "$(git rev-parse --show-toplevel)" || exit 0
echo "## Snapshot (oneai)"
echo "Branch: $(git branch --show-current 2>/dev/null || echo detached)"
if [ "$(cd "$(git rev-parse --git-dir)" && pwd -P)" != "$(cd "$(git rev-parse --git-common-dir)" && pwd -P)" ]; then
  echo "Worktree: agent worktree of $(git worktree list --porcelain | sed -n '1s/^worktree //p'). .claude/STATE.md here is a read-only copy from branch time; the stop hook requires committed work."
else
  echo "Worktree: main checkout"
fi
changes="$(git status --short 2>/dev/null)"
if [ -n "$changes" ]; then
  echo "Changed files:"
  printf '%s\n' "$changes" | head -n 15
  n="$(printf '%s\n' "$changes" | wc -l | tr -d ' ')"
  [ "$n" -le 15 ] || echo "... $((n - 15)) more"
fi
echo "Last commits:"
git log --oneline -5 2>/dev/null
if command -v just >/dev/null && [ -f justfile ]; then echo "just recipes: $(just --summary 2>/dev/null)"; fi
if [ -f .claude/STATE.md ]; then
  echo
  grep -v '^<!--' .claude/STATE.md
fi
exit 0
