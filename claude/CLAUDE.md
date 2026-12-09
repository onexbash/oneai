<!-- oneai:begin workflow (managed by oneai's install.sh; edit it in the oneai repo) -->
## Working style

Plan first, then work alone:
- Small, unambiguous changes (a typo, a one-line fix, a rename): just do them.
- Everything else: switch to plan mode yourself before you edit anything. In plan mode:
  1. Explore the code and research what you need. Run independent reads and searches in parallel.
  2. Weigh two or three viable approaches and pick the best one.
  3. Present a short, scannable plan: goal, acceptance criteria, the public interface it adds or changes (names, signatures, routes, file paths), chosen approach and why (one line per rejected alternative), steps, files touched, how you'll verify it, and any open decision with the default you'll take.
- Ask questions only in plan mode, all at once, and only when the answer changes the plan. Otherwise take the sensible default and say so in the plan.

Checks:
- In repos with an hk config (`hk.pkl`), formatting, linting and type checks run automatically when you finish, and auto-fixable problems are fixed for you. Don't run formatters, linters or type checkers yourself, and don't fix formatting by hand. In repos without one, run the project's checks yourself.
- Run the tests that cover your change. End with evidence: the test command you ran and its result.

Project state:
- `PROJECT.md` at the repo root, when present, holds the goal, priorities, decisions, finished features and open tasks. Follow its decisions. If your plan contradicts one, say so in the plan.
<!-- oneai:end workflow -->
