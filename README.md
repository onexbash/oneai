# oneai

A tuios session per project with Claude Code next to your editor, plus a small global Claude
config that keeps you out of the loop between plan approval and result.

## Install

```bash
git clone https://github.com/onexbash/oneai && cd oneai && ./install.sh
```

`install.sh` asks nothing and can be run again any time (that is also how you update):

1. Installs missing `claude tuios hk jq nvim lazygit` with Homebrew, and names what it could not install.
2. Merges the global Claude config into `$CLAUDE_CONFIG_DIR` (default `~/.claude`). Every file it
   changes is backed up first as `<file>.oneai-bak.<time>`:
   - `settings.json`: keeps all your keys and hooks, adds oneai's hooks once, sets
     `askUserQuestionTimeout` only if you have none, removes the hooks of older oneai versions.
   - `CLAUDE.md`: replaces or appends the block between the `oneai:begin workflow` / `oneai:end workflow` markers; the rest stays.
   - `hooks/hk-gate.sh`, `hooks/plan-flow.sh`, `agents/docs-writer.md`. Agents and hooks of older oneai versions are moved to backups.
3. Runs `tuios integration install claude-code` (agent states, Inbox, notifications).
4. Copies `bin/oneai` to `/usr/local/bin` (`ONEAI_BIN_DIR` to change it), with `sudo` only when that directory isn't writable.

## Usage

```bash
oneai --init [DIR]   # once per project: hk init when the project has no hk config
oneai [DIR]          # open the project's tuios session; creates or repairs it, then attaches
```

DIR defaults to the current directory; its git root is the project and names the session.
`--init` only creates files that are missing and says which; it lists leftovers of older oneai
versions but leaves them in place.

| Workspace | Panes |
|---|---|
| 1 Coding | lazygit top left (30% × 50%), your shell bottom left, nvim right (70%, full height) |
| 2 oneai | Claude Code (70%), `inbox` (30%) |
| 3 state | `PROJECT.md`, live |

Run `oneai` again at any time: missing panes come back, running ones are never closed or
restarted, and the workspaces return to 1, 2, 3. The Claude pane is found even after Claude
renames it. Missing nvim or lazygit: that pane opens a shell.

**The Inbox can't be a pane.** tuios shows its agents view only as a full-screen overlay
(`ctrl+b i`). The `inbox` pane is the closest thing: it shows `tuios list-attention` (what waits for
you in any session) and the agents of this session, redrawn on every agent-state event, with no
polling. It is read-only: answer with `ctrl+b i`, jump with `ctrl+b o`. Notifications come from the
tuios integration.

## From prompt to result

1. You prompt. For anything beyond a small change Claude switches to plan mode, explores, and
   asks all its questions there at once. Unanswered questions continue on their own after 5
   minutes (`askUserQuestionTimeout`).
2. You approve the plan with "Yes, and use auto mode" (or "auto-accept edits" where your org turns
   auto mode off). That is your only stop.
3. A hook tells Claude to start `docs-writer` in the background and to implement without asking.
   docs-writer (Sonnet, no code tools) records the plan's decisions and results in `PROJECT.md` and
   updates the user docs while Claude works. Claude never waits for it.
4. When Claude finishes a turn after editing files, `hk-gate.sh` runs `hk fix` once on the changes.
   Claude is sent back only for what hk couldn't fix, and never twice for the same failure. Tools
   hk.pkl names but that aren't installed are reported to you, not to Claude.
5. Claude ends with a summary, test evidence and the choices it made. `PROJECT.md` is loaded at the
   start of every session.

### Permissions

oneai starts Claude with `--permission-mode auto`. Where your org disables auto mode, Claude falls
back to manual mode without saying so. For that case the Claude pane also gets
`--settings` with `permissions.allow: ["Edit(./**)"]` (edits inside the project) and
`sandbox.enabled` + `autoAllowBashIfSandboxed` (Bash runs in the OS sandbox without a prompt; what
needs more asks you). This applies only to the pane oneai starts, and managed settings still win.

## What changed, and why

oneai used to do much more and was slower than a plain Claude Code session. Kept: plan mode with all
questions up front, the plan approval as the only stop, the tuios integration. Replaced: the
per-edit hk hook and `hk agent stop-hook` by one `hk fix` at the end of a turn; `doc-writer` after
the verify by `docs-writer` in parallel; `.oneai/STATE.md` written by the main session by
`PROJECT.md` written by docs-writer. Removed:

| Removed | Why |
|---|---|
| Side agent in a new Worktrunk worktree after approval | It re-explored what the planning session already knew, worktree setup cost time, and every task needed a review and merge. |
| `prefer-builtin-tools.sh` and the Bash rules in CLAUDE.md | Every deny cost a model round trip, and the rules only avoided permission prompts that the permission setup above now handles. |
| `explorer`, `output-reader`, `test-writer` agents | Built-in Explore covers the first; Claude Code already keeps long output out of context; tests written blind before the code were an extra sequential step. |
| hk.pkl generator, stack detection | `hk init` detects the stack itself. |
| Uninstall, migrations, curl installer, all interactive questions | Not needed; install backs up instead of asking. |
| Starting Claude without the user's permission flags | The old Claude pane ran in default mode and stopped for permissions. |

## Files

| In this repo | Installed to |
|---|---|
| `install.sh` | run from the clone |
| `bin/oneai` | `/usr/local/bin/oneai` |
| `claude/CLAUDE.md` | marked block in `$CLAUDE_CONFIG_DIR/CLAUDE.md` |
| `claude/settings.json` | merged into `$CLAUDE_CONFIG_DIR/settings.json` |
| `claude/hooks/hk-gate.sh`, `claude/hooks/plan-flow.sh` | `$CLAUDE_CONFIG_DIR/hooks/` |
| `claude/agents/docs-writer.md` | `$CLAUDE_CONFIG_DIR/agents/` |

## Not verified

Tested here: install into throwaway config dirs (fresh, existing config, second run), both hooks,
`oneai --init`, and the full layout on a separate tuios server (fresh, repair, renamed Claude pane,
workspace 1 closed, nvim missing), plus the `inbox` and `state` panes rendering. Not tested:

- `install.sh` against your real `~/.claude` / `$CLAUDE_CONFIG_DIR` and the Homebrew installs.
- Auto mode for your account, and a real Claude session going through plan approval → docs-writer.
- The Claude pane was tested with a stub `claude`, not the real one.

Checked against the docs only: hook commands run through `sh -c`, so the
`${CLAUDE_CONFIG_DIR:-$HOME/.claude}` paths expand; `askUserQuestionTimeout: "5m"` is a valid
value and needs Claude Code 2.1.200 or later.

## Development

```bash
mise install && hk install                     # tools, git hooks
hk check --all -p slow                         # full verify, runs tests/oneai_test.sh
```

The tuios part of the tests needs to create its own tuios server, so it is skipped inside a sandbox.
