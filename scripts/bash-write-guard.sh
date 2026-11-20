#!/usr/bin/env bash
# PreToolUse(Bash): the edit guard for files written through the shell
# (redirections, tee, sed -i, perl -i, cp/mv, inline python/node/ruby scripts).
# Same rule as edit-guard.sh rule 1: an existing code file must have been read
# in this session before it is rewritten. Exit 0 = allow, exit 2 = block.

. "$(dirname "$0")/lib/common.sh"
rr_read_input

cmd="$(rr_json command)"
[ -n "$cmd" ] || exit 0
# cheap pre-filter: only commands that can write files
case "$cmd" in
    *">"*|*"tee "*|*"sed "*|*"perl "*|*"cp "*|*"mv "*|*"install "*|*"open("*|*"write_text"*|*"writeFile"*|*"File.write"*) ;;
    *) exit 0 ;;
esac

cwd="$(rr_json cwd)"; [ -n "$cwd" ] || cwd="$PWD"
rr_cd_repo "$cwd" || exit 0
rr_enabled || exit 0
case "$(rr_config guard on)" in off|false|0|no) exit 0 ;; esac

ctx="$(rr_session_dir "$(rr_json session_id)")/ctx"

# Candidate write targets, one per line.
targets="$(printf '%s\n' "$cmd" | LC_ALL=C awk '
    function clean(t) { gsub(/^[\047"(]+|[\047");,]+$/, "", t); return t }
    {
        line = $0
        # redirections: > file, >> file (not 2>&1, not /dev/null)
        while (match(line, /(^|[^0-9&<>])>>?[ \t]*[^ \t;&|<>()]+/)) {
            t = substr(line, RSTART, RLENGTH); sub(/^[^>]*>>?[ \t]*/, "", t)
            t = clean(t); if (t !~ /^(&|\/dev\/)/) print t
            line = substr(line, RSTART + RLENGTH)
        }
        n = split($0, w, /[ \t]+/)
        seg = ""
        for (i = 1; i <= n; i++) {
            x = w[i]
            if (x ~ /^(;|&&|\|\||\|)$/) { seg = ""; last = ""; continue }
            if (seg == "" ) {
                if (x == "tee") seg = "tee"
                else if (x == "sed" || x == "perl") seg = "maybe-inplace"
                else if (x == "cp" || x == "mv" || x == "install") seg = "copy"
                else if (x !~ /=/) seg = "other"
                continue
            }
            if (seg == "tee" && x !~ /^-/) print clean(x)
            if (seg == "maybe-inplace" && x ~ /^-[a-z]*i/) seg = "inplace"
            else if (seg == "inplace" && x !~ /^-/) print clean(x)
            if (seg == "copy" && x !~ /^-/) last = clean(x)
            if (seg == "copy" && (i == n || w[i + 1] ~ /^(;|&&|\|\||\|)$/) && last != "") print last
        }
    }')"

# Inline scripts that write files: every quoted path with a code extension is a candidate.
case "$cmd" in
    *"open("*|*"write_text"*|*"writeFile"*|*"File.write"*|*"sed "*)
        targets="$targets
$(printf '%s' "$cmd" | grep -oE "[\"'][A-Za-z0-9_./-]+\.[A-Za-z]{1,6}[\"']" | tr -d "\"'")"
        ;;
esac

[ -n "$targets" ] || exit 0

unread=""
while IFS= read -r t; do
    [ -n "$t" ] || continue
    case "$t" in -*|*'$'*|*'*'*) continue ;; esac
    abs="$(rr_abspath "$t" "$cwd")"
    if [ ! -f "$abs" ]; then
        # partial path built by a script (base + "order/X.java"): resolve against tracked files
        m="$(git ls-files | grep -E "(^|/)$(printf '%s' "$t" | sed 's/[.[\*^$/]/\\&/g')$" | head -n 2)"
        [ "$(printf '%s\n' "$m" | grep -c .)" -eq 1 ] || continue
        abs="$RR_REPO/$m"
    fi
    case "$abs" in "$RR_REPO"/*) ;; *) continue ;; esac
    case "$abs" in */.git/*) continue ;; esac   # commit-gate.sh guards gate state
    rr_is_code_file "$abs" || continue
    rel="${abs#"$RR_REPO"/}"
    rr_is_skipped "$rel" && continue
    grep -Fxq "R	$abs" "$ctx" 2>/dev/null && continue
    case " $unread " in *" $rel "*) ;; *) unread="$unread $rel" ;; esac
done <<EOF
$targets
EOF

[ -n "$unread" ] || exit 0
echo "rereview edit-guard: this command rewrites code you have not read in this session:$unread. Read those files first, then retry (prefer the Edit tool for code changes)." >&2
exit 2
