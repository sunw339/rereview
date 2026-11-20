#!/usr/bin/env bash
# Record what was learned from review comments. Reads "key: value" records from
# stdin, separated by a line "---" (send them through a quoted heredoc: comment
# text often contains backticks and quotes).
#
#   kind: rule | check | repeat | fix | skip
#   comments: <comment ids from fetch-comments.sh, comma separated>
#   source: <reviewer: person or bot name>          ref: <PR#12 | MR!3 | paste | rereview>
#   where: <path:line>                                (optional)
#   rule   -> title, why, severity (blocker|major|minor, default major), applies (globs, optional), scope (team|local)
#   check  -> regex (portable ERE), message, globs (default *), flags (- or i), unless (ERE or -), scope
#   repeat -> rule: <existing id the comment repeats>
#   fix    -> note: <one-off issue fixed in code>
#   skip   -> note: <why it is not actionable>
#
# rule/check get the next id (L-0001 ...) and are appended to .claude/rereview/
# rules.md / checks.tsv (scope local: rules.local.md / checks.local.tsv).
# Every record is logged in .claude/rereview/learned.log (commit it: the team then
# shares what was learned, and processed comments are never shown again).

. "$(dirname "$0")/lib/common.sh"
if ! rr_cd_repo "$PWD"; then echo "rereview learn: not inside a git repository."; exit 1; fi
D="$RR_REPO/.claude/rereview"
mkdir -p "$D"
LEDGER="$D/learned.log"
[ -f "$LEDGER" ] || printf '# rereview learned.log: review comments already processed (commit this file; the team shares it)\n# date\tkind\tcomment-ids\tsource\tref\twhere\trule\tsummary\n' > "$LEDGER"

errors=0; n=0
one_line() { printf '%s' "$1" | tr '\t\r\n' '   ' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }

ensure_rules_file() {
    [ -f "$1" ] && return 0
    printf '# Review rules\n\n<!-- One "## " section per rule; optional "applies:" globs and "severity:" lines.\nRules with an L- id were learned from review comments ("learned-from:"). -->\n' > "$1"
}
ensure_checks_file() {
    [ -f "$1" ] && return 0
    printf '# Static checks run by bash on added lines (zero model tokens).\n# id\tglobs\tflags\tregex\tunless\tmessage\n' > "$1"
}

valid_regex() { # $1 regex -> 0 if usable
    case "$1" in
        *'\b'*|*'\B'*|*'\d'*|*'\D'*|*'\s'*|*'\S'*|*'\w'*|*'\W'*) echo "uses \\b/\\d/\\s/\\w (not portable ERE; use [[:space:]], [0-9], [A-Za-z0-9_])"; return 1 ;;
    esac
    if printf '%s' "$1" | grep -Eq '\{[0-9]'; then echo "uses {n,m} intervals (not portable; repeat the atom instead)"; return 1; fi
    RE="$1" LC_ALL=C awk 'BEGIN { re = ENVIRON["RE"]; if ("" ~ re) exit 3; exit 0 }' 2>/dev/null
    case $? in
        0) return 0 ;;
        3) echo "matches the empty string (would flag every line)"; return 1 ;;
        *) echo "does not compile as an awk ERE"; return 1 ;;
    esac
}

ledger() { # kind ids source ref where rule summary
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%Y-%m-%d)" "$1" "$(one_line "$2")" "$(one_line "${3:-?}")" \
        "$(one_line "${4:-?}")" "$(one_line "${5:--}")" "${6:--}" "$(one_line "$7" | cut -c1-160)" >> "$LEDGER"
}

process() {
    [ -n "$k_kind" ] || return 0
    n=$((n + 1))
    local id file
    if [ -z "$k_comments" ]; then
        echo "record $n ($k_kind): missing 'comments:' (the ids printed by fetch-comments.sh)"; errors=$((errors + 1)); return
    fi
    case "$k_kind" in
        rule)
            if [ -z "$k_title" ] || [ -z "$k_why" ]; then echo "record $n (rule): needs 'title:' and 'why:'"; errors=$((errors + 1)); return; fi
            case "${k_severity:-major}" in blocker|major|minor) ;; *) echo "record $n (rule): severity must be blocker, major or minor"; errors=$((errors + 1)); return ;; esac
            file="$D/rules.md"; [ "$k_scope" = "local" ] && file="$D/rules.local.md"
            ensure_rules_file "$file"
            id="$(rr_next_learn_id)"
            {
                printf '\n## %s. %s\n' "$id" "$(one_line "$k_title")"
                [ -z "$k_applies" ] || printf 'applies: %s\n' "$(one_line "$k_applies")"
                printf 'severity: %s\n' "${k_severity:-major}"
                printf 'learned-from: %s · %s%s\n' "$(one_line "${k_source:-?}")" "$(one_line "${k_ref:-?}")" "${k_where:+ $(one_line "$k_where")}"
                printf '%s\n' "$(one_line "$k_why")"
            } >> "$file"
            ledger rule "$k_comments" "$k_source" "$k_ref" "$k_where" "$id" "$k_title"
            echo "added $id rule (${k_scope:-team}): $(one_line "$k_title")"
            ;;
        check)
            if [ -z "$k_regex" ] || [ -z "$k_message" ]; then echo "record $n (check): needs 'regex:' and 'message:'"; errors=$((errors + 1)); return; fi
            local why
            if ! why="$(valid_regex "$k_regex")"; then echo "record $n (check): regex $why - add it as a rule instead or fix the regex"; errors=$((errors + 1)); return; fi
            if [ -n "$k_unless" ] && [ "$k_unless" != "-" ] && ! why="$(valid_regex "$k_unless")"; then
                echo "record $n (check): unless-regex $why"; errors=$((errors + 1)); return
            fi
            file="$D/checks.tsv"; [ "$k_scope" = "local" ] && file="$D/checks.local.tsv"
            ensure_checks_file "$file"
            id="$(rr_next_learn_id)"
            printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$(one_line "${k_globs:-*}" | tr -d ' ')" "${k_flags:--}" "$k_regex" "${k_unless:--}" \
                "$(one_line "$k_message") (learned from $(one_line "${k_source:-?}") $(one_line "${k_ref:-?}"))" >> "$file"
            ledger check "$k_comments" "$k_source" "$k_ref" "$k_where" "$id" "$k_message"
            echo "added $id check (${k_scope:-team}): $(one_line "$k_message")"
            ;;
        repeat)
            if [ -z "$k_rule" ] || ! rr_known_rule_ids | grep -Fxq "$k_rule"; then
                echo "record $n (repeat): 'rule:' must be an existing rule or check id"; errors=$((errors + 1)); return
            fi
            ledger repeat "$k_comments" "$k_source" "$k_ref" "$k_where" "$k_rule" "${k_note:-repeats $k_rule}"
            echo "repeat of $k_rule recorded"
            ;;
        fix|skip)
            ledger "$k_kind" "$k_comments" "$k_source" "$k_ref" "$k_where" "-" "${k_note:-}"
            echo "$k_kind recorded: $(one_line "${k_note:-}" | cut -c1-80)"
            ;;
        *) echo "record $n: unknown kind '$k_kind'"; errors=$((errors + 1)) ;;
    esac
}

reset() {
    k_kind=""; k_comments=""; k_source=""; k_ref=""; k_where=""; k_title=""; k_why=""; k_severity=""
    k_applies=""; k_scope=""; k_globs=""; k_flags=""; k_regex=""; k_unless=""; k_message=""; k_rule=""; k_note=""
}

reset
while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in
        ---*) process; reset; continue ;;
        ""|"#"*) continue ;;
    esac
    key="${line%%:*}"; [ "$key" != "$line" ] || continue
    val="${line#*:}"; val="${val# }"
    key="$(printf '%s' "$key" | tr '[:upper:]' '[:lower:]' | tr -d ' ')"
    case "$key" in
        kind) k_kind="$(one_line "$val")" ;;
        comments|comment|ids) k_comments="$(printf '%s' "$val" | tr -d ' ')" ;;
        source|reviewer) k_source="$val" ;;
        ref|pr) k_ref="$val" ;;
        where|location) k_where="$val" ;;
        title) k_title="$val" ;;
        why|text) k_why="$val" ;;
        severity) k_severity="$(one_line "$val" | tr '[:upper:]' '[:lower:]')" ;;
        applies) k_applies="$val" ;;
        scope|file) k_scope="$(one_line "$val")" ;;
        globs|glob) k_globs="$val" ;;
        flags) k_flags="$(one_line "$val")" ;;
        regex) k_regex="$val" ;;
        unless) k_unless="$val" ;;
        message) k_message="$val" ;;
        rule) k_rule="$(one_line "$val")" ;;
        note|reason) k_note="$val" ;;
    esac
done
process

[ "$n" -gt 0 ] || { echo "rereview learn: no records on stdin."; exit 1; }
echo "rereview learn: $n record(s), $errors error(s). Rule files changed -> the next review re-checks changed files against them."
[ "$errors" -eq 0 ]
