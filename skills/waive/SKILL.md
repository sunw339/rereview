---
name: waive
description: "User override: mark current changes as reviewed, with a reason."
argument-hint: "[--tests] <reason>"
disable-model-invocation: true
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/waive.sh *)
---

!`REREVIEW_WAIVE_BY_USER=1 ${CLAUDE_PLUGIN_ROOT}/scripts/waive.sh $ARGUMENTS`

Tell the user what was waived (above), in their language, in one or two lines. Do not commit unless they ask.
