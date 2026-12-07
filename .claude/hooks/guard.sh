#!/usr/bin/env bash
# oneai-managed: PreToolUse hook (Bash|Edit|Write|MultiEdit|Agent|Task|EnterWorktree).
# Denies dangerous and redundant commands, protects files, asks before new suppressions,
# denies secrets in added text. No output = normal permission flow.
# shortcut: regexes on the command string, not a shell parser; enough for Claude's commands.
# shellcheck disable=SC2016 # $HOME in a regex is literal on purpose
command -v jq >/dev/null || exit 0 # fail open
input="$(cat)"
get() { printf '%s' "$input" | jq -r "$1 // empty" 2>/dev/null; }

decide() { # deny|ask REASON
  jq -nc --arg d "$1" --arg r "$2" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'
  exit 0
}
WT="Worktrees are made only with worktrunk: 'wt switch --create <feat-x>--<task> --base <feat-x> --no-cd', then 'tuios delegate --cwd worktrees/<branch> ...'. Read-only agents need no worktree."

# Regexes live in single-quoted variables: inline [[ =~ ]] escaping differs between bash 3.2 and 5.
S='(^|[;&|({`[:space:]])' # start of a command word
E='([;&|)}`[:space:]]|$)' # end of a word
RM=$S'rm[[:space:]]+(-[a-zA-Z]*[rR][a-zA-Z]*|--recursive)([[:space:]]+-[a-zA-Z-]+)*[[:space:]]+"?(/|/\*|~|~/|~/\*|\$HOME|\$\{HOME\}|\*|\.|\.\.)"?'$E
PUSHF=$S'git[[:space:]]+push([[:space:]].*)?[[:space:]](-f|--force|\+[^[:space:]]+)'$E
LEASE=$S'git[[:space:]]+push[[:space:]].*--force-with-lease'
PIPESH='(curl|wget)[^|]*\|[[:space:]]*(sudo[[:space:]]+)?(ba|z|da)?sh'$E
SUBSH='sh[[:space:]]+(-c[[:space:]]+)?["'"'"']?(\$\(|<\()[[:space:]]*(curl|wget)'
NOVERIFY=$S'--no-verify'$E
NOHOOKS=$S'wt[[:space:]].*--no-hooks'$E
RESET=$S'git[[:space:]]+reset[[:space:]].*--hard'
CLEAN=$S'git[[:space:]]+clean[[:space:]]+-[a-zA-Z]*f'
WTCMD=$S'(git[[:space:]]+worktree[[:space:]]+add|claude[[:space:]].*(-w|--worktree|--bg)|tuios[[:space:]]+(fan|worktree|ship|task[[:space:]]+dispatch)|tuios[[:space:]]+delegate[[:space:]].*--isolation[=[:space:]]+worktree)'$E
AGENTBR=$S'git[[:space:]]+(checkout|switch)[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*[^-[:space:]][^[:space:]]*[[:alnum:]]--[[:alnum:]]'
FAST=$S'(just[[:space:]]+fast|[^[:space:]]*checks\.sh[[:space:]]+fast)'$E
FMT=$S'(prettier[[:space:]].*--write|biome[[:space:]]+(format|check|lint)[[:space:]].*--(write|fix|apply)|ruff[[:space:]]+format|ruff[[:space:]]+check[[:space:]].*--fix|eslint[[:space:]].*--fix|oxlint[[:space:]].*--fix|oxfmt|gofmt[[:space:]].*-w|goimports[[:space:]].*-w|shfmt[[:space:]].*-w|cargo[[:space:]]+fmt|rustfmt|black|isort)'$E
CHECKONLY='--(check|diff)'$E

bash_cmd() {
  local raw="$1" c
  [[ $raw =~ $RM ]] && decide deny "Refused: recursive rm of /, ~, \$HOME, * or the current dir. Name the exact path."
  [[ $raw =~ $SUBSH ]] && decide deny "Refused: running a download in a shell. Download it, read it, then run it."
  # The rest is matched without quoted strings and heredoc bodies (commit messages, echo text).
  c="$raw"
  case "$c" in *'<<'*) c="${c%%$'\n'*}" ;; esac
  c="$(printf '%s' "$c" | sed -e "s/'[^']*'/Q/g" -e 's/"[^"]*"/Q/g')"
  [[ $c =~ $LEASE ]] && decide ask "Force push with lease. Confirm?"
  [[ $c =~ $PUSHF ]] && decide deny "Refused: force push. Ask the person; if they agree, they run it themselves."
  [[ $c =~ $PIPESH ]] && decide deny "Refused: piping a download into a shell. Download it, read it, then run it."
  [[ $c =~ $NOVERIFY ]] && decide deny "Refused: --no-verify skips the checks. Fix what they report."
  [[ $c =~ $NOHOOKS ]] && decide deny "Refused: --no-hooks skips 'just verify' before the merge."
  [[ $c =~ $WTCMD ]] && decide deny "$WT"
  [[ $c =~ $AGENTBR ]] && decide deny "Agent branches (<feat>--<task>) live in their worktree: open worktrees/<branch> to look, 'wt -C worktrees/<branch> merge <feat>' to take the work."
  [[ $c =~ $FAST ]] && decide deny "Fast checks run automatically at the end of every turn; silence means they passed."
  if [[ $c =~ $FMT ]] && ! [[ $c =~ $CHECKONLY ]]; then
    decide deny "Formatting and lint fixes run automatically after every edit. Don't run them by hand."
  fi
  [[ $c =~ $RESET ]] && decide ask "git reset --hard discards uncommitted work. Confirm?"
  [[ $c =~ $CLEAN ]] && decide ask "git clean deletes untracked files. Confirm?"
  return 0
}

edit_file() {
  local path="$1" new="$2" old="$3" base
  base="${path##*/}"
  case "$base" in
    .env.example | .env.template | .env.sample) ;;
    .env | .env.*) decide deny "Refused: $base holds secrets. Ask the person to change it." ;;
    package-lock.json | pnpm-lock.yaml | yarn.lock | bun.lock | bun.lockb | uv.lock | poetry.lock | Cargo.lock | go.sum | Gemfile.lock | composer.lock)
      decide deny "Lockfiles change only through the package manager (install/add/remove), never by hand." ;;
    .eslintrc* | eslint.config.* | biome.json | biome.jsonc | .prettierrc* | prettier.config.* | .oxlintrc* | tsconfig*.json | jsconfig.json | \
      ruff.toml | .ruff.toml | mypy.ini | pyrightconfig.json | .golangci* | .shellcheckrc | .editorconfig | .markdownlint* | .yamllint* | \
      clippy.toml | rustfmt.toml | .rustfmt.toml | .pre-commit-config.yaml | lefthook.yml | hk.pkl)
      decide ask "$base is a lint/type/format config. Loosening it needs the person's OK: confirm?" ;;
  esac
  case "$path" in
    */.claude/settings*.json | .claude/settings*.json | */.claude/hooks/* | .claude/hooks/* | */.claude/wt.toml | .claude/wt.toml | */.husky/*)
      decide ask "$base is part of the agent setup (hooks, permissions). Confirm?" ;;
  esac
  # new suppressions: more in the new text than in the text it replaces
  local sup='eslint-disable|oxlint-disable|biome-ignore|@ts-ignore|@ts-expect-error|@ts-nocheck|#[[:space:]]*noqa|#[[:space:]]*type:[[:space:]]*ignore|#[[:space:]]*pylint:[[:space:]]*disable|//[[:space:]]*nolint|shellcheck[[:space:]]+disable|#\[allow\('
  local n o
  n="$(printf '%s' "$new" | grep -cE "$sup")"
  o="$(printf '%s' "$old" | grep -cE "$sup")"
  if [ "$n" -gt "$o" ]; then
    decide ask "Adds a lint/type suppression ($(printf '%s' "$new" | grep -oE "$sup" | head -n1)). Fix the cause instead, or confirm."
  fi
  # secrets in the added text
  if command -v gitleaks >/dev/null && [ -n "$new" ]; then
    printf '%s' "$new" | gitleaks stdin --no-banner --redact -l error --exit-code 3 >/dev/null 2>&1
    [ $? -eq 3 ] && decide deny "The new text looks like a secret (gitleaks). Read it from an environment variable or a gitignored file."
  fi
}

case "$(get .tool_name)" in
  Bash) bash_cmd "$(get .tool_input.command)" ;;
  Write)
    f="$(get .tool_input.file_path)"
    edit_file "$f" "$(get .tool_input.content)" "$(cat "$f" 2>/dev/null)"
    ;;
  Edit) edit_file "$(get .tool_input.file_path)" "$(get .tool_input.new_string)" "$(get .tool_input.old_string)" ;;
  MultiEdit)
    edit_file "$(get .tool_input.file_path)" "$(get '[.tool_input.edits[]?.new_string] | join("\n")')" \
      "$(get '[.tool_input.edits[]?.old_string] | join("\n")')"
    ;;
  # Claude-made worktrees would branch from main (worktrunk plugin) and can't commit under the sandbox.
  Agent | Task) [ "$(get .tool_input.isolation)" = worktree ] && decide deny "$WT" ;;
  EnterWorktree) decide deny "Don't move this session into a worktree. Edit files in an existing worktrees/<branch>, or start a writer with 'wt switch --create' + 'tuios delegate'." ;;
esac
exit 0
