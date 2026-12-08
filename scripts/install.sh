#!/usr/bin/env bash
# Install oneai:  curl -fsSL https://raw.githubusercontent.com/onexbash/oneai/main/scripts/install.sh | bash
# Development:    ./scripts/install.sh --dev   (installs the current branch of this checkout)
# Puts the repo in $XDG_DATA_HOME/oneai, copies bin/oneai to /usr/local/bin and sets up
# the global Claude config ($CLAUDE_CONFIG_DIR) after showing the changes.
set -euo pipefail

REPO_URL="https://github.com/onexbash/oneai.git"
RAW_URL="https://raw.githubusercontent.com/onexbash/oneai/main"
BIN="/usr/local/bin"

# util.sh: next to this script, or from GitHub when piped into bash (no BASH_SOURCE then).
here=""
[ -z "${BASH_SOURCE[0]:-}" ] || here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
if [ -n "$here" ] && [ -f "$here/util.sh" ]; then
  # shellcheck source=/dev/null # path known only at runtime
  source "$here/util.sh"
else
  # shellcheck source=/dev/null
  source <(curl -fsSL "$RAW_URL/scripts/util.sh")
fi
declare -F die >/dev/null || {
  printf 'install.sh: could not load util.sh\n' >&2 # no log_err before util.sh
  exit 1
}

dev=0
case "${1:-}" in
  "") ;;
  --dev) dev=1 ;;
  *) die "unknown option: $1 (usage: install.sh [--dev])" ;;
esac

: "${HOME:?HOME is not set}"
# XDG spec: a relative path is invalid and gets ignored.
[[ ${XDG_DATA_HOME:-} == /* ]] || XDG_DATA_HOME="$HOME/.local/share"
: "${CLAUDE_CONFIG_DIR:=$HOME/.claude}"
[[ $CLAUDE_CONFIG_DIR == /* ]] || die "CLAUDE_CONFIG_DIR must be an absolute path: $CLAUDE_CONFIG_DIR"

# Run as yourself: under sudo, the global setup below would write into root's Claude config.
[ "$(id -u)" -ne 0 ] || die "run install.sh as your user, not with sudo: it asks for sudo itself where needed"
command -v git >/dev/null || die "git is required"

# Source and branch to install: GitHub's main, or with --dev this checkout's current branch.
if [ "$dev" -eq 1 ]; then
  src="$([ -z "$here" ] || git -C "$here" rev-parse --show-toplevel 2>/dev/null)" || src=""
  [ -n "$src" ] || die "--dev needs a checkout: run ./scripts/install.sh --dev inside the oneai repo"
  ref="$(git -C "$src" branch --show-current)"
  [ -n "$ref" ] || die "$src is on a detached HEAD: check out a branch first"
  [ -z "$(git -C "$src" status --porcelain)" ] ||
    log_warn "--dev installs the last commit of '$ref': uncommitted changes in $src are not included"
else
  src="$REPO_URL"
  ref="main"
fi

# Fetch + checkout instead of pull: switches between main and dev branches, and refuses
# (rather than overwrites) when files in the clone were changed by hand.
log_info "installing '$ref' from $src to $XDG_DATA_HOME/oneai"
[ -d "$XDG_DATA_HOME/oneai/.git" ] || git init --quiet "$XDG_DATA_HOME/oneai"
git -C "$XDG_DATA_HOME/oneai" fetch --quiet "$src" "$ref" || die "could not fetch '$ref' from $src"
git -C "$XDG_DATA_HOME/oneai" checkout --quiet -B "$ref" FETCH_HEAD ||
  die "could not check out '$ref' in $XDG_DATA_HOME/oneai (files changed there by hand?)"
[ -f "$XDG_DATA_HOME/oneai/bin/oneai" ] && [ -d "$XDG_DATA_HOME/oneai/files" ] ||
  die "no oneai sources in $XDG_DATA_HOME/oneai"

# /usr/local/bin is owned by root on macOS: only this copy runs with sudo.
if [ -w "$BIN" ]; then
  install -m 0755 "$XDG_DATA_HOME/oneai/bin/oneai" "$BIN/oneai"
else
  command -v sudo >/dev/null || die "$BIN is not writable and sudo is missing"
  log_info "$BIN is owned by root: copying with sudo (you may be asked for your password)"
  sudo install -d "$BIN"
  sudo install -m 0755 "$XDG_DATA_HOME/oneai/bin/oneai" "$BIN/oneai"
fi
log_ok "installed $("$BIN/oneai" --version) ($ref) to $BIN/oneai"

log_info "checking the global Claude config ($CLAUDE_CONFIG_DIR)"
"$BIN/oneai" _global || log_warn "global config not set up; fix the above and run install.sh again"
log_info "next: oneai --init <repo>, then oneai <repo>"
