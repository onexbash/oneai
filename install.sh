#!/usr/bin/env bash
# install.sh: set up oneai on this machine. Run it from a clone of the repo; safe to run again.
#   1. installs missing tools (claude tuios hk jq nvim lazygit) with Homebrew where it can
#   2. merges the global Claude config into ${CLAUDE_CONFIG_DIR:-~/.claude}, backing up what it changes
#   3. tuios integration install claude-code
#   4. copies bin/oneai to ${ONEAI_BIN_DIR:-/usr/local/bin}
set -euo pipefail

src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
bin="${ONEAI_BIN_DIR:-/usr/local/bin}"
stamp="$(date +%Y%m%d-%H%M%S)"
say() { printf 'oneai: %s\n' "$*"; }
warn() { printf 'oneai: %s\n' "$*" >&2; }
die() {
  warn "$*"
  exit 1
}
have() { command -v "$1" >/dev/null 2>&1; }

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
    say "installing $t with Homebrew"
    # shellcheck disable=SC2046 # "--cask NAME" splits on purpose
    brew install $(brew_pkg "$t") || warn "brew install failed for $t"
    hash -r
  fi
  have "$t" || missing+=("$t")
done
if [ "${#missing[@]}" -gt 0 ]; then
  warn "could not install: ${missing[*]}. Install them yourself, for example:"
  for t in "${missing[@]}"; do warn "  brew install $(brew_pkg "$t")"; done
fi
have jq || die "jq is needed for the rest of the install"

# ------------------------------------------------------- 2. global config ---

# write SRC TARGET: give TARGET the content of SRC, backing up the old one. `cat >` keeps symlinks.
write() {
  if cmp -s "$1" "$2"; then return 0; fi
  mkdir -p "$(dirname "$2")"
  if [ -e "$2" ]; then
    cp "$2" "$2.oneai-bak.$stamp"
    say "updated $2 (backup: $2.oneai-bak.$stamp)"
  else
    say "created $2"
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

for f in hooks/hk-gate.sh hooks/plan-flow.sh agents/docs-writer.md; do
  write "$src/claude/$f" "$cfg/$f"
done
chmod +x "$cfg/hooks/hk-gate.sh" "$cfg/hooks/plan-flow.sh"

# oneai 0.x files, replaced by the above: their hooks and agents slowed Claude down.
for f in agents/doc-writer.md agents/explorer.md agents/output-reader.md agents/test-writer.md \
  hooks/prefer-builtin-tools.sh hooks/hk-hook.sh; do
  if grep -qsE 'oneai-managed|installed by oneai' "$cfg/$f"; then
    mv "$cfg/$f" "$cfg/$f.oneai-bak.$stamp"
    say "removed old $cfg/$f (backup: $f.oneai-bak.$stamp)"
  fi
done

# settings.json: every key and hook kept; oneai 0.x hooks dropped; ours added once (matched by
# command); askUserQuestionTimeout only when unset.
settings="$cfg/settings.json"
if [ -e "$settings" ]; then cp "$settings" "$tmp/current.json"; else echo '{}' >"$tmp/current.json"; fi
jq --slurpfile f "$src/claude/settings.json" '
  def drop_old: if .hooks == null then . else
    .hooks |= (map_values(map(.hooks |= map(select((.command // "") | test("prefer-builtin-tools\\.sh|hk-hook\\.sh") | not)))
      | map(select(.hooks != []))) | with_entries(select(.value != []))) end;
  drop_old
  | reduce ($f[0].hooks | to_entries[]) as $e (.; reduce $e.value[] as $g (.;
      if any(.hooks[$e.key][]?.hooks[]?; .command == $g.hooks[0].command) then . else .hooks[$e.key] += [$g] end))
  | .askUserQuestionTimeout //= $f[0].askUserQuestionTimeout' "$tmp/current.json" >"$tmp/settings.json" ||
  die "can't read $settings as JSON: fix it and run install.sh again"
if ! jq -n -e --slurpfile a "$tmp/settings.json" --slurpfile b "$tmp/current.json" '$a == $b' >/dev/null; then
  write "$tmp/settings.json" "$settings"
fi

# CLAUDE.md: oneai's marked block; the rest of the file stays as it is.
[ -e "$cfg/CLAUDE.md" ] || : >"$tmp/empty"
if with_block "$([ -e "$cfg/CLAUDE.md" ] && echo "$cfg/CLAUDE.md" || echo "$tmp/empty")" >"$tmp/CLAUDE.md"; then
  write "$tmp/CLAUDE.md" "$cfg/CLAUDE.md"
else
  warn "$cfg/CLAUDE.md has a '<!-- oneai:begin workflow' line but no '<!-- oneai:end workflow' line: left unchanged, fix it by hand"
fi

# ---------------------------------------------------------- 3. tuios hooks ---

if have tuios; then
  tuios integration install claude-code || warn "tuios integration install claude-code failed"
else
  warn "tuios missing: its Claude Code integration (agent state, Inbox, notifications) is not installed"
fi

# ---------------------------------------------------------------- 4. oneai ---

if cmp -s "$src/bin/oneai" "$bin/oneai"; then
  say "$bin/oneai is up to date"
elif mkdir -p "$bin" 2>/dev/null && [ -w "$bin" ]; then
  install -m 0755 "$src/bin/oneai" "$bin/oneai"
  say "installed $bin/oneai"
else
  have sudo || die "$bin is not writable and sudo is missing"
  say "$bin is owned by root: copying with sudo (you may be asked for your password)"
  sudo install -d "$bin"
  sudo install -m 0755 "$src/bin/oneai" "$bin/oneai"
  say "installed $bin/oneai"
fi

[ "${#missing[@]}" -eq 0 ] || warn "still missing: ${missing[*]}"
say "done. Next, per project: oneai --init <dir>, then oneai <dir>"
