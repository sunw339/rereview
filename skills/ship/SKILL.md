---
name: ship
description: "Push the reviewed branch and open a PR."
argument-hint: "[pr|push] [--draft]"
disable-model-invocation: true
---

Run `${CLAUDE_PLUGIN_ROOT}/scripts/ship.sh $ARGUMENTS` (default: `pr`).

- On the default branch: propose a short branch name from the commit messages, ask the user, create it with `git switch -c <name>`, then run the script again.
- "not committed through the review gate": run the rereview:review skill first.
- Push errors: report them; do not force-push.

Give the user the PR URL (or the compare URL the script prints) in their language.
