#!/usr/bin/env bash
# Token usage of one subagent run, read from its transcript (JSONL).
# Prints: input cache_write cache_read output model
# Streaming writes several lines per message id; the last one per id wins.

rr_transcript_usage() {
    local f="$1"
    [ -f "$f" ] || { echo "0 0 0 0 -"; return; }
    if rr_have_jq; then
        jq -r 'select(.type == "assistant" and .message.usage != null)
               | [(.message.id // "x"), (.message.usage.input_tokens // 0),
                  (.message.usage.cache_creation_input_tokens // 0),
                  (.message.usage.cache_read_input_tokens // 0),
                  (.message.usage.output_tokens // 0), (.message.model // "-")] | @tsv' "$f" 2>/dev/null
    else
        LC_ALL=C awk '
            /"type":"assistant"/ && /"usage"/ {
                id = "x"; if (match($0, /"id":"msg_[^"]*"/)) id = substr($0, RSTART + 6, RLENGTH - 7)
                m = "-"; if (match($0, /"model":"[^"]*"/)) m = substr($0, RSTART + 9, RLENGTH - 10)
                printf "%s\t%d\t%d\t%d\t%d\t%s\n", id, num("input_tokens"), num("cache_creation_input_tokens"), num("cache_read_input_tokens"), num("output_tokens"), m
            }
            function num(k,   s) { if (match($0, "\"" k "\":[0-9]+")) { s = substr($0, RSTART, RLENGTH); sub(/.*:/, "", s); return s + 0 } return 0 }' "$f"
    fi | awk -F'\t' '
        { i[$1] = $2; cw[$1] = $3; cr[$1] = $4; o[$1] = $5; if ($6 != "-" && $6 != "<synthetic>") m = $6 }
        END { for (k in i) { a += i[k]; b += cw[k]; c += cr[k]; d += o[k] } printf "%d %d %d %d %s\n", a, b, c, d, (m == "" ? "-" : m) }'
}
