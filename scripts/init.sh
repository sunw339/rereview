#!/usr/bin/env bash
# Scaffold .claude/rereview/ (config, team rules, static checks) and print what was detected.
. "$(dirname "$0")/lib/common.sh"

if ! rr_cd_repo "$PWD"; then echo "rereview init: not inside a git repository."; exit 1; fi
d="$RR_REPO/.claude/rereview"
mkdir -p "$d"
created=""
for f in config rules.md checks.tsv; do
    if [ ! -f "$d/$f" ]; then cp "$RR_ROOT/templates/$f" "$d/$f"; created="$created .claude/rereview/$f"; fi
done
if ! grep -qs 'rules.local.md' "$RR_REPO/.gitignore"; then
    printf '\n# rereview personal rules\n.claude/rereview/rules.local.md\n.claude/rereview/checks.local.tsv\n' >> "$RR_REPO/.gitignore"
    created="$created .gitignore(+personal rule files)"
fi

echo "rereview init: ${created:-nothing new, files already exist}"
echo "  profile: $(rr_project_profile) | test command: $(rr_test_command || true)"
[ -n "$(rr_test_command)" ] || echo "  no test command detected - set test_command in .claude/rereview/config (or test_command=none)"
echo "  team rules: .claude/rereview/rules.md (commit it) | personal: .claude/rereview/rules.local.md, ~/.claude/rereview/rules.md"
echo "  zero-token regex checks: .claude/rereview/checks.tsv"
