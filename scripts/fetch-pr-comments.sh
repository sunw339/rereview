#!/usr/bin/env bash
# Fetch review comments of a PR (humans and review bots such as greptile/coderabbit)
# as compact TSV: author<TAB>path:line<TAB>comment (one line, max 400 chars).
# gh's built-in --jq is used, so jq does not need to be installed.
# Usage: fetch-pr-comments.sh <pr-number|pr-url>
pr="${1:-}"
if [ -z "$pr" ]; then echo "usage: fetch-pr-comments.sh <pr-number|pr-url>"; exit 1; fi
if ! command -v gh >/dev/null 2>&1; then echo "rereview learn: gh CLI is not installed; paste the comments instead."; exit 1; fi

case "$pr" in
    http*)
        repo="$(printf '%s' "$pr" | sed -n 's#https\{0,1\}://[^/]*/\([^/]*/[^/]*\)/pull/\([0-9]*\).*#\1#p')"
        num="$(printf '%s' "$pr" | sed -n 's#.*/pull/\([0-9]*\).*#\1#p')"
        ;;
    *)
        repo="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null)"
        num="$pr"
        ;;
esac
[ -n "$repo" ] && [ -n "$num" ] || { echo "rereview learn: could not resolve the PR '$pr'."; exit 1; }

clean='gsub("```[^`]*```"; " [code] ") | gsub("<[^>]+>"; " ") | gsub("[\\r\\n\\t]+"; " ") | gsub("  +"; " ") | .[0:400]'
{
    gh api --paginate "repos/$repo/pulls/$num/comments" \
        --jq ".[] | [.user.login, (.path + \":\" + ((.line // .original_line // 0) | tostring)), (.body | $clean)] | @tsv" 2>/dev/null
    gh api --paginate "repos/$repo/pulls/$num/reviews" \
        --jq ".[] | select((.body // \"\") != \"\") | [.user.login, \"(review)\", (.body | $clean)] | @tsv" 2>/dev/null
    gh api --paginate "repos/$repo/issues/$num/comments" \
        --jq ".[] | [.user.login, \"(conversation)\", (.body | $clean)] | @tsv" 2>/dev/null
} | awk -F'\t' 'length($3) > 15 && !seen[$3]++' | head -n 120
