#!/usr/bin/env bash
# oneai-managed: project checks, detected per stack. Run through `just fast` / `just verify`.
#   checks.sh fast   changed files: lint, types, build, related tests, debug code, lockfile (Stop hook)
#   checks.sh full   everything: format, lint, types, build, all tests, security, CI files (before merge)
#   checks.sh setup  install dependencies (new worktree)
#   checks.sh tools  tools this stack would use but are missing, with the install command
# A check whose tool is missing is skipped. Passing checks print nothing (full: one summary line).
# Failures print the step and its output, at most 40 lines in all, and exit 1.
# Project tools win over global ones (node_modules/.bin, .venv/bin, then PATH).
# worktrees/ (agent worktrees) is never scanned: file lists come from git, other tools get an exclude.
set -u
mode="${1:-full}"
root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$root" || exit 1
log="$(mktemp)" out="$(mktemp)"
trap 'rm -f "$log" "$out"' EXIT
fails=0 ran=0 tests=0 missing=""

# tool NAME: path of the project's or the global binary; empty when missing.
# A mise shim counts only when mise has a version for it here; else the next one on PATH.
tool() {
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
# need NAME: true when installed; otherwise remembered for `checks.sh tools`.
need() {
  [ -n "$(tool "$1")" ] && return 0
  case " $missing " in *" $1 "*) ;; *) missing="$missing $1" ;; esac
  return 1
}
# step LABEL CMD...: run CMD (not in `tools` mode); on failure keep its last 15 lines.
step() {
  case "$1" in test*) tests=1 ;; esac
  [ "$mode" = tools ] && return 0
  ran=$((ran + 1))
  "${@:2}" >"$log" 2>&1 </dev/null && return 0
  fails=$((fails + 1))
  { printf 'FAIL %s\n' "$1"; tail -n 15 "$log" | sed 's/^/  /'; } >>"$out"
}
# each LABEL PATTERN CMD...: CMD with every matching file (changed files in fast mode) as arguments.
each() {
  local list
  list="$(files "$2")"
  [ -n "$list" ] || return 0
  step "$1" sh -c 'printf "%s\n" "$0" | tr "\n" "\0" | xargs -0 "$@"' "$list" "${@:3}"
}

all_files() { # tracked and untracked files that exist (a deletion may not be committed yet)
  git ls-files --cached --others --exclude-standard 2>/dev/null | sort -u | while IFS= read -r f; do
    if [ -f "$f" ]; then printf '%s\n' "$f"; fi
  done
}
changed=""
if [ "$mode" = fast ]; then
  changed="$({
    git diff --name-only HEAD 2>/dev/null
    git ls-files --others --exclude-standard 2>/dev/null
  } | sort -u | while IFS= read -r f; do if [ -f "$f" ]; then printf '%s\n' "$f"; fi; done)"
fi
files() { # PATTERN: matching files, changed ones in fast mode
  if [ "$mode" = fast ]; then printf '%s\n' "$changed"; else all_files; fi | grep -E "$1" | grep -v '^worktrees/'
}
touched() { [ "$mode" != fast ] || [ -n "$(files "$1")" ]; } # PATTERN: run this stack's checks?
full() { [ "$mode" = full ] || [ "$mode" = tools ]; }
cfg() { # FILE...: does any of them exist?
  for c in "$@"; do if [ -e "$c" ]; then return 0; fi; done
  return 1
}

# ------------------------------------------------------------------ setup ---
if [ "$mode" = setup ]; then
  if [ -f package.json ] && [ ! -d node_modules ]; then
    if [ -f pnpm-lock.yaml ]; then pnpm install --frozen-lockfile; elif [ -f yarn.lock ]; then yarn install --immutable; elif cfg bun.lock bun.lockb; then bun install --frozen-lockfile; else npm ci; fi
  fi
  if [ -f uv.lock ] && [ ! -d .venv ]; then uv sync --frozen; fi
  if [ -f go.mod ]; then go mod download; fi
  if [ -f Cargo.toml ]; then cargo fetch --quiet; fi
  exit
fi

# --------------------------------------------------------------- JS / TS ---
JS='\.(js|jsx|ts|tsx|mjs|cjs|mts|cts|svelte|vue|astro)$'
if [ -f package.json ] && touched "$JS|(^|/)package\.json$"; then
  pm=npm
  if [ -f pnpm-lock.yaml ]; then pm=pnpm; elif [ -f yarn.lock ]; then pm=yarn; elif cfg bun.lock bun.lockb; then pm=bun; fi
  script() { jq -e --arg s "$1" '.scripts[$s] != null' package.json >/dev/null 2>&1; }
  # lint (+ format check in full): the linter the project configured, else Biome
  if cfg biome.json biome.jsonc; then
    if need biome; then
      if full; then step biome "$(tool biome)" ci --no-errors-on-unmatched .; else each biome "$JS" "$(tool biome)" lint --no-errors-on-unmatched; fi
    fi
  elif cfg eslint.config.js eslint.config.mjs eslint.config.cjs eslint.config.ts .eslintrc .eslintrc.js .eslintrc.cjs .eslintrc.json .eslintrc.yml; then
    if need eslint; then
      if full; then step eslint "$(tool eslint)" --ignore-pattern 'worktrees/**' .; else each eslint "$JS" "$(tool eslint)" --no-warn-ignored; fi
    fi
  elif [ -n "$(tool oxlint)" ]; then
    each oxlint "$JS" "$(tool oxlint)"
  else need biome; fi
  if full && ! cfg biome.json biome.jsonc; then
    if cfg .prettierrc .prettierrc.json .prettierrc.js .prettierrc.cjs .prettierrc.mjs .prettierrc.yaml .prettierrc.yml prettier.config.js prettier.config.mjs && need prettier; then
      each prettier '\.(js|jsx|ts|tsx|mjs|cjs|svelte|vue|css|scss|json|md|ya?ml|html)$' "$(tool prettier)" --check --log-level warn
    elif [ -n "$(tool oxfmt)" ]; then each oxfmt "$JS" "$(tool oxfmt)" --check; fi
  fi
  # types
  if script typecheck; then
    step typecheck "$pm" run typecheck
  elif script check; then
    step typecheck "$pm" run check
  elif [ -f tsconfig.json ] && need tsc; then step tsc "$(tool tsc)" --noEmit; fi
  # tests
  if [ -n "$(tool vitest)" ]; then
    if full; then step tests "$(tool vitest)" run --passWithNoTests --exclude 'worktrees/**'; else each tests-related "$JS" "$(tool vitest)" related --run --passWithNoTests; fi
  elif [ -n "$(tool jest)" ]; then
    if full; then step tests "$(tool jest)" --passWithNoTests --testPathIgnorePatterns /worktrees/; else each tests-related "$JS" "$(tool jest)" --passWithNoTests --findRelatedTests; fi
  elif script test && ! jq -e '.scripts.test | test("no test specified")' package.json >/dev/null 2>&1; then
    step tests env CI=1 "$pm" test # no runner we can scope: the whole suite, fast mode too
  fi
  if full; then
    if script build; then step build "$pm" run build; fi
    if [ -n "$(tool knip)" ]; then step knip "$(tool knip)" --no-progress; fi
    if [ "$pm" != bun ]; then step audit "$pm" audit --audit-level=high; fi
  elif [ -n "$(files '(^|/)(package\.json|pnpm-lock\.yaml|package-lock\.json|yarn\.lock|bun\.lockb?)$')" ]; then
    case $pm in
      pnpm) step lockfile pnpm install --frozen-lockfile --lockfile-only --ignore-scripts ;;
      yarn) step lockfile yarn install --immutable --mode=skip-build ;;
      bun) step lockfile bun install --frozen-lockfile --dry-run ;;
      npm) step lockfile npm ci --dry-run --ignore-scripts ;;
    esac
  fi
fi

# ---------------------------------------------------------------- Python ---
PY='\.py$'
if cfg pyproject.toml requirements.txt setup.py && touched "$PY|(^|/)(pyproject\.toml|uv\.lock)$"; then
  if need ruff; then
    if full; then step ruff-format "$(tool ruff)" format --check --quiet; fi
    if full; then step ruff "$(tool ruff)" check --quiet; else each ruff "$PY" "$(tool ruff)" check --quiet --force-exclude; fi
  fi
  # types: the checker the project installed or configured
  for t in ty pyright mypy; do
    if [ -x ".venv/bin/$t" ] || grep -q "tool\.$t" pyproject.toml 2>/dev/null; then
      if need "$t"; then
        case $t in ty) step types "$(tool ty)" check --exclude worktrees ;; pyright) step types "$(tool pyright)" ;; mypy) step types "$(tool mypy)" . --exclude worktrees ;; esac
      fi
      break
    fi
  done
  if [ -n "$(tool pytest)" ]; then
    if full; then
      step tests "$(tool pytest)" -q --ignore=worktrees
    elif grep -qs testmon pyproject.toml requirements*.txt; then
      step tests-related "$(tool pytest)" -q --testmon --ignore=worktrees
    else each tests-related '(^|/)(test_[^/]*|[^/]*_test)\.py$' "$(tool pytest)" -q; fi
  fi
  if full; then
    if [ -n "$(tool pip-audit)" ]; then step pip-audit "$(tool pip-audit)" --progress-spinner off; fi
    if [ -n "$(tool bandit)" ]; then step bandit "$(tool bandit)" -q -r . -x ./worktrees,./.venv,./node_modules; fi
    if [ -n "$(tool vulture)" ]; then step vulture "$(tool vulture)" . --exclude worktrees,.venv --min-confidence 80; fi
  elif [ -f uv.lock ] && [ -n "$(files '(^|/)(pyproject\.toml|uv\.lock)$')" ] && need uv; then
    step lockfile uv lock --check
  fi
fi

# -------------------------------------------------------------------- Go ---
if [ -f go.mod ] && touched '\.go$|(^|/)go\.(mod|sum)$'; then
  if need go; then
    if full; then
      step gofmt sh -c 'out="$(gofmt -l $(git ls-files "*.go"))"; [ -z "$out" ] || { echo "not gofmt-ed: $out"; exit 1; }'
      step tests go test ./...
    else
      pkgs="$(files '\.go$' | while IFS= read -r f; do printf './%s\n' "$(dirname "$f")"; done | sort -u)"
      # shellcheck disable=SC2086 # package list, split on purpose
      if [ -n "$pkgs" ]; then step tests-related go test $pkgs; fi
    fi
    step vet go vet ./...
    step build go build ./...
    if full && need golangci-lint; then step golangci-lint golangci-lint run; fi
    if full && need govulncheck; then step govulncheck govulncheck ./...; fi
    if full && [ -n "$(tool gosec)" ]; then step gosec gosec -quiet ./...; fi
  fi
fi

# ------------------------------------------------------------------ Rust ---
if [ -f Cargo.toml ] && touched '\.rs$|(^|/)Cargo\.(toml|lock)$'; then
  if need cargo; then
    if full; then step rustfmt cargo fmt --check; fi
    if [ -n "$(tool cargo-clippy)" ]; then step clippy cargo clippy --quiet --all-targets -- -D warnings; else step check cargo check --quiet --all-targets; fi
    if full; then
      step tests cargo test --quiet
      if need cargo-audit; then step cargo-audit cargo audit -q; fi
      if [ -n "$(tool cargo-machete)" ]; then step cargo-machete cargo machete; fi
    elif [ -n "$(files '(^|/)Cargo\.(toml|lock)$')" ]; then
      step lockfile cargo metadata --locked --format-version 1
    fi
  fi
fi

# ----------------------------------------------------------------- Shell ---
shell_files() { # *.sh, *.bash and extensionless files with a sh/bash shebang
  files '.' | while IFS= read -r f; do
    case "$f" in
      *.sh | *.bash) printf '%s\n' "$f" ;;
      */*.* | *.*) ;;
      *) if head -n1 "$f" 2>/dev/null | grep -qE '^#!.*[/ ](ba)?sh([[:space:]]|$)'; then printf '%s\n' "$f"; fi ;;
    esac
  done
}
sh_list="$(shell_files)"
if [ -n "$sh_list" ]; then
  # shellcheck disable=SC2086 # file list split on purpose (paths without spaces)
  if need shellcheck; then step shellcheck shellcheck -x $sh_list; fi
  if full && need shfmt; then
    fmt=(-i 2)
    if [ -f .editorconfig ]; then fmt=(); fi
    # shellcheck disable=SC2086
    step shfmt shfmt ${fmt[@]+"${fmt[@]}"} -d $sh_list
  fi
  for t in tests/*_test.sh; do
    if [ -f "$t" ]; then step "test $(basename "$t")" bash "$t"; fi
  done
fi

# --------------------------------------------- debug code, new TODOs (fast) ---
if [ "$mode" = fast ]; then
  # shortcut: a regex on added lines, not a parser; move to an ast-grep rule if it flags real code.
  dbg='console\.log\(|^\+[[:space:]]*debugger;?[[:space:]]*$|breakpoint\(\)|pdb\.set_trace|binding\.pry|dbg!\(|\b(T[O]DO|F[I]XME)\b'
  code='\.(js|jsx|ts|tsx|mjs|cjs|svelte|vue|py|go|rs|rb|sh|bash)$'
  tracked="$(git diff --name-only HEAD 2>/dev/null | grep -E "$code")"
  hits="$({
    # shellcheck disable=SC2086 # file list split on purpose
    if [ -n "$tracked" ]; then git diff HEAD -U0 --no-color -- $tracked | grep -E '^\+[^+]' | grep -E "$dbg"; fi
    git ls-files --others --exclude-standard | grep -E "$code" | while IFS= read -r f; do grep -nHE "$dbg" "$f"; done
  } 2>/dev/null)"
  if [ -n "$hits" ]; then
    ran=$((ran + 1)) fails=$((fails + 1))
    { printf 'FAIL leftover debug code or new to-do markers (remove them):\n'; printf '%s\n' "$hits" | head -n 10 | sed 's/^/  /'; } >>"$out"
  fi
fi

# ------------------------------------------------- repo-wide checks (full) ---
if full; then
  if need gitleaks; then
    base="$(git merge-base HEAD "$(git symbolic-ref -q --short refs/remotes/origin/HEAD || echo main)" 2>/dev/null || true)"
    if [ -n "$base" ] && [ "$base" != "$(git rev-parse HEAD 2>/dev/null)" ]; then
      step gitleaks gitleaks git --no-banner --redact -l error --log-opts="$base..HEAD"
    elif git rev-parse -q --verify HEAD >/dev/null; then step gitleaks gitleaks git --no-banner --redact -l error; fi
  fi
  if cfg package-lock.json pnpm-lock.yaml yarn.lock uv.lock poetry.lock Cargo.lock go.sum Gemfile.lock && need osv-scanner; then
    step osv-scanner osv-scanner scan source .
  fi
  if cfg .semgrep.yml .semgrep && [ -n "$(tool semgrep)" ]; then
    step semgrep semgrep scan --config "$(if [ -e .semgrep.yml ]; then echo .semgrep.yml; else echo .semgrep; fi)" --error --quiet --exclude worktrees
  fi
  if need typos; then step typos typos; fi
  if [ -n "$(files '\.md$')" ]; then
    if need lychee; then each lychee '\.md$' lychee --offline --no-progress -q; fi
    if cfg .markdownlint.json .markdownlint.jsonc .markdownlint.yaml .markdownlint.yml .markdownlint-cli2.jsonc .markdownlint-cli2.yaml && need markdownlint-cli2; then
      each markdownlint '\.md$' "$(tool markdownlint-cli2)"
    fi
  fi
  if cfg .yamllint .yamllint.yml .yamllint.yaml && need yamllint; then each yamllint '\.ya?ml$' yamllint -s; fi
  if [ -n "$(files '\.toml$')" ] && need taplo; then each taplo '\.toml$' taplo check; fi
  # JSON validity; JSONC files (tsconfig, editor settings) allow comments, so they are left out
  json="$(files '\.json$' | grep -vE '(^|/)(tsconfig[^/]*|jsconfig|devcontainer)\.json$|^\.vscode/')"
  # shellcheck disable=SC2086 # file list split on purpose
  if [ -n "$json" ]; then step json sh -c 'for f; do jq empty "$f" || exit 1; done' sh $json; fi
  if [ -n "$(files '^\.github/workflows/.*\.ya?ml$')" ]; then
    if need actionlint; then step actionlint actionlint; fi
    if need zizmor; then step zizmor zizmor --offline --min-severity medium .github/workflows; fi
  fi
  if [ -n "$(files '(^|/)(Docker|Container)file[^/]*$|\.dockerfile$')" ] && need hadolint; then
    each hadolint '(^|/)(Docker|Container)file[^/]*$|\.dockerfile$' hadolint
  fi
  if [ -n "$(files '(^|/)migrations?/.*\.sql$')" ]; then
    if [ -n "$(tool squawk)" ]; then each squawk '(^|/)migrations?/.*\.sql$' "$(tool squawk)"; fi
    if [ -f .sqlfluff ] && [ -n "$(tool sqlfluff)" ]; then each sqlfluff '\.sql$' "$(tool sqlfluff)" lint; fi
  fi
fi

# ----------------------------------------------------------------- report ---
if [ "$mode" = tools ]; then
  for t in $missing; do
    case $t in
      biome | eslint | prettier | tsc) printf '%s: %s add -D %s\n' "$t" "${pm:-npm}" "$([ "$t" = tsc ] && echo typescript || echo "$t")" ;;
      ty | pyright | mypy) printf '%s: uv add --dev %s\n' "$t" "$t" ;;
      govulncheck) printf '%s: mise use -g go:golang.org/x/vuln/cmd/govulncheck\n' "$t" ;;
      go | cargo) printf '%s: mise use -g %s\n' "$t" "$([ "$t" = go ] && echo go || echo rust)" ;;
      *) printf '%s: mise use -g %s   (or: brew install %s)\n' "$t" "$t" "$t" ;;
    esac
  done
  [ "$tests" -eq 1 ] || printf 'tests: no test runner detected; add tests so Claude has a check it can run\n'
  exit 0
fi
if [ "$fails" -gt 0 ]; then
  n="$(wc -l <"$out" | tr -d ' ')"
  head -n 40 "$out"
  if [ "$n" -gt 40 ]; then printf '... %s more lines\n' "$((n - 40))"; fi
  exit 1
fi
if [ "$mode" = full ]; then
  printf 'ok: %s checks passed%s\n' "$ran" "${missing:+ (skipped, not installed:$missing; see 'bash .claude/hooks/checks.sh tools')}"
fi
exit 0
