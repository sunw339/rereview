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

# ---- Was this a real review of the packet? Check the reviewer's own transcript:
# its prompt must be exactly "Review packet: <path>" (nothing the main agent could
# use to steer it) and it must have Read the packet. No transcript -> unverified.
pkt="$pdir/packet.md"
tpath="$(rr_json agent_transcript_path)"
if [ -z "$tpath" ]; then
    main_t="$(rr_json transcript_path)"
    [ -n "$main_t" ] && [ -n "$agent_id" ] && tpath="${main_t%.jsonl}/subagents/agent-$agent_id.jsonl"
fi
case "$tpath" in "~/"*) tpath="$HOME/${tpath#\~/}" ;; esac
reject() {
    printf '%s (packet %s)\n' "$1" "$packet_id" > "$RR_STATE/rejected"
    rr_log "verdict rejected packet=$packet_id: $1"
    exit 0
}
if [ -n "$tpath" ] && [ -f "$tpath" ]; then
    if rr_have_jq; then
        first_prompt="$(jq -rs '[.[] | select(.type == "user") | .message.content | strings][0] // ""' "$tpath" 2>/dev/null)"
    else
        first_prompt="$(grep -m 1 '"type":"user"' "$tpath" | LC_ALL=C awk -v KEY=content -f "$RR_LIB_DIR/json.awk")"
    fi
    first_prompt="$(printf '%s' "$first_prompt" | tr '\n\t' '  ' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    if [ "$first_prompt" != "Review packet: $pkt" ]; then
        reject "the reviewer was started with extra text in its prompt. Start it with exactly: Review packet: $pkt"
    fi
    if ! grep -F "\"file_path\":\"$pkt\"" "$tpath" | grep -q '"name":"Read"'; then
        if [ "$event" = "SubagentStop" ] && ! rr_json_true stop_hook_active; then
            reason="Your verdict was not recorded: you did not read the packet. Read $pkt with the Read tool, review the change, then reply with the verdict block."
            printf '{"decision":"block","reason":"%s"}\n' "$(rr_json_escape "$reason")"
            exit 0
        fi
        reject "the reviewer did not read the packet"
    fi
else
    rr_log "verdict unverified packet=$packet_id (no transcript)"
fi
rm -f "$RR_STATE/rejected"

# One report can arrive twice: in auto permission mode the reviewer reports through
# SubagentHandback and SubagentStop carries the same text (Claude Code 2.1.353+),
# and both hooks run at the same moment. Claim (agent, report) atomically with
# mkdir so reviews.log and catches.log count it once. A reviewer that was sent
# back and replies with a different report hashes differently and is recorded.
if [ -n "$agent_id" ]; then
    rhash="$(printf '%s\n' "$report" | sed 's/[[:space:]]*$//' | grep -v '^$' | rr_hash)"
    if ! mkdir "$RR_STATE/agents/$agent_id.$rhash" 2>/dev/null; then
        rr_log "verdict duplicate packet=$packet_id agent=$agent_id event=$event - already recorded"
        exit 0
    fi
fi

# Findings -> "SEVERITY<TAB>path"
printf '%s\n' "$report" | sed -n 's/^[[:space:]]*[-*][[:space:]]*\[\([A-Z]*\)\][[:space:]]*\([^[:space:]]*\).*/\1	\2/p' \
    | awk -F'\t' '{ p = $2; gsub(/`/, "", p); sub(/^\.\//, "", p); sub(/:[0-9,-]*$/, "", p); sub(/[:,;]+$/, "", p); print $1 "\t" p }' > "$pdir/findings.tsv"

blocking_paths="$(awk -F'\t' -v b=",$block_on," 'index(b, "," $1 ",") { print $2 }' "$pdir/findings.tsv" | sort -u)"
n_block="$(awk -F'\t' -v b=",$block_on," 'index(b, "," $1 ",")' "$pdir/findings.tsv" | grep -c .)"
n_other="$(awk -F'\t' -v b=",$block_on," '!index(b, "," $1 ",")' "$pdir/findings.tsv" | grep -c .)"

# Map every blocking finding to packet files. Paths may come back absolute, with
# ./ or as a bare file name; a blocking finding that matches no packet file means
# we cannot tell which file failed, so nothing is cached.
cut -f2 "$pdir/files" > "$pdir/paths"
printf '%s\n' "$blocking_paths" | awk -v pf="$pdir/paths" -v root="$RR_REPO/" '
    function ends(s, t) { return length(s) >= length(t) && substr(s, length(s) - length(t) + 1) == t }
    BEGIN { while ((getline l < pf) > 0) P[++n] = l }
    NF {
        bp = $0; if (index(bp, root) == 1) bp = substr(bp, length(root) + 1)
        hit = 0
        for (i = 1; i <= n; i++) if (P[i] == bp || ends(P[i], "/" bp) || ends(bp, "/" P[i])) { print "HIT\t" P[i]; hit = 1 }
        if (!hit) print "MISS\t" bp
    }' > "$pdir/blockmap"

cached=0
if [ "$verdict" = "FAIL" ] && [ "$n_block" -eq 0 ]; then
    : # FAIL without attributable findings: cache nothing (conservative)
elif grep -q '^MISS' "$pdir/blockmap"; then
    rr_log "blocking finding outside the packet files: $(grep '^MISS' "$pdir/blockmap" | cut -f2 | head -n 3 | paste -sd' ' -) - nothing cached"
else
    while IFS=$'\t' read -r st path key; do
        [ -n "$key" ] || continue
        grep -Fxq "HIT	$path" "$pdir/blockmap" && continue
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
