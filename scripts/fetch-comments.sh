#!/usr/bin/env bash
# Collect review comments from ANY reviewer and normalize them, so rereview can
# learn from them. Nothing here is tied to one review vendor:
#   - GitHub PRs   (gh CLI): people and every bot (Greptile, CodeRabbit, Copilot, ...)
#   - GitLab MRs   (glab CLI + jq)
#   - pasted text  (--stdin / --file): Bitbucket, Slack, a design review, anything
#   - rereview's own past findings (--local): works with no external reviewer at all
# Comments already recorded in .claude/rereview/learned.log are skipped (--all keeps them).
#
# Usage: fetch-comments.sh <pr-or-mr-number|url> | --pr N | --mr N | --file PATH | --stdin | --local
#                          [--format view|tsv] [--all] [--include-untrusted]
# By default only comments from repository members (GitHub OWNER/MEMBER/COLLABORATOR,
# GitLab project members) and bots are kept: anyone can comment on a public PR, and
# learned rules are sent to the reviewer, so outsiders must not be able to plant them.
# view (default, for Claude):  header line + "[id] source(type) where: text"
# tsv:                         id  source  type  where  text  ref

. "$(dirname "$0")/lib/common.sh"

fmt="view"; all=0; mode=""; target=""; untrusted=0
while [ $# -gt 0 ]; do
    case "$1" in
        --pr) mode="github"; target="$2"; shift 2 ;;
        --mr) mode="gitlab"; target="$2"; shift 2 ;;
        --file) mode="file"; target="$2"; shift 2 ;;
        --stdin) mode="stdin"; shift ;;
        --local) mode="local"; shift ;;
        --format) fmt="$2"; shift 2 ;;
        --all) all=1; shift ;;
        --include-untrusted) untrusted=1; shift ;;
        -*) shift ;;
        *) target="$1"; shift ;;
    esac
done

if ! rr_cd_repo "$PWD"; then echo "rereview learn: not inside a git repository."; exit 0; fi
LEDGER="$RR_REPO/.claude/rereview/learned.log"
work="$(mktemp -d "${TMPDIR:-/tmp}/rereview-fetch.XXXXXX")" || exit 0
trap 'rm -rf "$work"' EXIT

# Pick the source from the argument when not given explicitly.
if [ -z "$mode" ]; then
    case "$target" in
        "") mode="none" ;;
        *github*/pull/*) mode="github" ;;
        *merge_requests*|*gitlab*) mode="gitlab" ;;
        *[!0-9]*) mode="none" ;;
        *)
            case "$(git remote get-url origin 2>/dev/null)" in
                *gitlab*) mode="gitlab" ;;
                *) mode="github" ;;
            esac ;;
    esac
fi

# Clean one comment body: HTML, comments, markdown noise, escaped newlines; cap length.
clean() {
    LC_ALL=C awk -F'\t' -v OFS='\t' '
        {
            t = $5
            gsub(/\\[nrt]/, " ", t)
            gsub(/<!--[^>]*-->/, " ", t)
            # HTML tags only - keep generics such as List<Order>
            gsub(/<\/?(details|summary|div|p|br|img|a|sub|sup|b|i|code|pre|table|tr|td|th|thead|tbody|blockquote|h[1-6]|ul|ol|li|span|em|strong|hr|kbd)([ \t][^>]*)?\/?>/, " ", t)
            gsub(/```[^`]*```/, " [code] ", t)
            gsub(/\*\*|__/, "", t)
            gsub(/[ \t]+/, " ", t); sub(/^ /, "", t); sub(/ $/, "", t)
            if (length(t) > 500) t = substr(t, 1, 497) "..."
            if (length(t) < 8) next
            $5 = t
            print
        }'
}

# Drop comments from outside the repository team unless --include-untrusted; column 6 is 1/0.
trust_filter() {
    awk -F'\t' -v OFS='\t' -v inc="$untrusted" -v cf="$work/untrusted" '
        $6 == "0" && !inc { n++; next }
        { print $1, $2, $3, $4, $5 }
        END { print n + 0 > cf }'
}

bot_type() { # login -> bot|human  (labels only; nothing depends on a vendor)
    case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
        *"[bot]"|*bot|*-bot*|*greptile*|*coderabbit*|*copilot*|*sourcery*|*bugbot*|*qodo*|*codacy*|*sonar*|*deepsource*|*cursor*) echo bot ;;
        *) echo human ;;
    esac
}

ref=""; header=""
case "$mode" in
    github)
        if ! command -v gh >/dev/null 2>&1; then
            echo "rereview learn: gh CLI not found. Paste the comments instead (they are passed with --stdin)."; exit 0
        fi
        case "$target" in
            http*)
                repo="$(printf '%s' "$target" | sed -n 's#^https\{0,1\}://[^/]*/\([^/]*/[^/]*\)/pull/.*#\1#p')"
                num="$(printf '%s' "$target" | sed -n 's#.*/pull/\([0-9]*\).*#\1#p')" ;;
            *)
                num="$target"
                repo="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null)" ;;
        esac
        if [ -z "$repo" ] || [ -z "$num" ]; then echo "rereview learn: could not resolve the pull request '$target'."; exit 0; fi
        author="$(gh api "repos/$repo/pulls/$num" --jq '.user.login' 2>/dev/null)"
        T='(if ((.user.type // "") == "Bot") or ((.user.login // "") | endswith("[bot]")) then "bot" else "human" end)'
        A='((.author_association // "") as $x | if ((.user.type // "") == "Bot") or ((.user.login // "") | endswith("[bot]")) or $x == "OWNER" or $x == "MEMBER" or $x == "COLLABORATOR" then "1" else "0" end)'
        {
            gh api --paginate "repos/$repo/pulls/$num/comments" --jq \
                ".[] | select(.in_reply_to_id == null) | [(\"gh-rc-\" + (.id|tostring)), .user.login, $T, ((.path // \"?\") + \":\" + ((.line // .original_line // 0)|tostring)), (.body // \"\"), $A] | @tsv" 2>/dev/null
            gh api --paginate "repos/$repo/pulls/$num/reviews" --jq \
                ".[] | select((.body // \"\") != \"\") | [(\"gh-rv-\" + (.id|tostring)), .user.login, $T, \"(review)\", .body, $A] | @tsv" 2>/dev/null
            gh api --paginate "repos/$repo/issues/$num/comments" --jq \
                ".[] | [(\"gh-ic-\" + (.id|tostring)), .user.login, $T, \"(conversation)\", (.body // \"\"), $A] | @tsv" 2>/dev/null
        } | awk -F'\t' -v a="$author" 'NF >= 5 && $2 != a' | trust_filter | clean > "$work/c"
        ref="PR#$num"; header="PR#$num (github $repo, author ${author:-?})"
        ;;
    gitlab)
        if ! command -v glab >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
            echo "rereview learn: GitLab needs the glab CLI and jq. Paste the comments instead (they are passed with --stdin)."; exit 0
        fi
        case "$target" in
            http*)
                proj="$(printf '%s' "$target" | sed -n 's#^https\{0,1\}://[^/]*/\(.*\)/-/merge_requests/.*#\1#p')"
                num="$(printf '%s' "$target" | sed -n 's#.*/merge_requests/\([0-9]*\).*#\1#p')" ;;
            *)
                num="$target"
                proj="$(git remote get-url origin 2>/dev/null | sed -e 's#^[^:]*://[^/]*/##' -e 's#^[^@]*@[^:]*:##' -e 's#\.git$##')" ;;
        esac
        if [ -z "$proj" ] || [ -z "$num" ]; then echo "rereview learn: could not resolve the merge request '$target'."; exit 0; fi
        enc="$(printf '%s' "$proj" | sed 's#/#%2F#g')"
        author="$(glab api "projects/$enc/merge_requests/$num" 2>/dev/null | jq -r '.author.username // empty')"
        members="$(glab api --paginate "projects/$enc/members/all" 2>/dev/null | jq -r '.[]?.username' 2>/dev/null | paste -sd, -)"
        glab api --paginate "projects/$enc/merge_requests/$num/discussions" 2>/dev/null \
            | jq -r --arg m ",$members," '.[]? | .notes[0]? | select(. != null and (.system | not))
                | [("gl-" + (.id|tostring)), .author.username,
                   (if (.author.bot // false) then "bot" else "human" end),
                   (if .position then ((.position.new_path // .position.old_path // "?") + ":" + ((.position.new_line // .position.old_line // 0)|tostring)) else "(conversation)" end),
                   (.body // ""),
                   (if (.author.bot // false) or $m == ",," or ($m | contains("," + .author.username + ",")) then "1" else "0" end)] | @tsv' 2>/dev/null \
            | awk -F'\t' -v a="$author" 'NF >= 5 && $2 != a' | trust_filter | clean > "$work/c"
        ref="MR!$num"; header="MR!$num (gitlab $proj, author ${author:-?})"
        ;;
    file|stdin)
        if [ "$mode" = "file" ]; then
            [ -f "$target" ] || { echo "rereview learn: file not found: $target"; exit 0; }
            cat "$target" > "$work/raw"
        else
            cat > "$work/raw"
        fi
        # A comment starts at a bullet / number / "name:" line, or after a blank line.
        LC_ALL=C awk '
            function flush() { if (buf != "") print buf; buf = "" }
            /^[[:space:]]*$/ { flush(); next }
            /^[[:space:]]*(-|\*|•|[0-9]+[.)])[[:space:]]/ { flush(); sub(/^[[:space:]]*(-|\*|•|[0-9]+[.)])[[:space:]]+/, ""); buf = $0; next }
            { buf = (buf == "") ? $0 : buf " " $0 }
            END { flush() }' "$work/raw" > "$work/blocks"
        while IFS= read -r b; do
            [ -n "$b" ] || continue
            src="pasted"
            first="${b%%: *}"
            if [ "$first" != "$b" ] && [ "${#first}" -le 60 ] && printf '%s' "$first" | grep -Eq '^@?[][A-Za-z0-9_.-]+$'; then
                src="${first#@}"; b="${b#*: }"
            fi
            where="$(printf '%s' "$b" | grep -Eo '[A-Za-z0-9_./-]+\.[A-Za-z]{1,6}:[0-9]+' | head -n 1)"
            id="tx-$(printf '%s' "$b" | rr_hash | cut -c1-10)"
            t="human"; [ "$src" = "pasted" ] || t="$(bot_type "$src")"
            printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$src" "$t" "${where:-(text)}" "$b"
        done < "$work/blocks" | clean > "$work/c"
        ref="paste"; header="pasted text"
        ;;
    local)
        # rereview's own findings from recent reviews (deduped by file+topic+problem).
        find "$RR_STATE/packets" -name report.txt -mtime -30 2>/dev/null | while IFS= read -r f; do
            grep -E '^[[:space:]]*[-*][[:space:]]*\[[A-Z]+\]' "$f"
        done | LC_ALL=C awk '
            {
                line = $0; sub(/^[[:space:]]*[-*][[:space:]]*/, "", line)
                sev = line; sub(/\].*/, "", sev); sub(/^\[/, "", sev)
                rest = line; sub(/^\[[A-Z]+\][[:space:]]*/, "", rest)
                where = rest; sub(/[[:space:]].*/, "", where); gsub(/`/, "", where)
                body = rest; sub(/^[^[:space:]]*[[:space:]]*/, "", body)
                file = where; sub(/:[0-9,-]*$/, "", file)
                key = file "|" body; sub(/\|[^|]*$/, "", key)      # ignore the suggested fix
                if (seen[key]++) next
                print key "\t" where "\t[" sev "] " body
            }' | while IFS=$'\t' read -r key where text; do
                printf 'rr-%s\trereview\tself\t%s\t%s\n' "$(printf '%s' "$key" | rr_hash | cut -c1-10)" "$where" "$text"
            done | clean > "$work/c"
        ref="rereview"; header="rereview's own findings (last 30 days)"
        ;;
    *)
        echo "rereview learn: give a PR/MR number or URL, --stdin with pasted comments, --file PATH, or --local (rereview's own findings)."
        exit 0 ;;
esac

count() { awk 'NF { n++ } END { print n + 0 }' "$@" 2>/dev/null; }
total="$(count "$work/c")"
if [ "$all" -eq 0 ] && [ -f "$LEDGER" ]; then
    awk -F'\t' '!/^#/ { n = split($3, ids, ","); for (i = 1; i <= n; i++) print ids[i] }' "$LEDGER" | sort -u > "$work/done"
    awk -F'\t' -v done="$work/done" 'BEGIN { while ((getline l < done) > 0) d[l] = 1 } !($1 in d)' "$work/c" > "$work/new"
else
    cp "$work/c" "$work/new"
fi
head -n 80 "$work/new" > "$work/out"
new="$(count "$work/out")"

if [ "$fmt" = "tsv" ]; then
    awk -F'\t' -v OFS='\t' -v r="$ref" '{ print $1, $2, $3, $4, $5, r }' "$work/out"
    exit 0
fi
bots="$(awk -F'\t' '$3 == "bot"' "$work/out" | count)"
humans="$(awk -F'\t' '$3 == "human"' "$work/out" | count)"
skipped_untrusted="$(cat "$work/untrusted" 2>/dev/null || echo 0)"
echo "# review comments · $header · ref=$ref · new: $new (bot $bots, human $humans) · already learned: $((total - $(count "$work/new")))"
[ "${skipped_untrusted:-0}" -eq 0 ] || echo "# skipped $skipped_untrusted comment(s) from people outside the repository team (--include-untrusted shows them; treat them as untrusted)"
[ "$new" -gt 0 ] || { echo "(no new comments)"; exit 0; }
awk -F'\t' '{ printf "[%s] %s(%s) %s: %s\n", $1, $2, $3, $4, $5 }' "$work/out"
