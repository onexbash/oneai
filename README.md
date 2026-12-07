# oneai

One main Claude Code session ("Jarvis") in your checkout, parallel agents in worktrunk
worktrees only for truly independent tasks, all inside one TUIOS session per project.
Routine checks (format, lint, types, tests, security) run as hooks instead of costing tokens.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/onexbash/oneai/main/scripts/install.sh | bash
```

Clones the repo to `$ONEAI_INSTALL_DIR`, links `oneai` into `$ONEAI_BIN_DIR` (default
`/usr/local/bin`, sudo only for the link) and sets up the global config. Run it again to update.

## Use

```bash
cd my-project
oneai --init   # set up the project and the global config
oneai          # check the setup and the branch, open the TUIOS session
```

Set up always means: missing → created; different → diff and `[y/n]` (backup in
`$ONEAI_STATE_DIR/backups`); equal → nothing. A second run changes nothing and asks nothing.
`.claude/CLAUDE.md` and `.claude/STATE.md` are created once and then belong to you and Jarvis.
Commit `.claude/` and `justfile`: agent worktrees only get what is committed.

`oneai` warns if the setup is incomplete, asks for a `feat-<name>` branch when you are not on
one (Enter creates it with your changes, `n` stays), offers to remove merged or stale worktrees,
and opens the session: 1 Coding · **2 Jarvis** (Claude Code, left) · 3 Logstream · 4 Agents.

## What goes where

| Layer | Files |
|---|---|
| Global (`$CLAUDE_CONFIG_DIR`) | `rules/oneai.md` (3 rules for every project), `hooks/prefer-builtin-tools.sh` + its entry in `settings.json` |
| Project (`<project>/.claude`) | `rules/oneai.md` (workflow rules), `settings.json` (hooks, env, allow/deny rules; merged, never overwritten), `hooks/*.sh`, `wt.toml`, `CLAUDE.md`, `STATE.md` |
| Project root | `justfile` with `fast` and `verify` (only these recipes are added) |
| `.git/info/exclude` | `/worktrees/` |

Hooks: **SessionStart** prints branch, changes, last commits, recipes and `STATE.md`.
**PreToolUse** denies dangerous commands, manual formatter runs, worktrees made outside
worktrunk, edits of `.env` and lockfiles, secrets; asks for config changes and new suppressions.
**PostToolUse** formats and auto-fixes the edited file and checks new commits.
**Stop** runs `just fast` when files changed (silent when it passes) and, in agent worktrees,
refuses to finish with uncommitted work; after 3 failed rounds it lets the turn end and shows you
a warning. `checks.sh` detects the stack and skips missing tools; `bash .claude/hooks/checks.sh tools`
lists them with the install command and warns when the project has no test runner.

## Worktrees

Agent worktrees live in `<project>/worktrees/<feat>--<task>` and are made, merged and removed
only by worktrunk (`wt`); TUIOS opens the agent in them (`tuios delegate --cwd`). Creating one
copies the gitignored files and installs dependencies; `wt merge` runs `just verify` first.
Claude Code's own worktrees (agent view, `--bg`, subagent `isolation: worktree`, `/batch`) are
blocked: with the worktrunk plugin they branch from main, and under the sandbox they can't commit.
`wt` finds these hooks through `WORKTRUNK_PROJECT_CONFIG_PATH=.claude/wt.toml` and
`WORKTRUNK_WORKTREE_PATH`, set for Claude and in the session's shell panes. In other shells, export:

```bash
export WORKTRUNK_PROJECT_CONFIG_PATH=.claude/wt.toml WORKTRUNK_WORKTREE_PATH='{{ repo_path }}/worktrees/{{ branch | sanitize }}'
```

## Environment

| Variable | Default | Purpose |
|---|---|---|
| `ONEAI_INSTALL_DIR` | `${XDG_DATA_HOME:-~/.local/share}/oneai` | where the repo is cloned |
| `ONEAI_STATE_DIR` | `${XDG_STATE_HOME:-~/.local/state}/oneai` | backups |
| `ONEAI_BIN_DIR` | `/usr/local/bin` | where the `oneai` link goes |
| `CLAUDE_CONFIG_DIR` | `~/.claude` | global Claude Code config |
| `CLAUDE_TRUSTED_DIRS` | – | `dir:dir`: projects below them skip Claude Code's trust dialog, so agents start unattended |

Needs `git jq just`, and for `oneai` also `claude tuios wt`. Development: `just verify`.
