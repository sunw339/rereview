#!/usr/bin/env bash
# Push the current branch and open (or show) a pull request, only when the
# committed state went through the gate (reviewed + tested).
# Usage: ship.sh [push|pr] [--draft]
. "$(dirname "$0")/lib/common.sh"
. "$RR_LIB_DIR/learning.sh"

mode="pr"; draft=""
for a in "$@"; do
    case "$a" in
        push|pr) mode="$a" ;;
        --draft) draft="--draft" ;;
    esac
done

if ! rr_cd_repo "$PWD"; then echo "rereview ship: not inside a git repository."; exit 1; fi
branch="$(git symbolic-ref --short -q HEAD)" || { echo "rereview ship: detached HEAD - switch to a branch first."; exit 1; }

default="$(rr_config base_branch '')"
if [ -z "$default" ]; then
    default="$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)"; default="${default#origin/}"
fi
if [ -z "$default" ]; then
    for b in main master develop; do git rev-parse -q --verify "refs/heads/$b" >/dev/null && { default="$b"; break; }; done
fi

if [ "$branch" = "$default" ]; then
    echo "rereview ship: you are on the default branch '$default'. Create a feature branch first, e.g.: git switch -c feature/<name>"
    exit 1
fi
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    echo "rereview ship: uncommitted changes in tracked files - commit (through the gate) or stash them first."
    exit 1
fi

tree="$(git rev-parse HEAD^{tree})"
if rr_enabled && ! grep -q "$tree" "$RR_STATE/approved" 2>/dev/null; then
    echo "rereview ship: HEAD ($(git rev-parse --short HEAD)) was not committed through the review gate. Run the rereview:review skill and commit, then ship."
    exit 1
fi

remote="$(git config "branch.$branch.remote" 2>/dev/null)"; remote="${remote:-origin}"
if ! git remote get-url "$remote" >/dev/null 2>&1; then
    echo "rereview ship: no git remote '$remote' configured."
    exit 1
fi

ok=0
for i in 1 2 3 4; do
    if git push -u "$remote" "$branch" 2>"$RR_GITDIR/rereview-push.err"; then ok=1; break; fi
    grep -qiE 'rejected|denied|non-fast-forward|protected' "$RR_GITDIR/rereview-push.err" && break
    sleep $((i * 2))
done
if [ "$ok" -ne 1 ]; then
    echo "rereview ship: push failed:"; tail -n 5 "$RR_GITDIR/rereview-push.err" | sed 's/^/  /'
    exit 1
fi
echo "rereview ship: pushed $branch -> $remote"
[ "$mode" = "pr" ] || exit 0

# ---- PR body from the review log of this branch
since="$(git log -1 --format=%ct "$(git merge-base "$default" HEAD 2>/dev/null || echo HEAD)" 2>/dev/null)"
since="${since:-0}"
body="$RR_GITDIR/rereview-pr-body.md"
{
    echo "## Changes"
    git log --format='- %s' "$default..HEAD" 2>/dev/null | head -n 30
    echo
    echo "## Verification (rereview)"
    if [ -f "$RR_STATE/reviews.log" ]; then
        awk -F'\t' -v s="$since" '$1 >= s {
                n++; if ($4 == "PASS") p++; else if ($4 == "FAIL") f++; else if ($4 == "WAIVED") w++
                split($7, b, "="); blk += b[2]; split($8, o, "="); oth += o[2]; ag[$3]++
            }
            END {
                printf "- Fresh-context reviews: %d (%d pass, %d fail before fixes", n, p, f
                if (w) printf ", %d waived by the user", w
                printf ")\n- Findings raised and resolved before this PR: %d blocking, %d other\n", blk, oth
                printf "- Reviewers:"; for (k in ag) printf " %s x%d", k, ag[k]; printf "\n"
            }' "$RR_STATE/reviews.log"
        awk -F'\t' -v s="$since" '$1 >= s && $4 == "WAIVED" { print "- Waived: " $9 }' "$RR_STATE/reviews.log"
    fi
    rr_learned_catches_since "$since"
    tcmd="$(rr_test_command)"
    if [ -n "$tcmd" ] && [ -f "$RR_STATE/tests/$tree" ]; then
        echo "- Tests: \`$tcmd\` passed on this exact tree ($(cut -f4 "$RR_STATE/tests/$tree"))"
    elif [ -n "$tcmd" ]; then
        echo "- Tests: \`$tcmd\` passed on the reviewed tree"
    fi
} > "$body"

if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    existing="$(gh pr view "$branch" --json url -q .url 2>/dev/null)"
    if [ -n "$existing" ]; then
        echo "rereview ship: PR already open: $existing"
        exit 0
    fi
    title="$(git log -1 --format=%s)"
    # shellcheck disable=SC2086
    url="$(gh pr create --base "$default" --head "$branch" --title "$title" --body-file "$body" $draft 2>&1 | tail -n 1)"
    echo "rereview ship: $url"
else
    url="$(git remote get-url "$remote" | sed -e 's#^git@\([^:]*\):#https://\1/#' -e 's#\.git$##')"
    echo "rereview ship: gh CLI not available/authenticated. Open the PR here: $url/compare/$default...$branch?expand=1"
    echo "  body written to $body"
fi
