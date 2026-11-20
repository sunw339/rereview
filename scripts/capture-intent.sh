#!/usr/bin/env bash
# UserPromptSubmit hook: keep the user's own recent requests so the reviewer can
# check "does the change do what was asked" with the user's words - not the
# main agent's paraphrase, and without spending output tokens to restate it.
# Prints nothing, except a pending PR-watch notice once per session (stdout of this
# hook is added to Claude's context).
. "$(dirname "$0")/lib/common.sh"
rr_read_input
prompt="$(rr_json prompt)"
[ -n "$prompt" ] || exit 0
# This hook also fires for background-subagent reports, scheduled tasks and
# messages from other sessions; those arrive wrapped in tags and are not requests.
case "$prompt" in
    "<pasted_content"*) ;;
    "<"*|"[SYSTEM"*) exit 0 ;;
esac
prompt="$(printf '%s\n' "$prompt" | grep -v -E '^</?pasted_content( |>)')"

# Deliver the background PR-watch result (pr-watch.sh) once per session.
# Plain stdout of a UserPromptSubmit hook becomes context for Claude.
cwd="$(rr_json cwd)"
if rr_cd_repo "${cwd:-$PWD}" && [ -f "$RR_STATE/pr-watch.cache" ]; then
    sid="$(rr_json session_id)"
    IFS=$'\t' read -r _ts wb wmsg < "$RR_STATE/pr-watch.cache"
    if [ -n "$wmsg" ] && [ "$wb" = "$(git symbolic-ref --short -q HEAD)" ] && \
       ! grep -Fxq "$sid" "$RR_STATE/pr-watch.delivered" 2>/dev/null; then
        printf '%s\n' "$sid" >> "$RR_STATE/pr-watch.delivered"
        printf '%s\n' "$wmsg"
    fi
fi
case "$prompt" in
    /rereview:review\ *) prompt="${prompt#/rereview:review }" ;;   # its argument is an intent
    /*) exit 0 ;;                                                  # other slash commands are not requests
esac
[ "${#prompt}" -ge 12 ] || exit 0              # "ok", "go on", "네" ...
cwd="$(rr_json cwd)"
rr_cd_repo "${cwd:-$PWD}" || exit 0
sd="$(rr_session_dir "$(rr_json session_id)")"
mkdir -p "$sd" 2>/dev/null || exit 0
# one line per prompt, newlines folded, capped
printf '%s\n' "$(printf '%s' "$prompt" | tr '\n\t' '  ' | cut -c1-600)" >> "$sd/prompts"
tail -n 5 "$sd/prompts" > "$sd/prompts.tmp" 2>/dev/null && mv "$sd/prompts.tmp" "$sd/prompts"
exit 0
