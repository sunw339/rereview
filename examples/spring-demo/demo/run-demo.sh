#!/usr/bin/env bash
# Offline demo of the rereview gate on the sample shop service (no model calls):
#   1. copy the sample into a throwaway git repo and commit it
#   2. apply a change that compiles and passes the tests but has real review issues
#   3. show what Claude sees when it tries to commit, and the packet a reviewer gets
#
# Live demo with Claude instead: open the printed repo in Claude Code with the
# plugin installed and say "commit the changes in the working tree".
set -e
HERE="$(cd "$(dirname "$0")" && pwd -P)"
SAMPLE="$(cd "$HERE/.." && pwd -P)"
PLUGIN="$(cd "$SAMPLE/../.." && pwd -P)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rereview-demo.XXXXXX")"

echo "== 1. sample repo: $WORK"
(cd "$SAMPLE" && tar -cf - --exclude=target --exclude=demo .) | (cd "$WORK" && tar -xf -)
cd "$WORK"
git init -q -b main
git -c user.email=demo@example.com -c user.name=demo add -A
git -c user.email=demo@example.com -c user.name=demo commit -qm "base: shop service"
mkdir -p .claude/rereview && cp "$PLUGIN/templates/rules.md" .claude/rereview/rules.md

echo "== 2. apply the change: 'recent 10 orders' API + 'cancel order' API"
git apply "$HERE/flawed-change.patch"
git diff --stat

echo
echo "== 3. Claude runs: git commit -m 'add recent orders and cancel'"
printf '{"cwd":"%s","tool_name":"Bash","tool_input":{"command":"git commit -am \\"add recent orders and cancel\\""}}' "$WORK" \
    | REREVIEW_TEST_COMMAND="${REREVIEW_TEST_COMMAND:-mvn -B -q test}" "$PLUGIN/scripts/commit-gate.sh" || true

echo
echo "== 4. /rereview:review packs the change for a fresh-context reviewer"
"$PLUGIN/scripts/prepare-review.sh" "고객의 최근 주문 10개 조회 API와 주문 취소 API 추가"
pkt="$(ls -t .git/rereview/packets/*/packet.md | head -n 1)"
echo
echo "== packet head ($pkt)"
sed -n '1,/^## Files in this packet/p' "$pkt"
