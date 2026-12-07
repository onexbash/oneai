#!/usr/bin/env bash
# oneai-managed: PostToolUse hook (Edit|Write|MultiEdit). Formats and auto-fixes the edited file,
# silently, with the project's tools first (node_modules/.bin, .venv/bin, then PATH).
# Exit 2 (Claude sees it, at most 40 lines) only for what needs a code change:
# lint errors left after the auto-fix, shellcheck, actionlint, hadolint, conflict markers.
command -v jq >/dev/null || exit 0
f="$(jq -r '.tool_input.file_path // empty' 2>/dev/null)"
[ -n "$f" ] && [ -f "$f" ] || exit 0
root="$(git -C "$(dirname "$f")" rev-parse --show-toplevel 2>/dev/null || dirname "$f")"
cd "$root" || exit 0
problems=""

tool() { # NAME: project binary, else global; a mise shim only when mise has a version for it here
  local p
  if [ -x "node_modules/.bin/$1" ]; then
    printf '%s\n' "node_modules/.bin/$1"
  elif [ -x ".venv/bin/$1" ]; then
    printf '%s\n' ".venv/bin/$1"
  else
    for p in $(type -ap "$1" 2>/dev/null); do
      case "$p" in */mise/shims/*) mise which "$1" >/dev/null 2>&1 || continue ;; esac
      printf '%s\n' "$p"
      return 0
    done
  fi
}
fix() { [ -n "$1" ] && "$@" >/dev/null 2>&1; return 0; }     # TOOL ARGS...: auto-fix, output dropped
check() { # TOOL ARGS...: keep the output when it fails
  local o
  [ -n "$1" ] || return 0
  o="$("$@" 2>&1)" || problems="$problems$o"$'\n'
}
has_cfg() { for c in "$@"; do if [ -e "$c" ]; then return 0; fi; done; return 1; }

case "$f" in
  *.js | *.jsx | *.ts | *.tsx | *.mjs | *.cjs | *.mts | *.cts | *.svelte | *.vue | *.astro | *.json | *.jsonc | *.css | *.scss | *.html | *.md | *.yaml | *.yml)
    code=""
    case "$f" in *.js | *.jsx | *.ts | *.tsx | *.mjs | *.cjs | *.mts | *.cts | *.svelte | *.vue | *.astro) code=1 ;; esac
    if has_cfg biome.json biome.jsonc && [ -n "$(tool biome)" ]; then
      fix "$(tool biome)" check --write --no-errors-on-unmatched "$f"
      [ -z "$code" ] || check "$(tool biome)" lint --no-errors-on-unmatched "$f"
    elif [ -n "$(tool oxfmt)" ] || [ -n "$(tool oxlint)" ]; then
      fix "$(tool oxfmt)" "$f"
      if [ -n "$code" ]; then
        fix "$(tool oxlint)" --fix "$f"
        check "$(tool oxlint)" "$f"
      fi
    else
      fix "$(tool prettier)" --write --log-level silent "$f"
      if [ -n "$code" ] && [ -n "$(tool eslint)" ]; then
        fix "$(tool eslint)" --fix --no-warn-ignored "$f"
        check "$(tool eslint)" --no-warn-ignored "$f"
      fi
    fi
    ;;
  *.py)
    fix "$(tool ruff)" check --fix --quiet "$f"
    fix "$(tool ruff)" format --quiet "$f"
    check "$(tool ruff)" check --quiet "$f"
    ;;
  *.go) if [ -n "$(tool goimports)" ]; then fix "$(tool goimports)" -w "$f"; else fix "$(tool gofmt)" -w "$f"; fi ;;
  *.rs) fix "$(tool rustfmt)" --edition 2021 "$f" ;;
  *.tf | *.tofu) if [ -n "$(tool tofu)" ]; then fix tofu fmt "$f"; else fix "$(tool terraform)" fmt "$f"; fi ;;
esac

# shell: *.sh, *.bash, or a sh/bash shebang
case "$f" in
  *.sh | *.bash) sh=1 ;;
  *) sh="$(head -n1 "$f" 2>/dev/null | grep -cE '^#!.*[/ ](ba)?sh([[:space:]]|$)')" ;;
esac
if [ "$sh" = 1 ]; then
  if [ -f .editorconfig ]; then fix "$(tool shfmt)" -w "$f"; else fix "$(tool shfmt)" -i 2 -w "$f"; fi
  check "$(tool shellcheck)" -x "$f"
fi
case "$f" in
  */.github/workflows/*.yml | */.github/workflows/*.yaml | .github/workflows/*) check "$(tool actionlint)" "$f" ;;
  *Dockerfile* | *Containerfile* | *.dockerfile) check "$(tool hadolint)" "$f" ;;
esac

# generated code: rerun the project's generator when its schema changed
case "$f" in
  *schema.prisma) fix "$(tool prisma)" generate ;;
  *.graphql | *.gql | *openapi*.y*ml | *openapi*.json | *swagger*.y*ml | *swagger*.json)
    if [ -f package.json ]; then
      for s in codegen generate; do
        if jq -e --arg s "$s" '.scripts[$s] != null' package.json >/dev/null 2>&1; then
          pm=npm
          if [ -f pnpm-lock.yaml ]; then pm=pnpm; elif [ -f yarn.lock ]; then pm=yarn; fi
          check "$pm" run --silent "$s"
          break
        fi
      done
    fi
    ;;
esac

# text hygiene: final newline, conflict markers
if grep -Iq . "$f" 2>/dev/null; then
  if [ -n "$(tail -c1 "$f")" ]; then printf '\n' >>"$f"; fi
  m="$(grep -nE '^(<<<<<<<|>>>>>>>) ' "$f" | head -n 5)"
  [ -z "$m" ] || problems="${problems}conflict markers in $f:"$'\n'"$m"$'\n'
fi

if [ -n "$problems" ]; then
  printf '%s\n' "$f needs a code change:" "$(printf '%s' "$problems" | head -n 40)" >&2
  exit 2
fi
exit 0
