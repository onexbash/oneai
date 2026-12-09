#!/usr/bin/env bash
# Tests for `oneai --init` / `--uninstall` and the hk hook scripts, on throwaway git repos.
# Needs git, jq, hk; no network (mise is stubbed). Prints only failures; exit 1 if any.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
oneai="$here/bin/oneai"
global_hook="$here/files/global/hooks/hk-hook.sh"
# Physical path: Claude Code passes resolved paths, and hk refuses files outside its (resolved) root.
work="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/oneai-test.XXXXXX")" && pwd -P)"
trap 'rm -rf "$work"' EXIT
# Never touch the real global config; answer every question "no" unless a test says otherwise.
export CLAUDE_CONFIG_DIR="$work/claude-config" NO_COLOR=1 ONEAI_YES=0 WORKTRUNK_PROJECT_CONFIG_PATH=.config/wt.toml
fails=0

fail() {
  printf 'FAIL %s\n' "$*"
  fails=$((fails + 1))
}
check() { # DESC CMD...: CMD must succeed
  local d="$1"
  shift
  "$@" >/dev/null 2>&1 || fail "$d"
}
repo() { # NAME FILE...: new git repo with these empty files; prints its path
  local d="$work/$1" f
  shift
  git init -q "$d"
  for f; do
    mkdir -p "$d/$(dirname "$f")"
    : >"$d/$f"
  done
  printf '%s\n' "$d"
}
init() { # DIR: oneai --init, its output only on failure
  "$oneai" --init "$1" >"$work/log" 2>&1 || {
    fail "oneai --init $1"
    sed 's/^/    /' "$work/log"
  }
}
has_step() { grep -q "\[\"$2\"\]" "$1/hk.pkl"; }
hook() { # DIR JSON SCRIPT [ARG]: run a Claude hook script like Claude Code does; prints "rc output"
  local d="$1" json="$2" out rc
  shift 2
  out="$(printf '%s' "$json" | CLAUDE_PROJECT_DIR="$d" bash "$@" 2>&1)"
  rc=$?
  printf '%s %s' "$rc" "$out"
}
edit_json() { printf '{"tool_name":"Edit","tool_input":{"file_path":"%s"}}' "$1"; }

# --- shell + TOML: only their steps, valid hk.pkl, oneai's settings and hook script ---
d="$(repo shell a.toml)"
printf '#!/usr/bin/env bash\necho hi\n' >"$d/run"
chmod +x "$d/run"
init "$d"
check "shell: hk.pkl has shfmt (extensionless script)" has_step "$d" shfmt
check "shell: hk.pkl has taplo" has_step "$d" taplo
check "shell: hk.pkl has no go steps" bash -c '! grep -q go_fmt "$1"' _ "$d/hk.pkl"
check "shell: hk validate" hk --cd "$d" validate
# shellcheck disable=SC2016 # jq variables
check "shell: settings.json is oneai's" jq -n -e --slurpfile a "$d/.claude/settings.json" \
  --slurpfile b "$here/files/project/settings.json" '$a == $b'
check "shell: hk-fix.sh is executable" test -x "$d/.claude/hooks/hk-fix.sh"
check "shell: CLAUDE.md says hk runs the checks" grep -q 'through hk hooks' "$d/.claude/CLAUDE.md"

# project hook: silent on a clean file; global hook steps aside (project wins), even on a dirty one
printf 'clean\n' >"$d/notes.txt"
r="$(hook "$d" "$(edit_json "$d/notes.txt")" "$d/.claude/hooks/hk-fix.sh")"
[ "$r" = "0 " ] || fail "project hk-fix.sh on a clean file: '$r'"
printf 'dirty   \n' >"$d/dirty.txt"
r="$(hook "$d" "$(edit_json "$d/dirty.txt")" "$global_hook" fix)"
if [ "$r" != "0 " ] || ! grep -q 'dirty   ' "$d/dirty.txt"; then fail "global hook must step aside when the project has hk-fix.sh: '$r'"; fi
r="$(printf '{"stop_hook_active":false}' | CLAUDE_PROJECT_DIR="$d" bash "$global_hook" stop 2>&1)"
[ -z "$r" ] || fail "global stop hook must step aside when the project has hk-fix.sh: '$r'"

# --- every stack: each fragment lands in hk.pkl and the whole file validates ---
d="$(repo all a.sh x.zsh a.ps1 a.toml ci.yml Containerfile pnpm-lock.yaml go.mod pyproject.toml \
  Cargo.toml main.tf playbooks/site.yml roles/r/molecule/default/molecule.yml)"
jq -n '{dependencies: {svelte: "1", next: "1"}, scripts: {build: "vite build"},
  devDependencies: {vitest: "1", "@playwright/test": "1", knip: "1"}}' >"$d/package.json"
init "$d"
for s in shfmt zsh-syntax psscriptanalyzer taplo yamllint hadolint osv_scanner prettier eslint \
  svelte-check tsc vitest-related playwright build knip go_fmt go-test-changed ruff ty cargo_fmt \
  cargo-test tofu tf_lint ansible_lint molecule; do
  check "all: hk.pkl has $s" has_step "$d" "$s"
done
check "all: hk validate" hk --cd "$d" validate

# --- global hook in a repo with hk.pkl but no project hooks: fixes the file, silent ---
d="$(repo global a.txt)"
init "$d"
rm -rf "$d/.claude/hooks/hk-fix.sh" "$d/.config" # no project hook; no TOML, so the checks need only hk
printf 'dirty   \n' >"$d/a.txt"
r="$(hook "$d" "$(edit_json "$d/a.txt")" "$global_hook" fix)"
if [ "$r" != "0 " ] || [ "$(<"$d/a.txt")" != "dirty" ]; then fail "global fix hook: '$r', a.txt: '$(<"$d/a.txt")'"; fi
r="$(hook "$d" "$(edit_json "/elsewhere/a.txt")" "$global_hook" fix)"
[ "$r" = "0 " ] || fail "global fix hook outside the project: '$r'"
r="$(printf '{"stop_hook_active":false}' | CLAUDE_PROJECT_DIR="$d" bash "$global_hook" stop 2>&1)"
[ -z "$r" ] || fail "global stop hook on clean changes: '$r'"
printf 'dirty   \n' >"$d/b.txt"
r="$(printf '{"stop_hook_active":false}' | CLAUDE_PROJECT_DIR="$d" bash "$global_hook" stop 2>&1)"
grep -q '"decision":"block"' <<<"$r" || fail "global stop hook must block on failing checks: '$r'"
d="$(repo nohk a.txt)"
printf 'dirty   \n' >"$d/a.txt"
r="$(hook "$d" "$(edit_json "$d/a.txt")" "$global_hook" fix)"
[ "$r" = "0 " ] || fail "global fix hook without hk.pkl: '$r'"

# --- oneai 0.3 project: merge keeps your settings, migration removes the old checks ---
d="$(repo old a.sh)"
mkdir -p "$d/.claude/hooks" "$d/.claude/skills/verify" "$d/.config"
for f in checks format stop-check; do : >"$d/.claude/hooks/$f.sh"; done
# shellcheck disable=SC2016 # literal $CLAUDE_PROJECT_DIR, as in settings.json
jq -n '{env: {A: "1"}, permissions: {allow: ["Bash(bash .claude/hooks/checks.sh full)", "Bash(ls)"]},
  hooks: {PostToolUse: [{matcher: "Edit", hooks: [{type: "command", command: "bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/format.sh\""}]}],
    Stop: [{hooks: [{type: "command", command: "echo mine"}]}],
    SessionStart: [{hooks: [{type: "command", command: "bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/session-start.sh\""}]}]}}' >"$d/.claude/settings.json"
printf '[pre-merge]\nverify = "bash .claude/hooks/checks.sh full"\n' >"$d/.config/wt.toml"
printf '# old\n\n## Commands\n- Full verify: make verify\n' >"$d/.claude/CLAUDE.md"
printf -- '---\nname: verify\n---\nBuild and run.\n' >"$d/.claude/skills/verify/SKILL.md"
mkdir -p "$work/stub"
printf '#!/bin/sh\necho "$*" >>"%s/mise.log"\n' "$work" >"$work/stub/mise"
chmod +x "$work/stub/mise"
ONEAI_YES=1 PATH="$work/stub:$PATH" init "$d"
ONEAI_YES=1 PATH="$work/stub:$PATH" init "$d" # twice: nothing added twice
s="$d/.claude/settings.json"
check "old: your env kept" jq -e '.env.A == "1"' "$s"
check "old: your hook kept" jq -e 'any(.hooks.Stop[].hooks[]; .command == "echo mine")' "$s"
check "old: checks.sh permission removed" jq -e '.permissions.allow == ["Bash(ls)"]' "$s"
check "old: format.sh hook removed" bash -c '! grep -q format.sh "$1"' _ "$s"
check "old: dead hook removed" bash -c '! grep -q session-start.sh "$1"' _ "$s"
check "old: hk hooks added once" jq -e '[.hooks.Stop[].hooks[] | select(.command | startswith("HK_PROFILE=stop"))] | length == 1' "$s"
check "old: scripts moved to backups" test ! -e "$d/.claude/hooks/checks.sh" -a -e "$d/.claude/hooks/checks.sh.oneai-bak"
check "old: wt.toml verify runs hk" grep -q 'verify = "hk check --all -p stop -p slow"' "$d/.config/wt.toml"
check "old: CLAUDE.md line added under Commands" grep -A1 -q '^## Commands' "$d/.claude/CLAUDE.md"
check "old: CLAUDE.md says hk runs the checks" grep -q 'through hk hooks' "$d/.claude/CLAUDE.md"
check "old: verify skill quiet" test "$(awk 'NR == 2' "$d/.claude/skills/verify/SKILL.md")" = "disable-model-invocation: true"
check "old: verify skill quiet once" test "$(grep -c disable-model-invocation "$d/.claude/skills/verify/SKILL.md")" = 1
check "old: mise use offered shell tools" grep -q '^use .*shellcheck' "$work/mise.log"
# local hooks from `hk install`, or hk's global git hooks (then a local install is skipped)
check "old: hk git hooks" bash -c 'grep -q hk "$1/.git/hooks/pre-commit" || git -C "$1" config --get-regexp "^hook\.hk-"' _ "$d"

# --- uninstall: only oneai's parts go ---
ONEAI_YES=1 "$oneai" --uninstall "$d" >"$work/log" 2>&1 || {
  fail "oneai --uninstall"
  sed 's/^/    /' "$work/log"
}
check "uninstall: your settings kept" jq -e '.env.A == "1" and any(.hooks.Stop[].hooks[]; .command == "echo mine")' "$s"
check "uninstall: hk hooks removed" bash -c '! grep -q "hk-fix.sh\|HK_PROFILE" "$1"' _ "$s"
check "uninstall: hk.pkl removed" test ! -e "$d/hk.pkl"
check "uninstall: hk-fix.sh removed" test ! -e "$d/.claude/hooks/hk-fix.sh"

[ "$fails" -eq 0 ] || exit 1
