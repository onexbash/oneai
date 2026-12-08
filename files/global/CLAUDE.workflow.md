<!-- oneai:begin workflow (managed by oneai; edit in the oneai repo, `oneai --uninstall` removes this block) -->
## Workflow
- Read files with Read, change them with Edit/Write, never with cat/head/tail/sed/awk or `echo >`. A hook enforces this: when it blocks, use the tool it names; add `# bash-fallback: <reason>` only when that tool can't do it.
- Non-trivial work: plan mode first (goal, acceptance criteria, approach); `explorer` for reading across files. Skip for small, obvious changes.
- Projects with an `hk.pkl`: formatting, linting, type checks and tests run through hk hooks (after each edit, at the end of each turn, on commit). Don't run them yourself; fix what the hooks report. Run a check manually only when I ask.
- Before implementing, `test-writer` writes tests from the acceptance criteria. After the full verify passes, `doc-writer` updates docs. Long output goes to `output-reader`.
- Start each new task with /clear. At ≥80% context: /compact, or restart from .oneai/STATE.md.
- .oneai/STATE.md (main checkout): only the main session writes it; under 100 lines, finished items to .oneai/STATE-archive.md.
- After I correct you: one-line lesson under `## Lessons` in the project CLAUDE.md, drop outdated ones. Lessons about my preferences: propose them for this file.
- When a step repeats, propose a slash command (repo if project-specific, global if generic).
<!-- oneai:end workflow -->
