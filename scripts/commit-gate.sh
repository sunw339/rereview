#!/usr/bin/env bash
# PreToolUse(Bash) hook.
#  1. Blocks `git commit` until every changed file has a passing fresh-context review
#     for its exact current content, and the tests passed on the exact working tree.
#  2. Keeps the gate state (.git/rereview) out of reach of Bash commands.
#  3. Lets the waive script run only right after the user typed /rereview:waive.
# Exit 0 = allow (prints nothing: zero tokens). Exit 2 = block (stderr goes to Claude).
# hooks.json sets onFailure=block for this hook: a crash or timeout blocks, never allows.

. "$(dirname "$0")/lib/common.sh"
rr_read_input

cmd="$(rr_json command)"
[ -n "$cmd" ] || exit 0
cwd="$(rr_json cwd)"
[ -n "$cwd" ] || cwd="$PWD"

case "$cmd" in
    *".git/rereview/"*|*".git/rereview "*|*".git/rereview"|*".git/rereview;"*|*".git/rereview'"*|*'.git/rereview"'*)
        echo "rereview: .git/rereview is the review gate's state and is managed by hooks only. Use the rereview:review skill instead of touching it." >&2
        exit 2 ;;
esac

# The waive script is the user's override: only within 15 minutes after the user
# typed /rereview:waive in this session (token written by user-command.sh).
case "$cmd" in
    *waive.sh*)
        if rr_cd_repo "$cwd" && [ -f "$RR_STATE/waive-token" ]; then
            IFS=$'\t' read -r wts wsid < "$RR_STATE/waive-token"
            if [ "$wsid" = "$(rr_json session_id)" ] && [ $(( $(rr_now) - ${wts:-0} )) -le 900 ]; then
                exit 0
            fi
        fi
        echo "rereview: waiving the review gate is the user's own decision. Ask the user to type /rereview:waive <reason> themselves; do not run the waive script." >&2
        exit 2 ;;
esac

# Cheap pre-filter before the regex.
case "$cmd" in *commit*) ;; *) exit 0 ;; esac

q="[\"']"
arg="(\"[^\"]*\"|'[^']*'|[^[:space:]]+)"
re="(^|[[:space:];&|(\`]|$q)git(([[:space:]]+-[Cc][[:space:]]+$arg)|([[:space:]]+--?[A-Za-z][^[:space:]]*))*[[:space:]]+commit([[:space:];&|)\`]|$q|\$)"
[[ "$cmd" =~ $re ]] || exit 0
matched="${BASH_REMATCH[0]}"

# Which repository: `git -C <dir>`, a leading `cd <dir> &&`, else the session cwd.
target=""
dash_c_re="-C[[:space:]]+$arg"
cd_re="^[[:space:]]*cd[[:space:]]+$arg[[:space:]]*(&&|;)"
if [[ "$matched" =~ $dash_c_re ]]; then
    target="${BASH_REMATCH[1]}"
elif [[ "$cmd" =~ $cd_re ]]; then
    target="${BASH_REMATCH[1]}"
fi
case "$target" in
    \"*\") target="${target#\"}"; target="${target%\"}" ;;
    \'*\') target="${target#\'}"; target="${target%\'}" ;;
esac
case "$target" in
    "") target="$cwd" ;;
    "~"*) target="$HOME${target#\~}" ;;
    /*) ;;
    *) target="$cwd/$target" ;;
esac

# Never fail open on a path we could not resolve: fall back to the session cwd.
if ! rr_cd_repo "$target"; then
    rr_cd_repo "$cwd" || exit 0      # neither is a git repository: nothing to gate
fi
rr_enabled || exit 0

changes="$(rr_collect_changes)"
if [ -z "$changes" ]; then
    rr_log "gate allow (no reviewable changes)"
    exit 0
fi

total="$(printf '%s\n' "$changes" | grep -c .)"
unreviewed="$(printf '%s\n' "$changes" | awk -F'\t' '$4 == 0 { print $2 }')"
n_unrev="$(printf '%s\n' "$unreviewed" | grep -c .)"

tests_msg=""
fp=""
if rr_tests_required; then
    fp="$(rr_fingerprint)"
    if ! rr_tests_passed_for "$fp"; then
        tests_msg="- tests: not passed on the current working tree ($(rr_test_command))"
    fi
fi

if [ "$n_unrev" -eq 0 ] && [ -z "$tests_msg" ]; then
    [ -n "$fp" ] || fp="$(rr_fingerprint)"
    printf '%s\t%s\n' "$(rr_now)" "$fp" >> "$RR_STATE/approved"
    rr_log "gate allow fp=$fp files=$total"
    exit 0
fi

{
    echo "rereview: commit blocked - the changes are not verified yet."
    if [ "$n_unrev" -gt 0 ]; then
        echo "- not reviewed ($n_unrev/$total files): $(printf '%s\n' "$unreviewed" | rr_join_limit 6)"
    fi
    [ -z "$tests_msg" ] || echo "$tests_msg"
    [ -f "$RR_STATE/rejected" ] && echo "- last verdict not recorded: $(cat "$RR_STATE/rejected")"
    echo "Next: run the rereview:review skill. It reviews only these files in a fresh-context subagent and runs the tests. Commit again after it reports PASS."
} >&2
rr_log "gate block unreviewed=$n_unrev tests=${tests_msg:+missing}"
exit 2
