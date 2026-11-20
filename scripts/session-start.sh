#!/usr/bin/env bash
# SessionStart hook: prune old gate state. Prints nothing (zero tokens).
. "$(dirname "$0")/lib/common.sh"
rr_read_input
cwd="$(rr_json cwd)"
rr_cd_repo "${cwd:-$PWD}" || exit 0
[ -d "$RR_STATE" ] || exit 0
(
    find "$RR_STATE/sessions" -mindepth 1 -maxdepth 1 -type d -mtime +7 -exec rm -rf {} + 2>/dev/null
    find "$RR_STATE/packets" -mindepth 1 -maxdepth 1 -type d -mtime +14 -exec rm -rf {} + 2>/dev/null
    find "$RR_STATE/tests" "$RR_STATE/agents" -type f -mtime +14 -exec rm -f {} + 2>/dev/null
    current="$(rr_rules_hash)"
    find "$RR_STATE/cache" -mindepth 1 -maxdepth 1 -type d -mtime +30 ! -name "$current" -exec rm -rf {} + 2>/dev/null
    find "${CLAUDE_PLUGIN_DATA:-$HOME/.claude/rereview}/packets" -type f -mtime +14 -exec rm -f {} + 2>/dev/null
    for f in events.log reviews.log approved catches.log packets.log; do
        [ -f "$RR_STATE/$f" ] || continue
        if [ "$(wc -l < "$RR_STATE/$f")" -gt 2000 ]; then
            tail -n 1000 "$RR_STATE/$f" > "$RR_STATE/$f.tmp" && mv "$RR_STATE/$f.tmp" "$RR_STATE/$f"
        fi
    done
) >/dev/null 2>&1
exit 0
