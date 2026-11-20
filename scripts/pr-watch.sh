#!/usr/bin/env bash
# SessionStart hook: start a background check for review comments on this branch's
# open PR that were never learned (people or any review bot). It never delays the
# session: the network call runs detached and writes a cache; capture-intent.sh
# (UserPromptSubmit) mentions the result once on the user's next prompt.
# Turn off with pr_watch=off. Cached for 15 minutes per branch.
. "$(dirname "$0")/lib/common.sh"

if [ "${1:-}" = "--refresh" ]; then
    rr_cd_repo "$2" || exit 0
    branch="$3"
    msg=""
    pr="$(gh pr view --json number,state -q 'select(.state == "OPEN") | .number' 2>/dev/null)"
    if [ -n "$pr" ]; then
        tsv="$("$RR_ROOT/scripts/fetch-comments.sh" --pr "$pr" --format tsv 2>/dev/null)"
        n="$(printf '%s' "$tsv" | awk 'NF { n++ } END { print n + 0 }')"
        if [ "$n" -gt 0 ]; then
            who="$(printf '%s\n' "$tsv" | awk -F'\t' 'NF { c[$2]++ } END { s = ""; for (k in c) s = s (s == "" ? "" : ", ") k " " c[k]; print s }')"
            msg="rereview: PR #$pr for this branch has $n review comment(s) not yet learned ($who). The rereview:learn skill fixes them and turns recurring ones into rules so they are caught before the next commit."
        fi
    fi
    printf '%s\t%s\t%s\n' "$(rr_now)" "$branch" "$msg" > "$RR_STATE/pr-watch.cache.tmp" && mv "$RR_STATE/pr-watch.cache.tmp" "$RR_STATE/pr-watch.cache"
    rm -f "$RR_STATE/pr-watch.delivered"
    exit 0
fi

rr_read_input
cwd="$(rr_json cwd)"
rr_cd_repo "${cwd:-$PWD}" || exit 0
rr_enabled || exit 0
case "$(rr_config pr_watch on)" in off|false|0|no) exit 0 ;; esac
command -v gh >/dev/null 2>&1 || exit 0
branch="$(git symbolic-ref --short -q HEAD)" || exit 0

if [ -f "$RR_STATE/pr-watch.cache" ]; then
    IFS=$'\t' read -r ts b _ < "$RR_STATE/pr-watch.cache"
    [ "$b" = "$branch" ] && [ $(( $(rr_now) - ${ts:-0} )) -lt 900 ] && exit 0
fi
"$0" --refresh "$RR_REPO" "$branch" </dev/null >/dev/null 2>&1 &
exit 0
