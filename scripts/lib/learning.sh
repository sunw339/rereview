#!/usr/bin/env bash
# Learning metrics shared by status.sh and ship.sh.
#   learned.log  (committed, team-wide): which review comments became rules/checks, repeats
#   catches.log  (local, .git/rereview): findings whose topic is a rule/check/hint id

# "id<TAB>source" for every learned rule/check (from the ledger).
rr_learned_sources() {
    local led="$RR_REPO/.claude/rereview/learned.log"
    [ -f "$led" ] || return 0
    awk -F'\t' '!/^#/ && ($2 == "rule" || $2 == "check") && $7 ~ /^L-/ { print $7 "\t" $4 }' "$led"
}

rr_learning_summary() {
    local led="$RR_REPO/.claude/rereview/learned.log" catches="$RR_STATE/catches.log"
    [ -f "$led" ] || [ -f "$catches" ] || return 0
    echo "learning (any reviewer: people, review bots, pasted text, rereview itself):"
    if [ -f "$led" ]; then
        awk -F'\t' '!/^#/ && ($2 == "rule" || $2 == "check") { n++; k[$2]++; s[$4]++ }
            END {
                if (!n) { print "  learned: nothing yet - run the rereview:learn skill on a reviewed PR"; exit }
                printf "  learned: %d (rules %d, checks %d) from", n, k["rule"], k["check"]
                for (x in s) printf " %s %d", x, s[x]; printf "\n"
            }' "$led"
    fi
    if [ -f "$catches" ]; then
        rr_learned_sources > "$RR_STATE/.learned_ids" 2>/dev/null
        awk -F'\t' -v ids="$RR_STATE/.learned_ids" '
            BEGIN { while ((getline l < ids) > 0) { split(l, f, "\t"); L[f[1]] = 1 } }
            { if ($2 in L) { nl++; c[$2]++ } else if ($2 ~ /^[A-Za-z]+-?[0-9]+$/) nt++; else nh++ }
            END {
                printf "  caught before a PR: learned rules %d", nl
                if (nl) { printf " ("; sep = ""; for (k in c) { printf "%s%s x%d", sep, k, c[k]; sep = ", " } printf ")" }
                printf " · team rules %d · built-in hints %d\n", nt, nh
            }' "$catches"
    fi
    if [ -f "$led" ]; then
        awk -F'\t' '!/^#/ && $5 ~ /^(PR#|MR!)/ && $2 != "skip" {
                if (!($5 in seen)) { seen[$5] = 1; order[++n] = $5 }
                tot[$5]++; if ($2 == "repeat") rep[$5]++
            }
            END {
                if (!n) exit
                printf "  repeat comments (issue already covered by a rule, still reported):"
                for (i = (n > 6 ? n - 5 : 1); i <= n; i++) { r = order[i]; printf " %s %d/%d", r, rep[r], tot[r] }
                printf "\n"
            }' "$led"
    fi
}

# PR body lines: learned rules that caught something since unix time $1.
rr_learned_catches_since() {
    local since="$1" catches="$RR_STATE/catches.log"
    [ -f "$catches" ] || return 0
    rr_learned_sources > "$RR_STATE/.learned_ids" 2>/dev/null
    awk -F'\t' -v s="$since" -v ids="$RR_STATE/.learned_ids" '
        BEGIN { while ((getline l < ids) > 0) { split(l, f, "\t"); src[f[1]] = f[2] } }
        $1 >= s && ($2 in src) { c[$2]++; n++ }
        END {
            if (!n) exit
            printf "- Caught before this PR by rules learned from earlier reviews:"
            sep = " "; for (k in c) { printf "%s%s x%d (from %s)", sep, k, c[k], src[k]; sep = ", " }
            printf "\n"
        }' "$catches"
}
