#!/usr/bin/env bash
# SubagentStop hook (matcher: rereview reviewers) and PostToolUse(SubagentHandback).
# Reads the reviewer's verdict block straight from the harness - the main
# conversation cannot write it - and turns it into review-cache entries:
# every file in the packet without a blocking finding is marked reviewed for its
# exact content. Prints nothing on success (zero tokens).
#
# Verdict block (last thing in the reviewer reply):
#   REREVIEW_PACKET: <id>
#   REREVIEW_VERDICT: PASS|FAIL
#   - [MAJOR] path/to/File.java:42 topic | problem | fix

. "$(dirname "$0")/lib/common.sh"
rr_read_input

agent_type="$(rr_json agent_type)"
case "$agent_type" in rereview:*) ;; *) exit 0 ;; esac
event="$(rr_json hook_event_name)"
agent_id="$(rr_json agent_id)"

if [ "$event" = "SubagentStop" ]; then
    report="$(rr_json last_assistant_message)"
else
    report="$(rr_json message)"
fi

packet_id="$(printf '%s\n' "$report" | sed -n 's/^[[:space:]*`]*REREVIEW_PACKET:[[:space:]]*\([A-Za-z0-9]*\).*/\1/p' | tail -n 1)"
verdict="$(printf '%s\n' "$report" | grep -Eo 'REREVIEW_VERDICT:[[:space:]]*(PASS|FAIL)' | tail -n 1 | grep -Eo 'PASS|FAIL')"

index_dir="${CLAUDE_PLUGIN_DATA:-$HOME/.claude/rereview}/packets"
repo=""
[ -n "$packet_id" ] && [ -f "$index_dir/$packet_id" ] && repo="$(cat "$index_dir/$packet_id")"
[ -n "$repo" ] || repo="$(rr_json cwd)"
rr_cd_repo "$repo" 2>/dev/null || exit 0
mkdir -p "$RR_STATE/agents"

if [ -z "$packet_id" ] || [ -z "$verdict" ] || [ ! -d "$RR_STATE/packets/$packet_id" ]; then
    # Report already delivered through SubagentHandback? Then nothing to do.
    [ -n "$agent_id" ] && [ -f "$RR_STATE/agents/$agent_id" ] && exit 0
    if [ "$event" = "SubagentStop" ] && ! rr_json_true stop_hook_active; then
        reason="Your reply must end with the rereview verdict block, exactly: a line 'REREVIEW_PACKET: <id from the packet>', a line 'REREVIEW_VERDICT: PASS' or 'REREVIEW_VERDICT: FAIL', then one '- [SEVERITY] path:line topic | problem | fix' line per finding. Re-send only that block."
        printf '{"decision":"block","reason":"%s"}\n' "$(rr_json_escape "$reason")"
    fi
    rr_log "verdict missing agent=$agent_type id=$agent_id"
    exit 0
fi

pdir="$RR_STATE/packets/$packet_id"
block_on="$(rr_config block_on BLOCKER,MAJOR)"

# Findings -> "SEVERITY<TAB>path"
printf '%s\n' "$report" | sed -n 's/^[[:space:]]*[-*][[:space:]]*\[\([A-Z]*\)\][[:space:]]*\([^[:space:]]*\).*/\1	\2/p' \
    | awk -F'\t' '{ p = $2; gsub(/`/, "", p); sub(/^\.\//, "", p); sub(/:[0-9,-]*$/, "", p); sub(/[:,;]+$/, "", p); print $1 "\t" p }' > "$pdir/findings.tsv"

blocking_paths="$(awk -F'\t' -v b=",$block_on," 'index(b, "," $1 ",") { print $2 }' "$pdir/findings.tsv" | sort -u)"
n_block="$(awk -F'\t' -v b=",$block_on," 'index(b, "," $1 ",")' "$pdir/findings.tsv" | grep -c .)"
n_other="$(awk -F'\t' -v b=",$block_on," '!index(b, "," $1 ",")' "$pdir/findings.tsv" | grep -c .)"

cached=0
if [ "$verdict" = "FAIL" ] && [ "$n_block" -eq 0 ]; then
    : # FAIL without attributable findings: cache nothing (conservative)
else
    while IFS=$'\t' read -r st path key; do
        [ -n "$key" ] || continue
        if printf '%s\n' "$blocking_paths" | awk -v p="$path" '
            NF { if (p == $0 || (length($0) > 0 && substr(p, length(p) - length($0) + 1) == $0)) { f = 1; exit } }
            END { exit !f }'; then
            continue
        fi
        rr_cache_put "$key" "pass packet=$packet_id agent=$agent_type path=$path at=$(rr_now)"
        cached=$((cached + 1))
    done < "$pdir/files"
fi

printf '%s\n' "$report" | tail -n 60 > "$pdir/report.txt"

# Catches: findings whose topic is a known rule/check/hint id. For learned rules
# (L-...) this is the "same review comment prevented before the PR" metric.
rr_known_rule_ids > "$pdir/known_ids"
awk '!/^#/ && NF { split($0, f, "\t"); print f[1] }' "$RR_LIB_DIR/hints.tsv" >> "$pdir/known_ids"
printf '%s\n' n-plus-one tx-private entity-exposed >> "$pdir/known_ids"   # hints computed in hints.awk
printf '%s\n' "$report" | LC_ALL=C awk -v ids="$pdir/known_ids" -v pk="$packet_id" -v ts="$(rr_now)" '
    BEGIN { while ((getline l < ids) > 0) if (l != "") known[l] = 1 }
    /^[[:space:]]*[-*][[:space:]]*\[[A-Z]+\]/ {
        line = $0; sub(/^[[:space:]]*[-*][[:space:]]*/, "", line)
        sev = line; sub(/\].*/, "", sev); sub(/^\[/, "", sev)
        rest = line; sub(/^\[[A-Z]+\][[:space:]]*/, "", rest)
        where = rest; sub(/[[:space:]].*/, "", where); gsub(/`/, "", where)
        topic = rest; sub(/^[^[:space:]]*[[:space:]]*/, "", topic); sub(/[[:space:]]*\|.*/, "", topic)
        n = split(topic, w, /[^A-Za-z0-9_-]+/)
        for (i = 1; i <= n; i++) if (w[i] in known) { print ts "\t" w[i] "\t" sev "\t" where "\t" pk; break }
    }' >> "$RR_STATE/catches.log"
[ -n "$agent_id" ] && : > "$RR_STATE/agents/$agent_id"
files_n="$(grep -c . "$pdir/files")"
printf '%s\t%s\t%s\t%s\tfiles=%s\tcached=%s\tblocking=%s\tother=%s\t%s\n' \
    "$(rr_now)" "$packet_id" "$agent_type" "$verdict" "$files_n" "$cached" "$n_block" "$n_other" \
    "$(rr_json agent_transcript_path)" >> "$RR_STATE/reviews.log"
rr_log "verdict $verdict packet=$packet_id cached=$cached blocking=$n_block"
exit 0
