---
name: waive
description: "User override: mark current changes as reviewed, with a reason."
argument-hint: "[--tests] <reason>"
disable-model-invocation: true
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/waive.sh *)
---

The user asked to waive the review gate: $ARGUMENTS

If no reason was given, ask for one and stop. Otherwise run, with `--tests` first only if the user wrote it:
`${CLAUDE_PLUGIN_ROOT}/scripts/waive.sh [--tests] --reason-stdin <<'EOF'` then the user's reason verbatim, then `EOF`.

Tell the user what was waived, in their language, in one or two lines. Do not commit unless they ask.
