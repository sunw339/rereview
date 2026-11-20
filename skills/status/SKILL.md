---
name: status
description: "Show rereview gate status and review token cost."
disable-model-invocation: true
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/status.sh)
---

!`${CLAUDE_PLUGIN_ROOT}/scripts/status.sh`

Show the status above to the user in their language, keeping the numbers exact. Explain "BLOCKED" or "READY" in one sentence.
