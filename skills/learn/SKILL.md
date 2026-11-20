---
name: learn
description: "Turn PR review comments into rereview rules."
argument-hint: "<pr-number|pr-url>  (or paste comments after the command)"
disable-model-invocation: true
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/fetch-pr-comments.sh *)
---

Review comments (author, location, text):

!`${CLAUDE_PLUGIN_ROOT}/scripts/fetch-pr-comments.sh $ARGUMENTS || true`

If nothing was fetched, use the comments the user pasted with the command.

1. Read `.claude/rereview/rules.md` and `.claude/rereview/checks.tsv` (create them with `/rereview:init` if missing) so you do not duplicate rules.
2. Keep only comments that state a reusable convention or a recurring defect class. Drop one-off remarks, questions, praise and bot boilerplate.
3. For each keeper propose exactly one of:
   - a `checks.tsv` line when a regex on added lines catches it reliably (zero tokens per review), or
   - a `rules.md` section: `## <short imperative title>`, `applies:` globs as narrow as possible (keeps prompts small), `severity:`, one or two sentences of why.
4. Show the proposals to the user in their language as a numbered list and ask which to add (team file or personal `rules.local.md`). Write only what they approve.

Changing rules invalidates the review cache, so the next review re-checks every changed file against the new rules.
