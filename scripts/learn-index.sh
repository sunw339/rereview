#!/usr/bin/env bash
# One line per existing rule and check, so Claude can match new review comments
# against them without reading the whole rule files (cheaper than the full text).
. "$(dirname "$0")/lib/common.sh"
if ! rr_cd_repo "$PWD"; then echo "rereview learn: not inside a git repository."; exit 0; fi
D="$RR_REPO/.claude/rereview"

rules_index() { # file scope
    [ -f "$1" ] || return 0
    awk -v scope="$2" '
        function out() {
            if (title == "") return
            printf "- %s [%s] %s: %s (%s%s)\n", (id == "" ? "-" : id), (sev == "" ? "?" : sev),
                (app == "" ? "all files" : "applies " app), title, scope, (from == "" ? "" : ", from " from)
        }
        incom { if (index($0, "-->")) incom = 0; next }
        /^[ \t]*<!--/ { if (!index($0, "-->")) incom = 1; next }
        !seen_section && $0 !~ /^## / && $0 !~ /^# / && $0 !~ /^[ \t]*$/ { general++ }
        /^## / {
            seen_section = 1
            out(); t = substr($0, 4); id = ""; sev = ""; app = ""; from = ""
            if (match(t, /^[A-Za-z]+-?[0-9]+\.[ \t]*/)) { id = substr(t, 1, RLENGTH); sub(/\.[ \t]*$/, "", id); t = substr(t, RLENGTH + 1) }
            title = t; next
        }
        title != "" && tolower($0) ~ /^applies:/ { app = $0; sub(/^[^:]*:[ \t]*/, "", app) }
        title != "" && tolower($0) ~ /^severity:/ { sev = $0; sub(/^[^:]*:[ \t]*/, "", sev) }
        title != "" && tolower($0) ~ /^learned-from:/ { from = $0; sub(/^[^:]*:[ \t]*/, "", from); sub(/[ \t]*·.*/, "", from) }
        END { out(); if (general) printf "- (general) %d line(s) outside sections, sent with every review (%s)\n", general, scope }' "$1"
}

checks_index() { # file scope
    [ -f "$1" ] || return 0
    awk -F'\t' -v scope="$2" '!/^#/ && NF >= 6 { printf "- %s %s: %s (%s)\n", $1, $2, $6, scope }' "$1"
}

echo "# existing rereview rules (match new comments against these; a match is a \"repeat\")"
echo "learn_mode=$(rr_config learn_mode ask) · next id $(rr_next_learn_id)"
r="$(rules_index "$D/rules.md" team; rules_index "$D/rules.local.md" local; rules_index "$HOME/.claude/rereview/rules.md" user)"
c="$(checks_index "$D/checks.tsv" team; checks_index "$D/checks.local.tsv" local)"
echo "rules:"; printf '%s\n' "${r:-  (none)}"
echo "regex checks (zero-token):"; printf '%s\n' "${c:-  (none)}"
if [ -f "$D/learned.log" ]; then
    awk -F'\t' '!/^#/ && NF >= 3 { n += split($3, x, ","); k[$2]++ }
        END { printf "ledger: %d comments processed (rule %d, check %d, repeat %d, fix %d, skip %d)\n", n, k["rule"], k["check"], k["repeat"], k["fix"], k["skip"] }' "$D/learned.log"
fi
