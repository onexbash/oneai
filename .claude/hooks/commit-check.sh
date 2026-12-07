#!/usr/bin/env bash
# oneai-managed: PostToolUse hook (Bash). After a `git commit`, checks the new commit:
# Conventional Commits subject, no .env file, no added file over 1 MB, no secrets (gitleaks).
# Problems: exit 2, so Claude fixes them and amends. Everything else: silent.
command -v jq >/dev/null || exit 0
cmd="$(jq -r '.tool_input.command // empty' 2>/dev/null)"
case "$cmd" in *git*commit*) ;; *) exit 0 ;; esac
git rev-parse -q --verify HEAD >/dev/null 2>&1 || exit 0
# Only when HEAD was just made by a commit (not when the command failed or did something else).
case "$(git reflog -1 --format=%gs 2>/dev/null)" in commit*) ;; *) exit 0 ;; esac
[ "$(git rev-list --parents -n1 HEAD | wc -w)" -le 2 ] || exit 0 # merge commits: wt and git write them
p=""

subject="$(git log -1 --format=%s)"
if ! printf '%s' "$subject" | grep -qE '^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([^)]+\))?!?: .+'; then
  p="${p}- subject '$subject' is not Conventional Commits (type(scope): summary; types: feat fix docs style refactor perf test build ci chore revert)"$'\n'
fi
added="$(git diff-tree --root --no-commit-id -r --diff-filter=A --name-only HEAD)"
while IFS= read -r f; do
  [ -n "$f" ] || continue
  case "${f##*/}" in
    .env.example | .env.template | .env.sample) ;;
    .env | .env.*) p="${p}- $f is committed: remove it from the commit (git rm --cached) and gitignore it"$'\n' ;;
  esac
  size="$(git cat-file -s "HEAD:$f" 2>/dev/null || echo 0)"
  [ "$size" -le 1048576 ] || p="${p}- $f is $((size / 1024)) KB: large files don't belong in git"$'\n'
done <<<"$added"
if command -v gitleaks >/dev/null; then
  gitleaks git --no-banner --redact -l error --exit-code 3 --log-opts="-1 HEAD" >/dev/null 2>&1
  [ $? -ne 3 ] || p="${p}- gitleaks found a secret in this commit: remove it (env var or gitignored file)"$'\n'
fi

[ -z "$p" ] && exit 0
printf 'The commit you just made needs fixing, then git commit --amend:\n%s' "$p" >&2
exit 2
