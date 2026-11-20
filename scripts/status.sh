#!/usr/bin/env bash
# Gate status: what is reviewed, what is not, tests, recent reviews and their token cost.
# Usage: status.sh [--brief]
. "$(dirname "$0")/lib/common.sh"
. "$RR_LIB_DIR/usage.sh"
. "$RR_LIB_DIR/learning.sh"

brief=0; [ "${1:-}" = "--brief" ] && brief=1
if ! rr_cd_repo "$PWD"; then echo "rereview: not inside a git repository."; exit 0; fi
if ! rr_enabled; then echo "rereview: disabled for this repository."; exit 0; fi

changes="$(rr_collect_changes)"
total="$(printf '%s' "$changes" | grep -c .)"
unrev="$(printf '%s\n' "$changes" | awk -F'\t' '$4 == 0 { print $2 }')"
n_unrev="$(printf '%s' "$unrev" | grep -c .)"
test_cmd="$(rr_test_command)"
tests="n/a"
if rr_tests_required; then
    if rr_tests_passed_for "$(rr_fingerprint)"; then tests="passed on current tree"; else tests="not passed on current tree ($test_cmd)"; fi
elif [ -z "$test_cmd" ]; then tests="no test command detected"
else tests="not required"; fi

if [ "$total" -eq 0 ]; then state="CLEAN (nothing to commit)"
elif [ "$n_unrev" -eq 0 ] && { ! rr_tests_required || [ "${tests#passed}" != "$tests" ]; }; then state="READY - commit is allowed"
else state="BLOCKED - run the rereview:review skill"; fi

echo "rereview: $state"
echo "  profile=$(rr_project_profile) reviewable_changes=$total unreviewed=$n_unrev tests: $tests"
[ "$n_unrev" -eq 0 ] || echo "  unreviewed: $(printf '%s\n' "$unrev" | rr_join_limit 8)"
[ "$brief" -eq 1 ] && exit 0

if [ -f "$RR_STATE/reviews.log" ]; then
    echo "recent reviews (packet agent verdict files cached blocking other | tokens in/cache-write/cache-read/out model):"
    tail -n 8 "$RR_STATE/reviews.log" | while IFS=$'\t' read -r ts id agent verdict files cached blk oth tpath; do
        u="$(rr_transcript_usage "$tpath")"
        [ "$u" = "0 0 0 0 -" ] && u="(no transcript)"
        printf '  %s %s %s %s %s %s %s | %s\n' "$id" "${agent#rereview:}" "$verdict" "$files" "$cached" "$blk" "$oth" "$u"
    done
    tail -n 50 "$RR_STATE/reviews.log" | while IFS=$'\t' read -r ts id agent verdict rest; do
        tpath="${rest##*$'\t'}"
        rr_transcript_usage "$tpath"
    done | awk '{ a += $1; b += $2; c += $3; d += $4; n++ }
        END { if (n && a + b + c + d) printf "  last %d reviews: input %d, cache-write %d, cache-read %d, output %d tokens (cache-read share %.0f%%)\n", n, a, b, c, d, (a + b + c) ? 100 * c / (a + b + c) : 0 }'
fi
if [ -f "$RR_STATE/packets.log" ]; then
    tail -n 50 "$RR_STATE/packets.log" | awk -F'\t' '{ n++; m[$4]++; t += $6 }
        END { if (n) { printf "  routing (last %d packets):", n; for (k in m) printf " %s=%d", k, m[k]; printf ", avg packet ~%d tok\n", t / n } }'
fi
rr_learning_summary
