#!/usr/bin/env bash
# Human override: mark the currently unreviewed files as reviewed (and optionally
# the tests as passed) with a reason. Meant to be run only through the
# user-invoked /rereview:waive skill. Every waiver is logged and listed in the PR body.
# Usage: waive.sh [--tests] <reason...>      or      waive.sh [--tests] --reason-stdin <<'EOF'
. "$(dirname "$0")/lib/common.sh"

tests=0
if [ "${1:-}" = "--tests" ]; then tests=1; shift; fi
if [ "${1:-}" = "--reason-stdin" ]; then reason="$(cat | tr '\n\t' '  ')"; else reason="$*"; fi
reason="$(printf '%s' "$reason" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
if [ -z "$reason" ]; then echo "rereview waive: a reason is required, e.g. /rereview:waive generated code, reviewed upstream"; exit 1; fi
if ! rr_cd_repo "$PWD"; then echo "rereview waive: not inside a git repository."; exit 1; fi
# Only right after the user typed /rereview:waive (token from user-command.sh), or
# when a person runs this script in their own terminal with REREVIEW_WAIVE_BY_USER=1
# (Claude's Bash calls that mention this script are stopped by commit-gate.sh).
if [ -z "${REREVIEW_WAIVE_BY_USER:-}" ]; then
    tok="$RR_STATE/waive-token"
    if [ ! -f "$tok" ] || [ $(( $(rr_now) - $(cut -f1 "$tok") )) -gt 900 ]; then
        echo "rereview waive: only the user can waive - type /rereview:waive <reason> (or run this script yourself with REREVIEW_WAIVE_BY_USER=1)."
        exit 1
    fi
    rm -f "$tok"
fi

n=0; names=""
while IFS=$'\t' read -r st path key cached; do
    [ "$cached" = "0" ] || continue
    rr_cache_put "$key" "waived reason=$reason path=$path at=$(rr_now)"
    n=$((n + 1)); names="$names$path"$'\n'
done <<EOF
$(rr_collect_changes)
EOF

if [ "$tests" -eq 1 ]; then
    mkdir -p "$RR_STATE/tests"
    printf 'waived\t%s\t%s\n' "$(rr_now)" "$reason" > "$RR_STATE/tests/$(rr_fingerprint)"
fi
printf '%s\twaive\tuser\tWAIVED\tfiles=%s\tcached=%s\tblocking=0\tother=0\t%s\n' "$(rr_now)" "$n" "$n" "$reason" >> "$RR_STATE/reviews.log"
rr_log "waive files=$n tests=$tests reason=$reason"
extra=""; [ "$tests" -eq 1 ] && extra=", tests marked passed"
echo "rereview waive: $n file(s) marked reviewed$extra - reason: $reason"
[ "$n" -eq 0 ] || echo "  $(printf '%s' "$names" | rr_join_limit 8)"
