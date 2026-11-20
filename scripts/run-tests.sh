#!/usr/bin/env bash
# Run the project's tests and record a pass for the exact working tree.
# Prints a compact summary instead of the raw log (test logs are one of the
# biggest token sinks in a coding session). Full log: .git/rereview-test.log
#
# The command comes from config/auto-detection only - not from arguments - so a
# pass always means "the real test suite passed".

. "$(dirname "$0")/lib/common.sh"

if ! rr_cd_repo "$PWD"; then
    echo "rereview tests: not inside a git repository."
    exit 1
fi
cmd="$(rr_test_command)"
if [ -z "$cmd" ]; then
    echo "rereview tests: no test command detected. Set test_command=... in .claude/rereview/config (or test_command=none to not require tests)."
    exit 0
fi

mkdir -p "$RR_STATE/tests"
log="$RR_GITDIR/rereview-test.log"
fp_before="$(rr_fingerprint)"
start="$(rr_now)"
( eval "$cmd" ) > "$log" 2>&1 < /dev/null
rc=$?
dur=$(( $(rr_now) - start ))
fp_after="$(rr_fingerprint)"

esc="$(printf '\033')"
clean_log() {
    # strip ANSI colours and progress noise
    LC_ALL=C sed -e "s/${esc}\[[0-9;]*[A-Za-z]//g" "$log" 2>/dev/null \
        | grep -Ev '^(Download|Progress|\[INFO\] Download|> Task .*(UP-TO-DATE|NO-SOURCE|SKIPPED|FROM-CACHE)$|[[:space:]]*$)'
}

counts() {
    clean_log | grep -E 'Tests run: [0-9]+, Failures|[0-9]+ tests? completed|^Tests:|[0-9]+ (passed|failed)|^test result:|^(ok|FAIL)[[:space:]]|BUILD (SUCCESS|FAILURE|SUCCESSFUL|FAILED)' \
        | tail -n 3 | paste -sd'|' - | sed 's/|/ | /g' | cut -c1-300
}

if [ "$rc" -eq 0 ]; then
    if [ "$fp_before" != "$fp_after" ]; then
        changed="$(git diff-tree -r --name-only "$fp_before" "$fp_after" 2>/dev/null | head -n 8)"
        echo "rereview tests: PASS (${dur}s) but these files changed while the tests ran, so the pass was not recorded:"
        printf '%s\n' "${changed:-  (unknown)}" | sed 's/^/  /'
        echo "  If the tests themselves write them (coverage, reports, snapshots), add them to .gitignore or to"
        echo "  fingerprint_exclude=<glob>,<glob> in .claude/rereview/config, then re-run. Otherwise re-run when nothing else is editing."
        exit 0
    fi
    printf 'pass\t%s\t%s\t%ss\n' "$(rr_now)" "$cmd" "$dur" > "$RR_STATE/tests/$fp_before"
    rr_log "tests pass fp=$fp_before"
    echo "rereview tests: PASS in ${dur}s - $cmd"
    c="$(counts)"; [ -z "$c" ] || echo "  $c"
    exit 0
fi

rr_log "tests fail rc=$rc"
echo "rereview tests: FAIL (exit $rc, ${dur}s) - $cmd"
c="$(counts)"; [ -z "$c" ] || echo "  $c"
failed="$(clean_log | grep -E '(> [^ ]+ FAILED$|^\[ERROR\] +[A-Za-z0-9_.$]+[.:#][A-Za-z0-9_]+|^FAILED |--- FAIL:|^[[:space:]]*(✕|×|●) |^FAIL[[:space:]]|^---- .* ----$|error(\[E[0-9]+\])?:|ERROR:|Error:|Exception)' | awk '!seen[$0]++' | head -n 25)"
if [ -n "$failed" ]; then
    echo "failures:"
    printf '%s\n' "$failed" | cut -c1-240 | sed 's/^/  /'
fi
echo "tail:"
clean_log | tail -n 30 | cut -c1-240 | sed 's/^/  /'
echo "full log: $log"
exit 1
