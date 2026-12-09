#!/usr/bin/env bash
# plan-flow.sh: project state and the hand-off after plan approval (installed by oneai).
#   session-start  (SessionStart)              load PROJECT.md into context, if the repo has one
#   plan-approved  (PostToolUse ExitPlanMode)  work autonomously, docs-writer and test-writer in the background
set -u
input=$(cat)
cwd=$(jq -r '.cwd // empty' <<<"$input")
root=$(git -C "${cwd:-.}" rev-parse --show-toplevel 2>/dev/null || printf '%s' "${cwd:-$PWD}")
state="$root/PROJECT.md"

case "${1:-}" in
  session-start)
    [ -f "$state" ] || exit 0
    printf 'Project state from PROJECT.md:\n\n'
    head -n 200 "$state"
    ;;

  plan-approved)
    plan=$(jq -r '.tool_response.filePath // .tool_input.planFilePath // empty' <<<"$input")
    msg="The plan is approved. Work autonomously until it is done:
1. Start these subagents in the background now, each with the plan file (${plan:-the plan you just presented}) and the repo root ($root): docs-writer, and test-writer if the plan has acceptance criteria that tests can check. Never wait for docs-writer or check on it: PROJECT.md and the documentation are its job.
2. Implement the plan meanwhile. Don't ask questions. When something is unclear, pick the option that best fits the plan and PROJECT.md. Stop and ask only if continuing could destroy data or would abandon the plan's goal.
3. When test-writer reports, run its tests. If one fails, fix the code, unless the test contradicts the plan; then fix the test. If you finish implementing before it reports, end your turn with a one-line status: its report resumes you.
4. Don't edit PROJECT.md or documentation files. If what you build departs from the plan in something the docs describe, send docs-writer a one-line note (SendMessage) and carry on.
5. Finish with a short summary: what changed, the test command you ran and its result, test-writer's test files, every test you changed and why, and the choices you made on your own."
    jq -n --arg c "$msg" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $c}}'
    ;;
esac
exit 0
