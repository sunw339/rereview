#!/usr/bin/env bash
# rereview test suite - plain bash, no framework.
# Runs every case twice: with jq, and with REREVIEW_NO_JQ=1 (bundled awk JSON reader).
# Usage: tests/run.sh [-v]
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
S="$ROOT/scripts"
VERBOSE=0; [ "${1:-}" = "-v" ] && VERBOSE=1
PASS=0; FAIL=0; FAILED=""

TMP_BASE="$(mktemp -d "${TMPDIR:-/tmp}/rereview-tests.XXXXXX")"
trap 'rm -rf "$TMP_BASE"' EXIT
export CLAUDE_PLUGIN_ROOT="$ROOT"
export CLAUDE_PLUGIN_DATA="$TMP_BASE/plugin-data"
export HOME="$TMP_BASE/home"; mkdir -p "$HOME"
export GIT_CONFIG_GLOBAL="$TMP_BASE/gitconfig"
git config --global user.email test@example.com
git config --global user.name test
git config --global init.defaultBranch main

ok()   { PASS=$((PASS + 1)); [ "$VERBOSE" -eq 1 ] && echo "  ok   $1"; return 0; }
bad()  { FAIL=$((FAIL + 1)); FAILED="$FAILED\n  [$MODE] $1"; echo "  FAIL [$MODE] $1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; return 0; }
expect_exit() { # name expected actual [output]
    if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected exit $2, got $3. ${4:-}"; fi
}
expect_has() { # name haystack needle
    case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "missing: $3 | got: $(printf '%s' "$2" | head -c 400)" ;; esac
}
expect_not() {
    case "$2" in *"$3"*) bad "$1" "unexpected: $3" ;; *) ok "$1" ;; esac
}

# json helper: build hook input safely with python if present, else jq
mkjson() {
    if command -v python3 >/dev/null 2>&1; then
        python3 -c 'import json,sys; print(json.dumps(json.loads(sys.argv[1])))' "$1"
    else
        printf '%s' "$1" | jq -c .
    fi
}

# hook RUNNER: run script with JSON on stdin; sets OUT (stdout+stderr) and RC
hook() { # script json
    OUT="$(printf '%s' "$2" | "$S/$1" 2>&1)"; RC=$?
}

new_repo() {
    R="$TMP_BASE/repo-$1-$MODE"
    rm -rf "$R"; mkdir -p "$R"; cd "$R" || exit 1
    git init -q
    mkdir -p src/main/java/com/acme/order src/main/java/com/acme/pay
    cat > pom.xml <<'EOF'
<project><parent><artifactId>spring-boot-starter-parent</artifactId></parent></project>
EOF
    cat > src/main/java/com/acme/order/OrderService.java <<'EOF'
package com.acme.order;

public class OrderService {
    public Order find(Long id) {
        return null;
    }

    private int helper(int x) {
        return x;
    }
}
EOF
    cat > src/main/java/com/acme/order/OrderFacade.java <<'EOF'
package com.acme.order;

public class OrderFacade {
    Object get(OrderService s) { return s.find(1L); }
}
EOF
    echo 'class PayService {}' > src/main/java/com/acme/pay/PayService.java
    echo '# readme' > README.md
    git add -A && git commit -qm base
}

run_suite() {
    echo "== mode: $MODE"

    # ------------------------------------------------------------ json reader
    j='{"session_id":"s","tool_input":{"command":"git commit -m \"fix: a \\ b\"\nnext\tline \u00e9 \ud83d\ude00 \u002f","nested":{"x":"y"}},"agent_type":"rereview:spring-reviewer","last_assistant_message":"","flag":true}'
    RR_INPUT="$j"; . "$S/lib/common.sh"; RR_INPUT="$j"
    v="$(rr_json command)"
    expected="$(printf 'git commit -m "fix: a \\ b"\nnext\tline \303\251 \360\237\230\200 /')"
    if [ "$v" = "$expected" ]; then ok "json: escapes, unicode, surrogates"; else bad "json: escapes" "got [$v]"; fi
    expect_has "json: nested key" "$(rr_json x)" "y"
    if [ -z "$(rr_json last_assistant_message)" ]; then ok "json: empty string"; else bad "json: empty string"; fi
    if [ -z "$(rr_json missing_key)" ]; then ok "json: missing key"; else bad "json: missing key"; fi
    if rr_json_true flag; then ok "json: boolean"; else bad "json: boolean"; fi
    j2='{"a":"value with \"command\":\"fake\" inside","command":"real"}'
    RR_INPUT="$j2"
    expect_has "json: key-looking text inside a string is ignored" "$(rr_json command)" "real"

    # ------------------------------------------------------------ commit gate
    new_repo gate
    hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":\"ls -la\"}}")"
    expect_exit "gate: non-commit command passes" 0 "$RC" "$OUT"
    hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":\"git commit -m x\"}}")"
    expect_exit "gate: clean tree commit passes" 0 "$RC" "$OUT"

    echo "change" >> README.md
    hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":\"git commit -am docs\"}}")"
    expect_exit "gate: docs-only change passes" 0 "$RC" "$OUT"
    git commit -qam docs

    sed -i.bak 's/return null;/return new Order();/' src/main/java/com/acme/order/OrderService.java && rm -f src/main/java/com/acme/order/OrderService.java.bak
    export REREVIEW_TEST_COMMAND='echo "Tests run: 1, Failures: 0"'
    for c in "git commit -m x" "git add -A && git commit -m 'x'" "cd $R && git commit -m x" "git -C $R commit --amend --no-edit" "FOO=1 git -c core.x=y commit" "bash -c \"git commit -m x\""; do
        hook commit-gate.sh "$(mkjson "{\"cwd\":\"/\",\"tool_input\":{\"command\":$(printf '%s' "$c" | python3 -c 'import json,sys;print(json.dumps(sys.stdin.read()))')}}")"
        if [ "$c" = "git commit -m x" ] || [ "$c" = "git add -A && git commit -m 'x'" ] || [ "$c" = "FOO=1 git -c core.x=y commit" ] || [ "$c" = "bash -c \"git commit -m x\"" ]; then
            # cwd "/" is not a repo: these resolve to "/" and pass; run again with cwd=repo
            hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":$(printf '%s' "$c" | python3 -c 'import json,sys;print(json.dumps(sys.stdin.read()))')}}")"
        fi
        expect_exit "gate: blocks [$c]" 2 "$RC" "$OUT"
    done
    expect_has "gate: names the file" "$OUT" "OrderService.java"
    expect_has "gate: mentions tests" "$OUT" "tests: not passed"
    expect_has "gate: next step" "$OUT" "rereview:review"
    for c in "git log --grep commit" "echo commit" "git commitx" "git status && echo 'git-commit'"; do
        hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":\"$c\"}}")"
        expect_exit "gate: ignores [$c]" 0 "$RC" "$OUT"
    done
    hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":\"echo pass > .git/rereview/tests/x\"}}")"
    expect_exit "gate: protects state dir" 2 "$RC"
    REREVIEW_ENABLED=false hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":\"git commit -m x\"}}")"
    expect_exit "gate: disabled by config" 0 "$RC"

    # ------------------------------------------------------------ prepare + verdict + tests -> allow
    out="$(cd "$R" && "$S/prepare-review.sh" --session sess1 "make find return an order")"
    expect_has "prepare: one packet" "$out" "1 packet(s)"
    expect_has "prepare: spring reviewer" "$out" "subagent_type=rereview:spring-reviewer"
    expect_has "prepare: lite route for tiny change" "$out" "model=haiku"
    pkt="$(printf '%s\n' "$out" | sed -n 's/.*packet=\([^ ]*packet.md\).*/\1/p' | head -n 1)"
    id="$(basename "$(dirname "$pkt")")"
    expect_has "prepare: packet has intent" "$(cat "$pkt")" "make find return an order"
    expect_has "prepare: packet has diff" "$(cat "$pkt")" "+        return new Order();"

    hook record-verdict.sh "$(mkjson "{\"cwd\":\"$R\",\"hook_event_name\":\"SubagentStop\",\"stop_hook_active\":false,\"agent_id\":\"a1\",\"agent_type\":\"rereview:spring-reviewer\",\"last_assistant_message\":\"I think it is fine.\"}")"
    expect_has "verdict: malformed reply asks for the block" "$OUT" '"decision":"block"'
    hook record-verdict.sh "$(mkjson "{\"cwd\":\"$R\",\"hook_event_name\":\"SubagentStop\",\"stop_hook_active\":true,\"agent_id\":\"a1\",\"agent_type\":\"rereview:spring-reviewer\",\"last_assistant_message\":\"still nothing\"}")"
    if [ -z "$OUT" ]; then ok "verdict: no loop when stop_hook_active"; else bad "verdict: loop guard" "$OUT"; fi
    hook record-verdict.sh "$(mkjson "{\"cwd\":\"$R\",\"hook_event_name\":\"SubagentStop\",\"agent_type\":\"Explore\",\"last_assistant_message\":\"x\"}")"
    if [ -z "$OUT" ]; then ok "verdict: ignores other agents"; else bad "verdict: other agents" "$OUT"; fi

    hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":\"git commit -m x\"}}")"
    expect_exit "gate: still blocked before verdict" 2 "$RC"
    hook record-verdict.sh "$(mkjson "{\"cwd\":\"$R\",\"hook_event_name\":\"SubagentStop\",\"stop_hook_active\":false,\"agent_id\":\"a2\",\"agent_type\":\"rereview:spring-reviewer\",\"last_assistant_message\":\"REREVIEW_PACKET: $id\nREREVIEW_VERDICT: FAIL\n- [MAJOR] \`src/main/java/com/acme/order/OrderService.java:5\` npe | x | y\"}")"
    hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":\"git commit -m x\"}}")"
    expect_has "gate: FAIL keeps file unreviewed" "$OUT" "not reviewed (1/1"
    out="$(cd "$R" && "$S/prepare-review.sh")"
    id2="$(printf '%s\n' "$out" | sed -n 's/.*packets\/\([^/]*\)\/packet.md.*/\1/p' | head -n 1)"
    expect_has "prepare: round 2 remembers intent" "$(cat "$R/.git/rereview/packets/$id2/packet.md")" "make find return an order"
    hook record-verdict.sh "$(mkjson "{\"cwd\":\"$R\",\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"SubagentHandback\",\"agent_id\":\"a3\",\"agent_type\":\"rereview:spring-reviewer\",\"tool_input\":{\"message\":\"REREVIEW_PACKET: $id2\nREREVIEW_VERDICT: PASS\"}}")"
    hook record-verdict.sh "$(mkjson "{\"cwd\":\"$R\",\"hook_event_name\":\"SubagentStop\",\"stop_hook_active\":false,\"agent_id\":\"a3\",\"agent_type\":\"rereview:spring-reviewer\",\"last_assistant_message\":\"done\"}")"
    if [ -z "$OUT" ]; then ok "verdict: handback then stop is quiet"; else bad "verdict: handback" "$OUT"; fi
    hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":\"git commit -m x\"}}")"
    expect_has "gate: reviewed but tests missing" "$OUT" "tests: not passed"
    expect_not "gate: no unreviewed after PASS" "$OUT" "not reviewed"
    out="$(cd "$R" && "$S/run-tests.sh")"; rc=$?
    expect_exit "tests: pass exit" 0 "$rc" "$out"
    expect_has "tests: summary only" "$out" "Tests run: 1, Failures: 0"
    hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":\"git commit -m x\"}}")"
    expect_exit "gate: allows after review + tests" 0 "$RC" "$OUT"
    echo "// later edit" >> src/main/java/com/acme/order/OrderService.java
    hook commit-gate.sh "$(mkjson "{\"cwd\":\"$R\",\"tool_input\":{\"command\":\"git commit -m x\"}}")"
    expect_exit "gate: any later edit re-blocks" 2 "$RC"
    out="$(cd "$R" && REREVIEW_TEST_COMMAND='echo "[ERROR] FooTest.bar:12 expected"; exit 1' "$S/run-tests.sh")"; rc=$?
    expect_exit "tests: fail exit" 1 "$rc"
    expect_has "tests: failure lines" "$out" "FooTest.bar:12"
    out="$(cd "$R" && "$S/status.sh")"
    expect_has "status: blocked" "$out" "BLOCKED"
    out="$(cd "$R" && "$S/waive.sh" generated code)"
    expect_has "waive: marks files" "$out" "1 file(s) marked reviewed"
    expect_has "waive: logged" "$(cat "$R/.git/rereview/reviews.log")" "WAIVED"
    unset REREVIEW_TEST_COMMAND

    # ------------------------------------------------------------ prepare: rules, hints, batching, routing
    new_repo prep
    mkdir -p .claude/rereview
    cat > .claude/rereview/rules.md <<'EOF'
# header ignored

## C1. Controllers use DTOs
applies: **/*Controller.java
severity: major
No entities in controllers.

## S1. Services are small
applies: **/*Service.java
Keep services small.

## G1. Global rule
Applies everywhere.
EOF
    printf 'no-now\t*.java\t-\tLocalDateTime\\.now\\(\\)\t-\tuse the Clock\n' > .claude/rereview/checks.tsv
    cat > src/main/java/com/acme/order/OrderService.java <<'EOF'
package com.acme.order;

public class OrderService {
    private final OrderRepository orderRepository;
    @Transactional
    private void helper() {}
    public Order find(Long id, boolean lock) {
        var now = LocalDateTime.now();
        for (Order o : orderRepository.findAll()) {
            customerRepository.findById(o.getCustomerId());
        }
        String password = "supersecret123";
        return null;
    }
}
EOF
    out="$(cd "$R" && "$S/prepare-review.sh")"
    pkt="$(printf '%s\n' "$out" | sed -n 's/.*packet=\([^ ]*packet.md\).*/\1/p' | head -n 1)"
    p="$(cat "$pkt")"
    expect_has "rules: service rule included" "$p" "S1. Services are small"
    expect_has "rules: global rule included" "$p" "G1. Global rule"
    expect_not "rules: controller rule filtered out" "$p" "C1. Controllers"
    expect_not "rules: header not sent" "$p" "header ignored"
    expect_has "hints: team check" "$p" "[no-now]"
    expect_has "hints: n+1" "$p" "[n-plus-one]"
    expect_has "hints: tx-private" "$p" "[tx-private]"
    expect_has "hints: secret" "$p" "[secret-literal]"
    expect_has "hints: findAll" "$p" "[find-all-unbounded]"
    expect_has "callers: signature change listed" "$p" "OrderFacade.java"
    expect_has "routing: risky -> main model" "$out" "model=sonnet"
    out="$(cd "$R" && "$S/prepare-review.sh" --deep)"
    expect_has "routing: --deep" "$out" "model=opus"
    for i in 1 2 3; do printf 'class Big%s {\n%s}\n' "$i" "$(for k in $(seq 1 30); do echo "  int f$k;"; done)" > "src/main/java/com/acme/pay/Big$i.java"; done
    out="$(cd "$R" && REREVIEW_BATCH_MAX_LINES=40 "$S/prepare-review.sh")"
    expect_has "batching: split into packets" "$out" "4 packet(s)"
    echo 'console.log("x")' > web.js
    out="$(cd "$R" && "$S/prepare-review.sh")"
    expect_has "routing: non-java -> code reviewer" "$out" "rereview:code-reviewer"
    hook capture-intent.sh "$(mkjson "{\"cwd\":\"$R\",\"session_id\":\"sx\",\"prompt\":\"/rereview:status\"}")"
    hook capture-intent.sh "$(mkjson "{\"cwd\":\"$R\",\"session_id\":\"sx\",\"prompt\":\"ok\"}")"
    hook capture-intent.sh "$(mkjson "{\"cwd\":\"$R\",\"session_id\":\"sx\",\"prompt\":\"고객의 최근 주문 10개를 보여주는 API를 추가해줘\"}")"
    if [ -z "$OUT" ]; then ok "intent: hook prints nothing"; else bad "intent: output" "$OUT"; fi
    expect_has "intent: stores real requests only" "$(cat "$R/.git/rereview/sessions/sx/prompts")" "최근 주문 10개"
    expect_not "intent: skips slash commands" "$(cat "$R/.git/rereview/sessions/sx/prompts")" "/rereview"
    rm -f "$R/.git/rereview/intent"
    out="$(cd "$R" && "$S/prepare-review.sh" --session sx)"
    pkt="$(printf '%s\n' "$out" | sed -n 's/.*packet=\([^ ]*packet.md\).*/\1/p' | head -n 1)"
    expect_has "intent: user words reach the packet" "$(cat "$pkt")" "최근 주문 10개"

    # ------------------------------------------------------------ edit guard
    new_repo guard
    F="$R/src/main/java/com/acme/order/OrderService.java"
    edit_json() { mkjson "{\"session_id\":\"$1\",\"cwd\":\"$R\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$2\",\"old_string\":\"$3\",\"new_string\":\"$4\"}}"; }
    hook edit-guard.sh "$(edit_json g "$F" "return null;" "return x;")"
    expect_exit "guard: blocks edit of unread file" 2 "$RC"
    hook track-context.sh "$(mkjson "{\"session_id\":\"g\",\"cwd\":\"$R\",\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$F\"}}")"
    hook edit-guard.sh "$(edit_json g "$F" "return null;" "return x;")"
    expect_exit "guard: allows body edit after read" 0 "$RC" "$OUT"
    hook edit-guard.sh "$(edit_json g "$F" "    public Order find(Long id) {" "    public Order find(Long id, int v) {")"
    expect_exit "guard: blocks signature change with callers" 2 "$RC"
    expect_has "guard: lists the callers" "$OUT" "OrderFacade.java"
    hook edit-guard.sh "$(edit_json g "$F" "    public Order find(Long id) {" "    public Order find(Long id, int v) {")"
    expect_exit "guard: retry after seeing callers passes" 0 "$RC" "$OUT"
    hook edit-guard.sh "$(edit_json g "$F" "    private int helper(int x) {" "    private int helper(long x) {")"
    expect_exit "guard: private signature change passes" 0 "$RC" "$OUT"
    hook edit-guard.sh "$(edit_json g2 "$F" "x" "y")"
    expect_exit "guard: per-session read state" 2 "$RC"
    hook track-context.sh "$(mkjson "{\"session_id\":\"g3\",\"cwd\":\"$R\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"sed -n '1,20p' src/main/java/com/acme/order/OrderService.java\"}}")"
    hook edit-guard.sh "$(edit_json g3 "$F" "return null;" "return y;")"
    expect_exit "guard: reading via Bash counts" 0 "$RC" "$OUT"
    NEW="$R/src/main/java/com/acme/pay/Refund.java"
    hook edit-guard.sh "$(mkjson "{\"session_id\":\"g\",\"cwd\":\"$R\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$NEW\",\"content\":\"class Refund {}\"}}")"
    expect_exit "guard: new file in unexplored dir blocked" 2 "$RC"
    expect_has "guard: lists neighbours" "$OUT" "PayService.java"
    hook edit-guard.sh "$(mkjson "{\"session_id\":\"g\",\"cwd\":\"$R\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$NEW\",\"content\":\"class Refund {}\"}}")"
    expect_exit "guard: new file retry passes" 0 "$RC" "$OUT"
    hook track-context.sh "$(mkjson "{\"session_id\":\"g4\",\"cwd\":\"$R\",\"tool_name\":\"Grep\",\"tool_input\":{\"pattern\":\"PayService\",\"path\":\"$R/src\"}}")"
    hook edit-guard.sh "$(mkjson "{\"session_id\":\"g4\",\"cwd\":\"$R\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$R/src/main/java/com/acme/pay/Charge.java\",\"content\":\"class Charge {}\"}}")"
    expect_exit "guard: Grep over the tree counts as exploring" 0 "$RC" "$OUT"
    hook edit-guard.sh "$(mkjson "{\"session_id\":\"g\",\"cwd\":\"$R\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$R/.git/rereview/tests/x\",\"content\":\"x\"}}")"
    expect_exit "guard: .git is off limits" 2 "$RC"
    hook edit-guard.sh "$(mkjson "{\"session_id\":\"g\",\"cwd\":\"$R\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$R/NOTES.md\",\"content\":\"x\"}}")"
    expect_exit "guard: non-code files pass" 0 "$RC"
    REREVIEW_GUARD=off hook edit-guard.sh "$(edit_json g9 "$F" "x" "y")"
    expect_exit "guard: can be turned off" 0 "$RC"
    # ---- shell writes (bash-write-guard)
    bw() { mkjson "{\"session_id\":\"$1\",\"cwd\":\"$R\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":$(printf '%s' "$2" | python3 -c 'import json,sys;print(json.dumps(sys.stdin.read()))')}}"; }
    for c in "echo x > src/main/java/com/acme/order/OrderService.java" \
             "sed -i 's/a/b/' src/main/java/com/acme/order/OrderService.java" \
             "printf x | tee -a src/main/java/com/acme/order/OrderService.java" \
             "cp /tmp/x.java src/main/java/com/acme/order/OrderService.java" \
             "python3 - <<'EOF'
b='src/main/java/com/acme/'
open(b+'order/OrderService.java','w').write('x')
EOF"; do
        hook bash-write-guard.sh "$(bw bw1 "$c")"
        expect_exit "shell-guard: blocks unread write [$(printf '%s' "$c" | head -n 1 | cut -c1-40)]" 2 "$RC" "$OUT"
    done
    for c in "ls src > /dev/null 2>&1" "git diff > /tmp/x.patch" "echo hi" "cat src/main/java/com/acme/order/OrderService.java | grep find" "echo x > NOTES.md" "mvn -q test > /tmp/log 2>&1"; do
        hook bash-write-guard.sh "$(bw bw1 "$c")"
        expect_exit "shell-guard: allows [$c]" 0 "$RC" "$OUT"
    done
    hook track-context.sh "$(bw bw2 "cat src/main/java/com/acme/order/OrderService.java")"
    hook bash-write-guard.sh "$(bw bw2 "sed -i 's/a/b/' src/main/java/com/acme/order/OrderService.java")"
    expect_exit "shell-guard: allows write after reading" 0 "$RC" "$OUT"

    W='{"session_id":"g","cwd":"'"$R"'","tool_name":"Write","tool_input":{"file_path":"'"$F"'","content":"package com.acme.order;\npublic class OrderService {\n    public Order find(String id) { return null; }\n}\n"}}'
    rm -f "$R/.git/rereview/sessions/g/ctx"; hook track-context.sh "$(mkjson "{\"session_id\":\"g\",\"cwd\":\"$R\",\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$F\"}}")"
    hook edit-guard.sh "$W"
    expect_exit "guard: full-file Write that changes a used signature" 2 "$RC"
}

# ------------------------------------------------------------ static checks (once)
static_checks() {
    echo "== static"
    a="$(sed -n '/<!-- shared:begin -->/,/<!-- shared:end -->/p' "$ROOT/agents/spring-reviewer.md")"
    b="$(sed -n '/<!-- shared:begin -->/,/<!-- shared:end -->/p' "$ROOT/agents/code-reviewer.md")"
    if [ -n "$a" ] && [ "$a" = "$b" ]; then ok "agents: shared prompt identical"; else bad "agents: shared prompt drifted"; fi
    if command -v jq >/dev/null; then
        jq -e . "$ROOT/hooks/hooks.json" >/dev/null && ok "hooks.json parses" || bad "hooks.json parses"
    fi
    for f in "$S"/*.sh "$S"/lib/*.sh; do
        bash -n "$f" 2>/dev/null && ok "syntax $(basename "$f")" || bad "syntax $(basename "$f")"
        [ -x "$f" ] || case "$f" in */lib/*) ;; *) bad "executable $(basename "$f")" ;; esac
    done
    if grep -nE 'declare -A|mapfile|readarray|\$\{[a-zA-Z_]+(,,|\^\^)|&>>' "$S"/*.sh "$S"/lib/*.sh; then
        bad "bash 3.2 compatibility (see lines above)"
    else ok "no bash4-only syntax"; fi
    if grep -nE '\{[0-9]+(,[0-9]*)?\}' "$S/lib/hints.tsv" | grep -v '^[0-9]*:#'; then bad "hints: no regex intervals"; else ok "hints: no regex intervals"; fi
    out="$(printf '%s\n' '    public Order find(Long id) {' '    repo.save(x);' '    private void h() {}' 'def run(self):' 'func (s *S) Do() error {' 'export function go(a) {' | LC_ALL=C awk -f "$S/lib/decls.awk" | cut -f1 | paste -sd, -)"
    if [ "$out" = "find,run,Do,go" ]; then ok "decls: extraction"; else bad "decls: extraction" "$out"; fi
}

static_checks
if command -v jq >/dev/null 2>&1; then MODE=jq; unset REREVIEW_NO_JQ; run_suite; fi
MODE=awk; export REREVIEW_NO_JQ=1; run_suite

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ] || { printf "failures:$FAILED\n"; exit 1; }
