---
name: review
description: "Review and test uncommitted changes in a fresh-context subagent before commit. Use when the rereview gate blocks a commit or the user asks for a review."
argument-hint: "[intent] [--base REF] [--deep]"
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/prepare-review.sh *) Bash(${CLAUDE_PLUGIN_ROOT}/scripts/prepare-review.sh) Bash(${CLAUDE_PLUGIN_ROOT}/scripts/run-tests.sh) Bash(${CLAUDE_PLUGIN_ROOT}/scripts/status.sh *) Bash(git add *) Bash(git commit *)
---

# rereview: verify before commit

A script just packed every changed file that has not been reviewed for its current content:

!`${CLAUDE_PLUGIN_ROOT}/scripts/prepare-review.sh --session ${CLAUDE_SESSION_ID}`

Arguments given to this skill: $ARGUMENTS
If that line names options (`--base REF`, `--deep`, `--all`) or an intent, re-run the script with them before step 2, passing free text only through a quoted heredoc (never inline: comments and intents often contain backticks):
`${CLAUDE_PLUGIN_ROOT}/scripts/prepare-review.sh --session ${CLAUDE_SESSION_ID} [--base REF] [--deep] --intent-stdin <<'EOF'` then the text, then `EOF`.

## Loop (at most 3 rounds; then stop and report to the user)

1. "nothing to review": go to step 4.
2. Start one Agent call per `P<n>` line, all in a single message: `subagent_type` and `model` exactly as listed, `description` "rereview P<n>", `prompt` exactly `Review packet: <packet path>`. Add nothing else: the packet already carries the user's intent and the team rules, and your own explanation would bias the reviewer.
3. While they run, if tests are required run `${CLAUDE_PLUGIN_ROOT}/scripts/run-tests.sh` and fix failures. Its output is already a summary; open the full log only if it is not enough.
4. Each reviewer ends with `REREVIEW_VERDICT`. Hooks record it; you never touch gate state.
   - FAIL: fix every finding at a block-on severity, and MINOR ones when the fix is cheap. If you are certain a finding is wrong, do not code around it: run the next round with `--session ${CLAUDE_SESSION_ID} --note-stdin <<'EOF'` + `<finding>: <why it is not a problem>` + `EOF`, and the reviewer re-judges with your claim.
   - Any edit, even for tests, means the edited files need review again.
5. Next round: `${CLAUDE_PLUGIN_ROOT}/scripts/prepare-review.sh --session ${CLAUDE_SESSION_ID}` (intent is remembered for this session; already-reviewed files are skipped), then step 2.
6. When every packet passed and tests passed: `${CLAUDE_PLUGIN_ROOT}/scripts/status.sh --brief` must say READY. Commit with git add + git commit. Then follow `after_pass` from the output above: `ask` = offer `/rereview:ship` to the user; `push` or `pr` = run `${CLAUDE_PLUGIN_ROOT}/scripts/ship.sh push` or `... pr`; `none` = stop.

Report to the user in their language: rounds, findings fixed (one line each), MINOR findings left open, test result.

Never edit anything under .git, never weaken, skip or delete tests to get a PASS, and never run the waive script: waiving is the user's own override (`/rereview:waive`).
