#!/usr/bin/env bash
# hk-hook.sh: Claude Code hooks for hk checks, installed by oneai in $CLAUDE_CONFIG_DIR.
#   hk-hook.sh fix    PostToolUse: format and lint the one file Claude just edited (hk fix --safe)
#   hk-hook.sh stop   Stop: the "stop" profile on all uncommitted changes (hk agent stop-hook)
# Silent on success; on failure hk's diagnostics go to Claude. Does nothing when the project
# wires hk itself (.claude/hooks/hk-fix.sh from `oneai --init`: the project's hooks win),
# has no hk config, or hk is not installed.
d="${CLAUDE_PROJECT_DIR:-}"
[ -n "$d" ] && [ ! -e "$d/.claude/hooks/hk-fix.sh" ] || exit 0
command -v hk >/dev/null || exit 0

case "${1:-}" in
  stop) exec env HK_PROFILE=stop hk --cd "$d" agent stop-hook --target claude-code --timeout 570 ;;
  fix)
    cfg=""
    for c in hk.local.pkl .config/hk.local.pkl hk.pkl .config/hk.pkl; do [ ! -e "$d/$c" ] || cfg=1; done
    [ -n "$cfg" ] || exit 0
    f=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty')
    case "$f" in
      "$d"/*) ;; # only files inside this project
      *) exit 0 ;;
    esac
    [ -f "$f" ] || exit 0 # file was deleted or moved
    hk --cd "$d" --quiet fix --safe -- "$f" >&2 || exit 2
    ;;
esac
