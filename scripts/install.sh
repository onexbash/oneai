#!/usr/bin/env bash
# Install oneai:  curl -fsSL https://raw.githubusercontent.com/onexbash/oneai/main/scripts/install.sh | bash
# Clones (or updates) the repo in $XDG_DATA_HOME/oneai, copies bin/oneai to /usr/local/bin
# and sets up the global Claude config ($CLAUDE_CONFIG_DIR) after showing the changes.
# Environment:
#   ONEAI_REPO=<url or path>  repository to clone (default: GitHub; a local checkout installs its branch)
set -euo pipefail

REPO="${ONEAI_REPO:-https://github.com/onexbash/oneai.git}"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}/oneai"
BIN=/usr/local/bin

# -- TTY STYLES -- #
# shellcheck disable=SC2034 # shared style block: not every script uses every style
tty_styles() {
  # Colors only when stdout and stderr are terminals and NO_COLOR is not set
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

# Log Functions (Output)
log_() { _log "$I_MSG" "$@"; }
log_ok() { _log "$I_OK" "$@"; }
log_info() { _log "$I_INFO" "$@"; }
log_skip() { _log "$I_SKIP" "$@"; }
log_warn() { _log "$I_WARN" "$@" >&2; }
log_err() { _log "$I_ERR" "$@" >&2; }
tty_styles

die() {
  log_err "$@"
  exit 1
}

# Run as yourself: under sudo, the global setup below would write into root's Claude config.
[ "$(id -u)" -ne 0 ] || die "run install.sh as your user, not with sudo: it asks for sudo itself where needed"
command -v git >/dev/null || die "git is required"

if [ -d "$DATA/.git" ]; then
  log_info "updating $DATA"
  git -C "$DATA" pull --ff-only --quiet || die "could not update $DATA (local changes or diverged?)"
else
  log_info "cloning $REPO to $DATA"
  mkdir -p "$(dirname "$DATA")"
  git clone --quiet "$REPO" "$DATA" || die "clone failed"
fi
[ -f "$DATA/bin/oneai" ] && [ -d "$DATA/files" ] || die "no oneai sources in $DATA"

# /usr/local/bin is owned by root on macOS: only this copy runs with sudo.
if [ -w "$BIN" ]; then
  install -m 0755 "$DATA/bin/oneai" "$BIN/oneai"
else
  command -v sudo >/dev/null || die "$BIN is not writable and sudo is missing"
  log_info "$BIN is owned by root: copying with sudo (you may be asked for your password)"
  sudo install -d "$BIN"
  sudo install -m 0755 "$DATA/bin/oneai" "$BIN/oneai"
fi
log_ok "installed $("$BIN/oneai" --version) to $BIN/oneai"

log_info "checking the global Claude config (${CLAUDE_CONFIG_DIR:-$HOME/.claude})"
"$BIN/oneai" _global || log_warn "global config not set up; fix the above and run install.sh again"
log_info "next: oneai --init <repo>, then oneai <repo>"
