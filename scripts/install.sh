#!/usr/bin/env bash
# Install oneai:  curl -fsSL https://raw.githubusercontent.com/onexbash/oneai/main/scripts/install.sh | bash
# Clones (or updates) the repo, links bin/oneai into $ONEAI_BIN_DIR, sets up the global config.
# Running it again changes nothing and asks nothing when everything is current.
# Environment:
#   ONEAI_INSTALL_DIR  where the repo lives (default ${XDG_DATA_HOME:-~/.local/share}/oneai)
#   ONEAI_BIN_DIR      where the `oneai` link goes (default /usr/local/bin)
#   ONEAI_REPO         git URL to clone (default https://github.com/onexbash/oneai.git)
#   ONEAI_STATE_DIR    backups (default ${XDG_STATE_HOME:-~/.local/state}/oneai)
# Arguments are passed to `oneai --init --global` (e.g. --yes).
set -eu

REPO="${ONEAI_REPO:-https://github.com/onexbash/oneai.git}"
DIR="${ONEAI_INSTALL_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/oneai}"
BIN="${ONEAI_BIN_DIR:-/usr/local/bin}"
STATE_DIR="${ONEAI_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/oneai}"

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
  log_err "$@"
  exit 1
}
ask() { # QUESTION: y/n on the terminal, also under curl | bash; --yes answers yes
  local answer=""
  case " $ARGS " in *" --yes "*) return 0 ;; esac
  if ! { : </dev/tty; } 2>/dev/null; then
    log_skip "no terminal, answered no: $1"
    return 1
  fi
  input_yn answer "$1" </dev/tty 2>/dev/tty || return 1
  case "$answer" in y | Y | yes) return 0 ;; *) return 1 ;; esac
}
ARGS="$*"

# Run as yourself: under sudo the global config would land in root's home.
[ "$(id -u)" -ne 0 ] || die "run install.sh as your user, not with sudo: it asks for sudo itself where needed"
command -v git >/dev/null || die "git is required"

# 1. the repo
if [ -d "$DIR/.git" ]; then
  git -C "$DIR" pull --ff-only -q || log_warn "could not update $DIR (offline or local changes); using it as it is"
elif [ -e "$DIR" ]; then
  die "$DIR exists but is not a git checkout: move it away or set ONEAI_INSTALL_DIR"
else
  log_info "cloning $REPO to $DIR"
  git clone -q "$REPO" "$DIR"
fi

# 2. the command: a link into the repo, so updates need no reinstall
want="$DIR/bin/oneai" link="$BIN/oneai"
if [ "$(readlink "$link" 2>/dev/null || true)" != "$want" ]; then
  SUDO=""
  mkdir -p "$BIN" 2>/dev/null || true
  if [ ! -w "$BIN" ]; then
    command -v sudo >/dev/null || die "$BIN is not writable and sudo is missing: set ONEAI_BIN_DIR=\$HOME/.local/bin"
    log_info "$BIN belongs to root: linking with sudo (you may be asked for your password)"
    SUDO=sudo
  fi
  if [ -e "$link" ] || [ -L "$link" ]; then
    log_info "$link exists ($(readlink "$link" || echo "a file, not a link"))"
    ask "Replace it with a link to $want (the old one is backed up)?" || die "kept $link; oneai is not installed"
    bak="$STATE_DIR/backups/$(date +%Y%m%d-%H%M%S)$BIN"
    mkdir -p "$bak" && cp -P "$link" "$bak/"
  fi
  if [ -n "$SUDO" ]; then sudo mkdir -p "$BIN" && sudo ln -sfn "$want" "$link"; else ln -sfn "$want" "$link"; fi
  log_ok "linked $link -> $want"
fi

# 3. the global config
"$want" --init --global "$@"
log_info "next: cd <project> && oneai --init"
