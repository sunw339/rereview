---
name: init
description: "Set up rereview config and rule files in this repo."
disable-model-invocation: true
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/init.sh)
---

!`${CLAUDE_PLUGIN_ROOT}/scripts/init.sh`

Tell the user, in their language and briefly:
1. What was created (above) and what was detected (profile, test command).
2. Where rules go:
   - team rules, committed: `.claude/rereview/rules.md` (one `## ` section per rule, optional `applies:` globs and `severity:`)
   - personal rules for this repo: `.claude/rereview/rules.local.md` (gitignored)
   - personal rules for every repo: `~/.claude/rereview/rules.md`
   - regex-checkable rules: `.claude/rereview/checks.tsv` (run by bash, zero tokens)
   - settings: `.claude/rereview/config` (models, block_on, test_command, after_pass)
3. Offer to turn their existing conventions (CLAUDE.md, CONTRIBUTING, lint config) or past PR comments (`/rereview:learn <PR>`) into rules. Only write rule files after they agree.
