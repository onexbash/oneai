# oneai

Sets up Jarvis (one main Claude Code session) plus parallel agents in worktrunk worktrees, inside a TUIOS session. Bash only.

## Commands
- `just verify`: shellcheck, shfmt, the tests and repo checks. Before every merge. Fast checks and formatting run by themselves.
- Checks per stack: `.claude/hooks/checks.sh`.

## Paths
- Tests: `tests/` (plain Bash: `bash tests/oneai_test.sh`, runs under bash 5 and /bin/bash 3.2)
- Docs: `README.md`

## Project notes
- `bin/oneai` is the CLI, `scripts/install.sh` the installer. `configs/global/` goes to `$CLAUDE_CONFIG_DIR`, `configs/project/` to `<project>/.claude` (plus the `justfile` recipes).
- This repo uses its own project config: `.claude/` must match `configs/project/` (a test checks it). Change the template, then run `bin/oneai --init .`.
- Scripts must run on bash 3.2 (macOS) and Linux, BSD and GNU tools: no `declare -A`, `mapfile`, `${x,,}`, `sed -i`, `timeout`, `stat`, `date -d`; guard empty arrays under `set -u`. Must pass shellcheck.

## Lessons
