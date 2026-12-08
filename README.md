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

Needs `git claude tuios wt jq`; recommends `lazygit nvim glow shellcheck shfmt`.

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

## Files

| Source | Goes to | Notes |
|---|---|---|
| `files/global/` | `$CLAUDE_CONFIG_DIR` | helper agents, the `prefer-builtin-tools.sh` hook (also registered in `settings.json`), a marked workflow block in `CLAUDE.md` |
| `files/project/` | `<project>/.claude/` | `CLAUDE.md`, `settings.json`, `hooks/` (`checks.sh full\|fast` is the verify command). Exceptions that go to the project root: `.worktreeinclude`, `wt.toml` (to `$WORKTRUNK_PROJECT_CONFIG_PATH`, default `.config/wt.toml`), `.mcp.json` (frontends only) |
| `files/state/` | `<project>/.oneai/` | `STATE.md`: goals, decisions, current work. Git-ignored |

`*.template` files are created once (`{{PROJECT}}` filled in) and then belong to you. All other
files are kept equal to oneai's copy: when one differs, `oneai --init` shows the diff and asks.
