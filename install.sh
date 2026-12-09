#!/usr/bin/env bash
# install.sh: set up oneai on this machine. Run it from a clone of the repo; safe to run again.
#   1. installs missing tools (claude tuios hk jq nvim lazygit) with Homebrew where it can
#   2. merges the global Claude config into ${CLAUDE_CONFIG_DIR:-~/.claude}, backing up what it changes
#   3. tuios integration install claude-code
#   4. copies bin/oneai to ${ONEAI_BIN_DIR:-/usr/local/bin}
set -euo pipefail

# -- TTY STYLES -- #
tty_styles() {
  # Colors only when stdout and stderr are terminals and NO_COLOR is not set
  # shellcheck disable=SC2034 # the full palette, even colors this script doesn't use
  if [[ -t 1 && -t 2 && -z ${NO_COLOR-} ]]; then
    C_RED=$'\033[1;31m' C_GREEN=$'\033[1;32m' C_YELLOW=$'\033[1;33m'
    C_BLUE=$'\033[1;34m' C_PURPLE=$'\033[1;35m' C_CYAN=$'\033[1;36m'
    C_WHITE=$'\033[1;37m' C_GRAY=$'\033[0;90m' C_RESET=$'\033[0m'
  else
    C_RED="" C_GREEN="" C_YELLOW="" C_BLUE="" C_PURPLE="" C_CYAN="" C_WHITE="" C_GRAY="" C_RESET=""
  fi
  # Styled Output Variables
  I_MSG="${C_PURPLE}" # Output Variable without Prefix for Standard Messages
  I_SKIP="${C_GRAY}[${C_CYAN} SKIP ${C_GRAY}]${C_RESET} "
  I_WARN="${C_GRAY}[${C_YELLOW} WARN ${C_GRAY}]${C_RESET} "
  I_OK="${C_GRAY}[${C_GREEN} OK ${C_GRAY}]${C_RESET} "
  I_INFO="${C_GRAY}[${C_PURPLE} INFO ${C_GRAY}]${C_RESET} "
  I_ERR="${C_GRAY}[${C_RED} ERROR ${C_GRAY}]${C_RESET} "
  # Styled Input Variables
  I_INPUT="${C_GRAY}[${C_BLUE}  ${C_GRAY}]${C_RESET} "
  I_ASK="${C_GRAY}[${C_BLUE} ? ${C_GRAY}]${C_RESET} "
  I_YN="${C_GRAY}[${C_BLUE} y/n ${C_GRAY}]${C_RESET} "
}

# Shared Log Wrapper for Log Functions below
_log() {
  local style=$1
  shift
  printf '%s%s%s\n' "$style" "$*" "$C_RESET"
}

# Shared Input Wrapper for Prompts with user-input below
# _input [-s] <style> <var_name> <message...>   (-s: hidden input, e.g. for secrets)
_input() {
  local __input_silent=""
  if [[ ${1-} == -s ]]; then
    __input_silent=1
    shift
  fi
  local __input_style=$1 __input_var=$2 __input_rc=0
  shift 2
  printf '%s%s%s ' "$__input_style" "$*" "$C_RESET" >&2
  # Store User Input in the Variable named by the caller
  if [[ -n $__input_silent ]]; then
    IFS= read -rs "${__input_var:?_input: missing variable name}" || __input_rc=$?
    printf '\n' >&2 # hidden input: the Enter key is not echoed
  else
    IFS= read -r "${__input_var:?_input: missing variable name}" || __input_rc=$?
  fi
  return "$__input_rc"
}

# Log Functions (Output)
log_() { _log "$I_MSG" "$@"; }
log_ok() { _log "$I_OK" "$@"; }
log_info() { _log "$I_INFO" "$@"; }
log_skip() { _log "$I_SKIP" "$@"; }
log_warn() { _log "$I_WARN" "$@" >&2; }
log_err() { _log "$I_ERR" "$@" >&2; }
# Log Functions (Input)
# Usage: input_ask var_name "Please enter X:"
input_() { _input "$I_INPUT" "$@"; }
input_ask() { _input "$I_ASK" "$@"; }
input_yn() { _input "$I_YN" "$@"; }
input_secret() { _input -s "$I_ASK" "$@"; }

tty_styles
die() {
  log_err "$*"
  exit 1
}
have() { command -v "$1" >/dev/null 2>&1; }

src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
bin="${ONEAI_BIN_DIR:-/usr/local/bin}"
stamp="$(date +%Y%m%d-%H%M%S)"

[ "$(id -u)" -ne 0 ] || die "run install.sh as your user, not with sudo: it asks for sudo itself where needed"
[[ $cfg == /* ]] || die "CLAUDE_CONFIG_DIR must be an absolute path: $cfg"

# ---------------------------------------------------------------- 1. tools ---

brew_pkg() { # TOOL: what to pass to brew install
  case "$1" in
    claude) echo "--cask claude-code" ;;
    tuios) echo gaurav-gosain/tap/tuios ;;
    nvim) echo neovim ;;
    *) echo "$1" ;;
  esac
}
missing=()
for t in claude tuios hk jq nvim lazygit; do
  have "$t" && continue
  if have brew; then
    log_info "installing $t with Homebrew"
    # shellcheck disable=SC2046 # "--cask NAME" splits on purpose
    brew install $(brew_pkg "$t") || log_warn "brew install failed for $t"
    hash -r
  fi
  if have "$t"; then log_ok "installed $t"; else
    missing+=("$t")
    log_warn "could not install $t: install it yourself, for example: brew install $(brew_pkg "$t")"
  fi
done
have jq || die "jq is needed for the rest of the install"

# ------------------------------------------------------- 2. global config ---

# write SRC TARGET: give TARGET the content of SRC, backing up the old one. `cat >` keeps symlinks.
write() {
  if cmp -s "$1" "$2"; then
    log_skip "$2 is up to date"
    return 0
  fi
  mkdir -p "$(dirname "$2")"
  if [ -e "$2" ]; then
    cp "$2" "$2.oneai-bak.$stamp"
    log_ok "updated $2 (backup: $2.oneai-bak.$stamp)"
  else
    log_ok "created $2"
  fi
  cat "$1" >"$2"
}

# with_block FILE: FILE with oneai's CLAUDE.md block replaced in place, or appended.
# A begin marker without an end marker: exit 3, prints nothing.
with_block() {
  awk -v blk="$src/claude/CLAUDE.md" -v b='<!-- oneai:begin workflow' -v e='<!-- oneai:end workflow' '
    BEGIN { while ((getline l < blk) > 0) want[++nb] = l }
    { f[++n] = $0 }
    END {
      for (i = 1; i <= n; i++) if (index(f[i], b) == 1) { s = i; break }
      if (s) { for (t = s; t <= n && index(f[t], e) != 1; t++); if (t > n) exit 3 }
      for (i = 1; i <= n; i++) {
        if (i == s) { for (k = 1; k <= nb; k++) print want[k]; i = t; continue }
        print f[i]
      }
      if (!s) { if (n > 0) print ""; for (k = 1; k <= nb; k++) print want[k] }
    }' "$1"
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

for f in hooks/hk-gate.sh hooks/plan-flow.sh hooks/prefer-builtin-tools.sh agents/docs-writer.md agents/test-writer.md; do
  write "$src/claude/$f" "$cfg/$f"
done
chmod +x "$cfg/hooks/hk-gate.sh" "$cfg/hooks/plan-flow.sh" "$cfg/hooks/prefer-builtin-tools.sh"

# oneai 0.x files, replaced by the above: their hooks and agents slowed Claude down.
for f in agents/doc-writer.md agents/explorer.md agents/output-reader.md hooks/hk-hook.sh; do
  if grep -qsE 'oneai-managed|installed by oneai' "$cfg/$f"; then
    mv "$cfg/$f" "$cfg/$f.oneai-bak.$stamp"
    log_ok "removed old $cfg/$f (backup: $f.oneai-bak.$stamp)"
  fi
done

# settings.json: every key and hook kept; oneai 0.x hook commands dropped (ours stay where they
# are); ours added once (matched by command); askUserQuestionTimeout only when unset.
settings="$cfg/settings.json"
if [ -e "$settings" ]; then cp "$settings" "$tmp/current.json"; else echo '{}' >"$tmp/current.json"; fi
jq --slurpfile f "$src/claude/settings.json" '
  [$f[0].hooks[][].hooks[].command] as $ours
  | def old: (.command // "") | test("prefer-builtin-tools\\.sh|hk-hook\\.sh") and (IN($ours[]) | not);
  if .hooks == null then . else
    .hooks |= (map_values(map(.hooks |= map(select(old | not))) | map(select(.hooks != []))) | with_entries(select(.value != [])))
  end
  | reduce ($f[0].hooks | to_entries[]) as $e (.; reduce $e.value[] as $g (.;
      if any(.hooks[$e.key][]?.hooks[]?; .command == $g.hooks[0].command) then . else .hooks[$e.key] += [$g] end))
  | .askUserQuestionTimeout //= $f[0].askUserQuestionTimeout' "$tmp/current.json" >"$tmp/settings.json" ||
  die "can't read $settings as JSON: fix it and run install.sh again"
if jq -n -e --slurpfile a "$tmp/settings.json" --slurpfile b "$tmp/current.json" '$a == $b' >/dev/null; then
  log_skip "$settings is up to date"
else
  write "$tmp/settings.json" "$settings"
fi

# CLAUDE.md: oneai's marked block; the rest of the file stays as it is.
[ -e "$cfg/CLAUDE.md" ] || : >"$tmp/empty"
if with_block "$([ -e "$cfg/CLAUDE.md" ] && echo "$cfg/CLAUDE.md" || echo "$tmp/empty")" >"$tmp/CLAUDE.md"; then
  write "$tmp/CLAUDE.md" "$cfg/CLAUDE.md"
else
  log_warn "$cfg/CLAUDE.md has a '<!-- oneai:begin workflow' line but no '<!-- oneai:end workflow' line: left unchanged, fix it by hand"
fi

# ---------------------------------------------------------- 3. tuios hooks ---

if have tuios; then
  tuios integration install claude-code || log_warn "tuios integration install claude-code failed"
else
  log_warn "tuios missing: its Claude Code integration (agent state, Inbox, notifications) is not installed"
fi

# ---------------------------------------------------------------- 4. oneai ---

if cmp -s "$src/bin/oneai" "$bin/oneai"; then
  log_skip "$bin/oneai is up to date"
elif mkdir -p "$bin" 2>/dev/null && [ -w "$bin" ]; then
  install -m 0755 "$src/bin/oneai" "$bin/oneai"
  log_ok "installed $bin/oneai"
else
  have sudo || die "$bin is not writable and sudo is missing"
  log_info "$bin is owned by root: copying with sudo (you may be asked for your password)"
  sudo install -d "$bin"
  sudo install -m 0755 "$src/bin/oneai" "$bin/oneai"
  log_ok "installed $bin/oneai"
fi

[ "${#missing[@]}" -eq 0 ] || log_warn "still missing: ${missing[*]}"
log_ok "done"
log_ "Next, in each project: oneai --init <dir>, then oneai <dir>"
