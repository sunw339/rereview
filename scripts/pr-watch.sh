#!/usr/bin/env bash
# SessionStart hook: if the current branch has an open PR with review comments
# that were never learned, tell Claude in one line (people or any review bot).
# Silent otherwise. Network calls are cached for 15 minutes per branch; turn off
# with pr_watch=off. Plain stdout from a SessionStart hook becomes context.
. "$(dirname "$0")/lib/common.sh"
rr_read_input
cwd="$(rr_json cwd)"
rr_cd_repo "${cwd:-$PWD}" || exit 0
rr_enabled || exit 0
case "$(rr_config pr_watch on)" in off|false|0|no) exit 0 ;; esac
command -v gh >/dev/null 2>&1 || exit 0
branch="$(git symbolic-ref --short -q HEAD)" || exit 0

cache="$RR_STATE/pr-watch.cache"
now="$(rr_now)"
if [ -f "$cache" ]; then
    IFS=$'\t' read -r ts b msg < "$cache"
    if [ "$b" = "$branch" ] && [ $((now - ${ts:-0})) -lt 900 ]; then
        [ -z "$msg" ] || printf '%s\n' "$msg"
        exit 0
    fi
fi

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
printf '%s\t%s\t%s\n' "$now" "$branch" "$msg" > "$cache"
[ -z "$msg" ] || printf '%s\n' "$msg"
exit 0
