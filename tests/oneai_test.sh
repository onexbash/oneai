#!/usr/bin/env bash
# Tests for install.sh, the hk-gate / plan-flow / prefer-builtin-tools hooks, `oneai --init` and the tuios session layout.
# Needs git, jq, hk, tuios (the tuios part runs outside a sandbox, else it is skipped). Prints only failures; exit 1 if any.
set -u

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

tty_styles # before NO_COLOR=1 below, which keeps the output of the programs under test plain
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
oneai="$here/bin/oneai"
install="$here/install.sh"
gate="$here/claude/hooks/hk-gate.sh"
flow="$here/claude/hooks/plan-flow.sh"
# Physical paths: hk refuses files outside its (resolved) root.
work="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/oneai-test.XXXXXX")" && pwd -P)"
# Never touch the real config, state or daemon.
export HOME="$work/home" CLAUDE_CONFIG_DIR="$work/claude-config" XDG_STATE_HOME="$work/state" \
  ONEAI_BIN_DIR="$work/bin" NO_COLOR=1 TUIOS_SERVER="oneait$$" # tuios allows 14 characters
mkdir -p "$HOME" "$ONEAI_BIN_DIR"
cleanup() {
  tuios --server "$TUIOS_SERVER" kill-server >/dev/null 2>&1
  rm -rf "/tmp/tuios-$(id -u)/servers/$TUIOS_SERVER" "$work"
}
trap cleanup EXIT
fails=0

fail() {
  log_err "$*"
  fails=$((fails + 1))
}
check() { # DESC CMD...: CMD must succeed
  local d="$1"
  shift
  "$@" >/dev/null 2>&1 || fail "$d"
}
jqt() { # DESC JSON FILTER: FILTER must be truthy on JSON
  printf '%s' "$2" | jq -e "$3" >/dev/null 2>&1 || fail "$1: '$2'"
}
wait_for() { # CMD...: retry up to 5 s
  local n=0
  while [ "$n" -lt 25 ]; do
    n=$((n + 1))
    "$@" >/dev/null 2>&1 && return 0
    sleep 0.2
  done
  return 1
}
cmds() { jq -r '.. | .command? // empty' "$1"; } # every hook command in a settings.json
count() { cmds "$1" | grep -cF -- "$2"; }
expect_count() { # DESC SETTINGS PATTERN N
  local n
  n="$(count "$2" "$3")"
  [ "$n" = "$4" ] || fail "$1: '$3' found $n times, want $4"
}
backups() { find "$1" -name '*.oneai-bak.*' | wc -l | tr -d ' '; }

# --- install.sh ---
inst() { # DESC: run install.sh without a terminal
  bash "$install" >"$work/install.log" 2>&1 </dev/null || {
    fail "install.sh ($1)"
    sed 's/^/    /' "$work/install.log"
  }
}
cfg="$CLAUDE_CONFIG_DIR"
inst fresh
check "install: hk-gate.sh executable" test -x "$cfg/hooks/hk-gate.sh"
check "install: plan-flow.sh executable" test -x "$cfg/hooks/plan-flow.sh"
check "install: prefer-builtin-tools.sh executable" test -x "$cfg/hooks/prefer-builtin-tools.sh"
check "install: docs-writer.md" test -f "$cfg/agents/docs-writer.md"
check "install: test-writer.md" cmp "$cfg/agents/test-writer.md" "$here/claude/agents/test-writer.md"
check "install: oneai binary executable" test -x "$ONEAI_BIN_DIR/oneai"
check "install: CLAUDE.md has the workflow marker" grep -q '<!-- oneai:begin workflow' "$cfg/CLAUDE.md"
check "install: askUserQuestionTimeout set" jq -e 'has("askUserQuestionTimeout")' "$cfg/settings.json"
ours=('hk-gate.sh" mark' 'hk-gate.sh" stop' 'plan-flow.sh" session-start' 'plan-flow.sh" plan-approved'
  '.claude}/hooks/prefer-builtin-tools.sh"')
for p in "${ours[@]}"; do
  expect_count "install fresh" "$cfg/settings.json" "$p" 1
done

# existing config: yours is kept, oneai's old parts are replaced, everything changed is backed up
export CLAUDE_CONFIG_DIR="$work/claude-old"
cfg="$CLAUDE_CONFIG_DIR"
mkdir -p "$cfg/agents" "$cfg/hooks"
# shellcheck disable=SC2016 # literal $CLAUDE_CONFIG_DIR, as in a real settings.json
printf '%s' '{"env":{"A":"1"},"askUserQuestionTimeout":"9m","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo mine"}]}],"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash \"$CLAUDE_CONFIG_DIR/hooks/prefer-builtin-tools.sh\""}]}],"PostToolUse":[{"matcher":"Edit|MultiEdit|Write","hooks":[{"type":"command","command":"bash \"$CLAUDE_CONFIG_DIR/hooks/hk-hook.sh\" fix"}]}]}}' >"$cfg/settings.json"
printf '# mine\nmy text\n\n<!-- oneai:begin workflow (old) -->\nold rule\n<!-- oneai:end workflow -->\n' >"$cfg/CLAUDE.md"
printf 'oneai-managed\n' >"$cfg/agents/explorer.md"
printf 'oneai-managed\n' >"$cfg/agents/test-writer.md"
printf 'oneai-managed\n' >"$cfg/hooks/prefer-builtin-tools.sh"
printf -- '---\nname: mine\n---\n' >"$cfg/agents/mine.md"
cp "$cfg/agents/mine.md" "$work/mine.md.orig"
inst existing
s="$cfg/settings.json"
check "old: env kept" jq -e '.env.A == "1"' "$s"
check "old: askUserQuestionTimeout kept" jq -e '.askUserQuestionTimeout == "9m"' "$s"
expect_count "old: your hook kept" "$s" 'echo mine' 1
expect_count "old: legacy prefer-builtin-tools hook removed" "$s" 'CLAUDE_CONFIG_DIR/hooks/prefer-builtin-tools.sh' 0
expect_count "old: hk-hook hook removed" "$s" 'hk-hook.sh' 0
for p in "${ours[@]}"; do
  expect_count "old: ours present once" "$s" "$p" 1
done
check "old: CLAUDE.md keeps your text" grep -q '^# mine' "$cfg/CLAUDE.md"
check "old: CLAUDE.md drops the old block" bash -c '! grep -q "old rule" "$1"' _ "$cfg/CLAUDE.md"
check "old: CLAUDE.md has one begin marker" test "$(grep -c '<!-- oneai:begin workflow' "$cfg/CLAUDE.md")" = 1
check "old: explorer.md gone" test ! -e "$cfg/agents/explorer.md"
for f in agents/explorer.md agents/test-writer.md hooks/prefer-builtin-tools.sh; do
  check "old: $f backed up" compgen -G "$cfg/$f.oneai-bak.*"
done
for f in agents/test-writer.md hooks/prefer-builtin-tools.sh; do
  check "old: $f replaced by the new one" cmp "$cfg/$f" "$here/claude/$f"
done
check "old: mine.md untouched" cmp "$cfg/agents/mine.md" "$work/mine.md.orig"
check "old: settings.json backed up" compgen -G "$cfg/settings.json.oneai-bak.*"
check "old: CLAUDE.md backed up" compgen -G "$cfg/CLAUDE.md.oneai-bak.*"

# second run changes nothing
cp "$s" "$work/settings.1"
cp "$cfg/CLAUDE.md" "$work/claude-md.1"
nb="$(backups "$cfg")"
sleep 1 # timestamps are per second; a stray backup would show up under a new name
inst again
check "again: settings.json identical" cmp "$s" "$work/settings.1"
check "again: CLAUDE.md identical" cmp "$cfg/CLAUDE.md" "$work/claude-md.1"
[ "$(backups "$cfg")" = "$nb" ] || fail "again: new backup files appeared"

# --- hk-gate.sh ---
gate() { # MODE SID DIR: run the hook like Claude Code does; stdout only
  jq -nc --arg s "$2" --arg c "$3" '{session_id: $s, cwd: $c}' | bash "$gate" "$1" 2>/dev/null
}
grepo() { # NAME STEPS: git repo with an hk.pkl (STEPS inside `steps { }`), committed; prints its path
  local d="$work/$1"
  git init -q "$d"
  git -C "$d" config user.name t
  git -C "$d" config user.email t@example.com
  git -C "$d" config commit.gpgsign false
  printf 'amends "hk:/Config.pkl"\nimport "hk:/Builtins.pkl"\nsteps {\n%s\n}\n' "$2" >"$d/hk.pkl"
  git -C "$d" add -A
  git -C "$d" commit -qm init
  printf '%s\n' "$d"
}
tw='  ["trailing_whitespace"] = Builtins.trailing_whitespace'
notodo='  ["no-todo"] { glob = List("*.txt"); check = "! grep -l TODO {{files}}" }'
missing='  ["missing-tool"] { glob = List("*.txt"); check = "definitely-not-installed-xyz {{files}}" }'

d="$(grepo g1 "$tw")"
printf 'ok\n' >"$d/tracked.txt"
git -C "$d" add tracked.txt
git -C "$d" commit -qm tracked
printf 'x   \n' >"$d/tracked.txt"
printf 'dirty   \n' >"$d/new.txt"
gate mark s1 "$d" >/dev/null
out="$(gate stop s1 "$d")" || fail "gate: stop exit code (fix)"
[ -z "$out" ] || fail "gate: fixable changes must print nothing: '$out'"
[ "$(<"$d/new.txt")" = "dirty" ] || fail "gate: untracked file not fixed"
[ "$(<"$d/tracked.txt")" = "x" ] || fail "gate: tracked file not fixed"

d="$(grepo g2 "$tw
$notodo")"
printf 'TODO\n' >"$d/t.txt"
out="$(gate stop s4 "$d")" || fail "gate: stop exit code (no mark)"
[ -z "$out" ] || fail "gate: no mark must print nothing: '$out'"
gate mark s2 "$d" >/dev/null
out="$(gate stop s2 "$d")" || fail "gate: stop exit code (block)"
jqt "gate: first failure blocks" "$out" '.decision == "block"'
jqt "gate: reason names the step" "$out" '.reason | contains("no-todo")'
gate mark s2 "$d" >/dev/null
out="$(gate stop s2 "$d")" || fail "gate: stop exit code (repeat)"
jqt "gate: same failure only warns" "$out" '(.systemMessage | length > 0) and (has("decision") | not)'

# A background subagent still writing: no check yet, the marker stays. A background shell doesn't count.
bgstop() { # SID DIR TYPE
  jq -nc --arg s "$1" --arg c "$2" --arg t "$3" '{session_id: $s, cwd: $c, background_tasks: [{type: $t, status: "running"}]}' |
    bash "$gate" stop 2>/dev/null
}
gate mark s7 "$d" >/dev/null
out="$(bgstop s7 "$d" subagent)" || fail "gate: stop exit code (background subagent)"
[ -z "$out" ] || fail "gate: running background subagent must print nothing: '$out'"
check "gate: running background subagent keeps the marker" test -e "$XDG_STATE_HOME/claude-hk-gate/s7.dirty"
out="$(bgstop s7 "$d" shell)" || fail "gate: stop exit code (background shell)"
jqt "gate: a background shell doesn't hold the check back" "$out" '.decision == "block"'

d="$(grepo g3 "$missing")"
printf 'x\n' >"$d/x.txt"
gate mark s3 "$d" >/dev/null
out="$(gate stop s3 "$d")" || fail "gate: stop exit code (missing tool)"
jqt "gate: missing tool warns, names the step" "$out" '(.systemMessage | contains("missing-tool")) and (has("decision") | not)'

d="$work/nohk"
git init -q "$d"
printf 'dirty   \n' >"$d/a.txt"
gate mark s5 "$d" >/dev/null
out="$(gate stop s5 "$d")" || fail "gate: stop exit code (no hk.pkl)"
[ -z "$out" ] || fail "gate: repo without hk config must print nothing: '$out'"
mkdir -p "$work/notgit"
gate mark s6 "$work/notgit" >/dev/null
out="$(gate stop s6 "$work/notgit")" || fail "gate: stop exit code (no git)"
[ -z "$out" ] || fail "gate: outside git must print nothing: '$out'"

# --- plan-flow.sh ---
flowrun() { # MODE JSON
  printf '%s' "$2" | bash "$flow" "$1" 2>/dev/null
}
d="$work/pf"
git init -q "$d"
j="$(jq -nc --arg c "$d" '{cwd: $c}')"
out="$(flowrun session-start "$j")" || fail "plan-flow: session-start exit code"
[ -z "$out" ] || fail "plan-flow: no PROJECT.md must print nothing: '$out'"
printf 'unique-project-text-42\n' >"$d/PROJECT.md"
out="$(flowrun session-start "$j")" || fail "plan-flow: session-start exit code (PROJECT.md)"
grep -q 'unique-project-text-42' <<<"$out" || fail "plan-flow: PROJECT.md content missing: '$out'"
[ "$(head -n 1 <<<"$out")" != "unique-project-text-42" ] || fail "plan-flow: header line missing"
j="$(jq -nc --arg c "$d" --arg p "$d/plans/p.md" '{cwd: $c, tool_response: {filePath: $p}}')"
out="$(flowrun plan-approved "$j")" || fail "plan-flow: plan-approved exit code"
jqt "plan-flow: event name" "$out" '.hookSpecificOutput.hookEventName == "PostToolUse"'
jqt "plan-flow: mentions both agents and the plan file" "$out" \
  '.hookSpecificOutput.additionalContext | contains("docs-writer") and contains("test-writer") and contains("/plans/p.md")'

# --- prefer-builtin-tools.sh ---
pbt() { # WANT CMD: WANT is the tool the deny names (Read, Edit, Write) or allow
  local got
  got="$(jq -nc --arg c "$2" '{tool_input: {command: $c}}' | bash "$pbt" 2>/dev/null |
    jq -r '.hookSpecificOutput | select(.permissionDecision == "deny") | .permissionDecisionReason | capture("Use the (?<t>[A-Za-z]+) tool").t')"
  [ "${got:-allow}" = "$1" ] || fail "prefer-builtin-tools: '$2' gives ${got:-allow}, want $1"
}
pbt="$here/claude/hooks/prefer-builtin-tools.sh"
nl=$'\n'
# shellcheck disable=SC2016 # commands as Claude writes them, never expanded here
{
  pbt Read 'cat README.md'
  pbt Read 'head -n 20 src/a.ts'
  pbt Read 'tail -50 log.txt'
  pbt Read 'nl -b a f.sh'
  pbt Read 'cat -n f.sh | head -20'
  pbt Read 'cat f.txt | grep foo'
  pbt Read "sed -n '10,20p' f.txt"
  pbt Read 'sed -n -e 5p f.txt'
  pbt Read 'cd src && cat a.txt'
  pbt Read 'FOO=1 cat f.txt 2>/dev/null'
  pbt Read "find . -name '*.ts' -exec cat {} \\;"
  pbt Read 'ls src | xargs cat'
  pbt Read 'cat f.txt # bash-fallback: the marker is ignored for viewing'
  pbt Edit "sed -i 's/a/b/' f.txt"
  pbt Edit "sed -i.bak -e 's/a/b/' f.txt"
  pbt Edit "gsed --in-place 's/a/b/' f.txt"
  pbt Edit "perl -pi -e 's/a/b/' f.txt"
  pbt Edit "awk -i inplace '{print}' f.txt"
  pbt Edit "find . -name '*.go' -exec sed -i 's/a/b/' {} +"
  pbt Edit "rg -l foo | xargs sed -i 's/foo/bar/'"
  pbt Edit "python3 - <<'EOF'${nl}print(1)${nl}EOF${nl}sed -i 's/a/b/' f.txt"
  pbt Write 'echo hi > f.txt'
  pbt Write 'echo hi >f.txt'
  pbt Write "printf '%s\\n' a >> f.txt"
  pbt Write "cat > f.txt <<'EOF'${nl}line${nl}EOF"
  pbt Write "git status${nl}cat > notes.md <<EOF${nl}hello${nl}EOF"
  pbt Write 'echo x | tee out.txt'
  pbt allow 'make 2>&1 | tail -20'
  pbt allow 'npx vitest run 2>&1 | tail -30'
  pbt allow 'docker logs app | head -50'
  pbt allow 'cat f.json | jq .'
  pbt allow 'tail -f log.txt'
  pbt allow 'tail -n 20 -F app.log'
  pbt allow 'cat a.txt b.txt > c.txt'
  pbt allow 'head -c 100 /dev/urandom | base64'
  pbt allow "awk '{s+=\$1} END {print s}' data.csv"
  pbt allow "sed 's/a/b/' f.txt"
  pbt allow 'git log | sed -n 1,5p'
  pbt allow 'echo hello'
  pbt allow 'echo hello > /dev/null'
  pbt allow 'echo oops >&2'
  pbt allow 'grep -n foo f.txt'
  pbt allow "git commit -m \"\$(cat <<'EOF'${nl}Subject${nl}${nl}cat body.txt${nl}EOF${nl})\""
  pbt allow "cat <<EOF | kubectl apply -f -${nl}cat secret.txt${nl}EOF"
  pbt allow "sed -i 's/a/b/' f.txt # bash-fallback: one regex over 200 files"
  pbt allow "echo hi > f.txt # bash-fallback: Write can't set the file mode"
}
check "prefer-builtin-tools: no jq on PATH fails open" \
  bash -c '[ -z "$(printf "%s" "{\"tool_input\":{\"command\":\"cat f\"}}" | PATH=/nonexistent /bin/bash "$1")" ]' _ "$pbt"

# --- oneai --init ---
init() { "$oneai" --init "$1" >"$work/log" 2>&1 </dev/null || fail "oneai --init $1: $(<"$work/log")"; }
d="$work/init1"
git init -q "$d"
init "$d"
check "init: hk.pkl created" test -f "$d/hk.pkl"
printf '// mine\namends "hk:/Config.pkl"\n' >"$d/hk.pkl"
cp "$d/hk.pkl" "$work/hk.pkl.orig"
init "$d"
check "init: existing hk.pkl byte-identical" cmp "$d/hk.pkl" "$work/hk.pkl.orig"
d="$work/init2"
git init -q "$d"
mkdir -p "$d/.config"
printf 'amends "hk:/Config.pkl"\n' >"$d/.config/hk.pkl"
init "$d"
check "init: .config/hk.pkl counts as hk config" test ! -e "$d/hk.pkl"

# --- tuios layout ---
if ! tuios new "probe$$" --detach >/dev/null 2>&1; then
  log_skip "tuios layout tests: tuios can't start a server here (in a sandbox?)"
else
  tuios kill-session "probe$$" >/dev/null 2>&1
  stubs="$work/stubs"
  mkdir -p "$stubs"
  # shellcheck disable=SC2016 # expanded when the stub runs
  printf '#!/usr/bin/env bash\nprintf %s | tuios agent-hook claude-code >/dev/null 2>&1\nprintf "%%s\\n" "$*" > "%s/claude-args.$$"\nexec sleep 100000\n' \
    "'{\"hook_event_name\":\"SessionStart\",\"session_id\":\"stub\"}'" "$work" >"$stubs/claude"
  printf '#!/usr/bin/env bash\nexec sleep 100000\n' >"$stubs/nvim"
  cp "$stubs/nvim" "$stubs/lazygit"
  chmod +x "$stubs"/*
  oldpath="$PATH"
  export PATH="$stubs:$PATH"

  sess=""
  wins() { tuios list-windows -s "$sess" --json 2>/dev/null; }
  wfield() { # NAME KEY
    wins | jq -r --arg n "$1" --arg k "$2" '[.windows[] | select(.custom_name == $n)][0] | if . == null then empty else .[$k] end'
  }
  geo() { printf '%s %s %s %s %s' "$(wfield "$1" x)" "$(wfield "$1" y)" "$(wfield "$1" width)" "$(wfield "$1" height)" "$(wfield "$1" workspace)"; }
  wsname() { tuios list-workspaces -s "$sess" --json 2>/dev/null | jq -r --arg w "$1" '.workspaces[] | select((.workspace | tostring) == $w) | .name'; }
  nwins() { wins | jq '.windows | length'; }
  nclaude() { find "$work" -maxdepth 1 -name 'claude-args.*' | wc -l | tr -d ' '; }
  expect_geo() { # DESC NAME "X Y W H WS"
    wait_for test "$(geo "$2")" = "$3" || fail "$1: '$2' is '$(geo "$2")', want '$3'"
  }
  expect_field() { # DESC NAME KEY VALUE
    wait_for test "$(wfield "$2" "$3")" = "$4" || fail "$1: '$2'.$3 is '$(wfield "$2" "$3")', want '$4'"
  }
  expect_ws() { # N NAME
    wait_for test "$(wsname "$1")" = "$2" || fail "workspace $1 is '$(wsname "$1")', want '$2'"
  }
  layout() { # all panes of the three workspaces are where they belong
    expect_geo "$1: nvim" nvim "24 0 56 24 1"
    expect_geo "$1: lazygit" lazygit "0 0 24 12 1"
    expect_geo "$1: shell" shell "0 12 24 12 1"
    expect_field "$1: claude width" claude width 56
    expect_field "$1: claude workspace" claude workspace 2
    expect_geo "$1: inbox x/w" inbox "56 $(wfield inbox y) 24 $(wfield inbox height) 2"
    expect_field "$1: inbox x" inbox x 56
    expect_field "$1: state workspace" state workspace 3
    expect_ws 1 Coding
    expect_ws 2 oneai
    expect_ws 3 state
  }

  d="$work/lay.out"
  git init -q "$d"
  sess="lay-out"
  "$oneai" "$d" >"$work/oneai.out" 2>&1 </dev/null || fail "oneai DIR exit code: $(<"$work/oneai.out")"
  grep -q "tuios attach $sess" "$work/oneai.out" || fail "oneai DIR must print 'tuios attach $sess' without a terminal: $(<"$work/oneai.out")"
  layout "fresh"
  wait_for test "$(nclaude)" = 1 || fail "fresh: want exactly one claude start, got $(nclaude)"
  args="$(cat "$work"/claude-args.* 2>/dev/null)"
  grep -q -- '--permission-mode auto' <<<"$args" || fail "claude args lack --permission-mode auto: '$args'"
  grep -q -- '--settings' <<<"$args" || fail "claude args lack --settings: '$args'"
  claude_id="$(wfield claude window_id)"
  [ -n "$claude_id" ] || fail "claude pane not found by name"
  harness="$(tuios list-windows -s "$sess" --json 2>/dev/null | jq -r '[.windows[] | select(.custom_name == "claude")] | length')"
  [ "$harness" = 1 ] || fail "want one pane named claude, got $harness"

  # rerun repairs closed panes and leaves claude alone
  tuios close-window -s "$sess" nvim >/dev/null 2>&1
  tuios close-window -s "$sess" state >/dev/null 2>&1
  "$oneai" "$d" >/dev/null 2>&1 </dev/null || fail "oneai rerun (repair) exit code"
  layout "repair"
  [ "$(wfield claude window_id)" = "$claude_id" ] || fail "repair: claude window_id changed"

  # a renamed claude pane is still found (by harness), no second one starts
  before="$(nwins)"
  tuios set-window -s "$sess" -w claude --name 'fix login' >/dev/null 2>&1
  "$oneai" "$d" >/dev/null 2>&1 </dev/null || fail "oneai rerun (renamed) exit code"
  sleep 1
  [ "$(nclaude)" = 1 ] || fail "renamed: a second claude was started ($(nclaude) starts)"
  [ "$(nwins)" = "$before" ] || fail "renamed: window count $(nwins), want $before"

  # all of workspace 1 closed: tuios renumbers, rerun restores the order and the names
  tuios set-window -s "$sess" -w 'fix login' --name claude >/dev/null 2>&1
  for p in shell nvim lazygit; do tuios close-window -s "$sess" "$p" >/dev/null 2>&1; done
  "$oneai" "$d" >/dev/null 2>&1 </dev/null || fail "oneai rerun (workspace 1 closed) exit code"
  layout "workspace 1 closed"
  [ "$(nclaude)" = 1 ] || fail "workspace 1 closed: claude restarted ($(nclaude) starts)"

  # missing nvim/lazygit: the pane still exists
  mini="$work/mini"
  mkdir -p "$mini"
  for t in tuios git jq bash sh sleep env; do ln -s "$(command -v "$t")" "$mini/$t" 2>/dev/null; done
  cp "$stubs/claude" "$mini/claude"
  d="$work/nonvim"
  git init -q "$d"
  sess="nonvim"
  PATH="$mini:/usr/bin:/bin" "$oneai" "$d" >/dev/null 2>&1 </dev/null || fail "oneai without nvim/lazygit exit code"
  expect_field "no nvim: pane nvim exists" nvim workspace 1
  expect_field "no lazygit: pane lazygit exists" lazygit workspace 1
  PATH="$oldpath"
fi

[ "$fails" -eq 0 ] || exit 1
