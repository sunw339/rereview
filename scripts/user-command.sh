#!/usr/bin/env bash
# UserPromptExpansion hook (matcher: rereview:waive). Fires only when a person types
# the command - Claude cannot trigger it (the skill has disable-model-invocation).
# Writes a short-lived token that lets the waive script run once in this session.
# Prints nothing.
. "$(dirname "$0")/lib/common.sh"
rr_read_input
case "$(rr_json command_name)" in
    rereview:waive|waive) ;;
    *) exit 0 ;;
esac
cwd="$(rr_json cwd)"
rr_cd_repo "${cwd:-$PWD}" || exit 0
printf '%s\t%s\n' "$(rr_now)" "$(rr_json session_id)" > "$RR_STATE/waive-token"
exit 0
