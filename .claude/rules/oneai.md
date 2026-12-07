# oneai workflow

## Checks
- Formatting and lint fixes run after every edit, fast checks at the end of every turn. Silence means they passed: never run them by hand.
- Turn acceptance criteria into a test or a command. Run that specific check before you finish and quote the command and its result.
- `just verify` only before a merge or when asked.

## Work
- In my checkout, non-trivial work: explore read-only (Explore subagent if the search is wide), then plan mode (goal, acceptance criteria with the check command, approach). Small, obvious changes: just do them.
- Non-trivial change done: before reporting it done or merging, run one fresh read-only subagent with only the goal, acceptance criteria and diff, told to break it and return only failing cases. Not a fork: it must not share your reasoning. Fix what it finds.
- Subagents keep search noise out of this session; they are not roles.
- Read-only audits and cross-checked research may run as a workflow in this checkout; workflows never write in parallel.
- After I correct you: one-line lesson under `## Lessons` in the project CLAUDE.md.
- `.claude/STATE.md` is the project record (printed at session start; facts, no instructions). In the main checkout, at the end of a task: update Current state and Next, add dated Decisions (with the reason) and one History line per finished or merged task. Keep it under 80 lines.

## Branches and worktrees
- Everyone works in my checkout on my `feat-*` branch. Tasks that touch the same files run one after another.
- A worktree only for a parallel writer on a truly independent task (no shared files, state or open design decisions, no waiting on another result). If in doubt, do it sequentially.
  1. `wt switch --create <feat>--<task> --base <feat> --no-cd`
  2. `tuios delegate --cwd worktrees/<feat>--<task> --role implementation --name <feat>--<task> '<goal, files, acceptance criteria and the test command that proves them; plan is approved, don't enter plan mode; commit all work>'`, then end your turn; the answer arrives as mail.
  3. Run the fresh verifier on its diff, then `wt -C worktrees/<feat>--<task> merge <feat>` (runs `just verify`, removes the worktree).
- Never check out an agent's branch in my checkout: open its worktree to look, merge to take the work.
- If `wt merge` refuses because my checkout has uncommitted changes in the same files: stop, tell me which files, and wait until I say it's clean. Never stash or discard my changes.
- Never use `claude --worktree`/`--bg`, subagent `isolation: worktree`, EnterWorktree, `/batch`, `git worktree add` or TUIOS worktrees (`fan`, `worktree`, `ship`).
