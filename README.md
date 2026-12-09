# oneai

One main Claude Code session ("Jarvis") per repository, in a ready-made TUIOS session with
Worktrunk for worktrees. `oneai` sets up the global Claude config and the project files, opens
the session and gets out of the way.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/onexbash/oneai/main/scripts/install.sh | bash
```

The installer puts the `main` branch of this repo in `$XDG_DATA_HOME/oneai` (default
`~/.local/share/oneai`). It copies `bin/oneai` to `/usr/local/bin` (with `sudo` when needed),
then checks the global Claude config in `$CLAUDE_CONFIG_DIR` (default `~/.claude`). It shows
every change as a diff and asks once before writing; replaced files are kept as `*.oneai-bak`.
Run it again to update. Run it as your user, not with `sudo`.

To try a branch you are working on, run this from your checkout. It installs the branch's
last commit, and a normal install switches back to `main`:

```bash
./scripts/install.sh --dev
```

Needs `git claude tuios wt jq hk` (hk ≥ 2.15; the installer offers `mise use -g hk@latest`);
recommends `mise lazygit nvim glow`.

## Usage

```bash
oneai --init [DIR]       # add oneai's project files to DIR (default: current directory)
oneai [DIR]              # open DIR's TUIOS session (same as --run), create it if missing
oneai --uninstall [DIR]  # remove what oneai created (edited files only after asking)
```

The TUIOS session is named after the repo directory:

1. **Coding**: lazygit / shell | nvim
2. **Jarvis**: Claude Code (70%) | `.oneai/STATE.md` live / `wt list` live
3. **Logstream**: two shells

### From prompt to result

1. You prompt Jarvis. It plans in plan mode and asks every open question there: the plan is the only stop.
2. You approve. Jarvis creates a worktree (`wt switch -c <branch>`) and starts a side agent on it with the plan.
3. The side agent works without asking: tests first, implementation, full verify, docs, commits on the branch. It never pushes or merges.
4. The TUIOS Inbox tells you it is done. You review and `wt merge`.

The rules for this live in the workflow block of the global `CLAUDE.md` (`files/global/CLAUDE.workflow.md`).

## Checks with hk

Formatting, linting, type checks and tests run through [hk](https://hk.jdx.dev) hooks, not
through Claude: passing checks are silent, only failures go back to Claude.

| Profile in `hk.pkl` | Runs | How |
|---|---|---|
| none | after every Claude edit, on the edited file | PostToolUse: `hk fix --safe <file>` |
| none + pre-commit steps | on `git commit` | git hooks from `hk install` |
| `stop` | when Claude ends a turn, on uncommitted changes | Stop: `HK_PROFILE=stop hk agent stop-hook` |
| `slow` | full verify, before merge (Worktrunk pre-merge) | `hk check --all -p stop -p slow` |

`oneai --init` detects the project's stacks (shell, zsh, PowerShell, TOML, YAML, Containerfile,
SvelteKit/Next.js with pnpm, Go, Python/uv, Rust, OpenTofu, Ansible), writes `hk.pkl` from the
fragments in `files/hk/` once, offers `mise use` for the tools and `hk install` for the git hooks.

Both layers register the Claude hooks without running twice: the project's
`.claude/settings.json` (committed, so teammates without oneai get them) runs
`.claude/hooks/hk-fix.sh`; the global `hk-hook.sh` steps aside in such projects and covers every
other repo that has an `hk.pkl`. Hook changes take effect in a new Claude Code session (`/hooks`).

## Files

| Source | Goes to | Notes |
|---|---|---|
| `files/global/` | `$CLAUDE_CONFIG_DIR` | helper agents, the hooks `prefer-builtin-tools.sh` and `hk-hook.sh` (registered in `settings.json` from `files/global/settings.json`), a marked workflow block in `CLAUDE.md` |
| `files/project/` | `<project>/.claude/` | `CLAUDE.md`, `hooks/hk-fix.sh`, the hooks of `settings.json` (merged into yours). Exceptions that go to the project root: `.worktreeinclude`, `wt.toml` (to `$WORKTRUNK_PROJECT_CONFIG_PATH`, default `.config/wt.toml`), `.mcp.json` (frontends only) |
| `files/hk/` | `<project>/hk.pkl` | one fragment per stack, joined once by `oneai --init` |
| `files/state/` | `<project>/.oneai/` | `STATE.md`: goals, decisions, current work. Git-ignored |

`*.template` files and `hk.pkl` are created once (`{{PROJECT}}` filled in) and then belong to you.
All other files are kept equal to oneai's copy: when one differs, `oneai --init` shows the diff and
asks. A skill named `verify` or `simplify` (in `$CLAUDE_CONFIG_DIR` or the project) gets
`disable-model-invocation: true`, so Claude doesn't run it before every commit.

Projects set up with oneai 0.3: `oneai --init` offers to remove `.claude/hooks/checks.sh`,
`format.sh`, `stop-check.sh` and the lines that use them. In any project it also offers to remove
hook entries in `.claude/settings.json` whose `.claude/hooks/` script no longer exists.

## Development

```bash
mise install && hk install   # tools from mise.toml, git hooks
bash tests/init_test.sh      # also part of the full verify
```
