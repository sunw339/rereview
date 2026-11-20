#!/usr/bin/env bash
# UserPromptSubmit hook: keep the user's own recent requests so the reviewer can
# check "does the change do what was asked" with the user's words - not the
# main agent's paraphrase, and without spending output tokens to restate it.
# Prints nothing (plain stdout here would be added to Claude's context).
. "$(dirname "$0")/lib/common.sh"
rr_read_input
prompt="$(rr_json prompt)"
[ -n "$prompt" ] || exit 0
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
