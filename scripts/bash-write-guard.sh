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
    *">"*|*"tee "*|*"sed "*|*"perl "*|*"cp "*|*"mv "*|*"install "*|*"open("*|*"write_text"*|*"writeFile"*|*"File.write"*|*"write_bytes"*) ;;
    *) exit 0 ;;
esac

cwd="$(rr_json cwd)"; [ -n "$cwd" ] || cwd="$PWD"
in_repo=0
rr_cd_repo "$cwd" && in_repo=1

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

# Inline scripts that WRITE files (python open(..., "w"), write_text, fs.writeFile...):
# every quoted path with an extension is a candidate. Read-only open()/sed -n are not.
if printf '%s' "$cmd" | grep -Eq "open\([^)]*,[[:space:]]*(mode[[:space:]]*=[[:space:]]*)?[\"'][rbt]*[wax+]|write_text|writeFile|File\.write|\.write_bytes"; then
    targets="$targets
$(printf '%s' "$cmd" | grep -oE "[\"'][A-Za-z0-9_./-]+\.[A-Za-z]{1,6}[\"']" | tr -d "\"'")"
fi

[ -n "$targets" ] || exit 0

protected=""
unread=""
ls_files=""
while IFS= read -r t; do
    [ -n "$t" ] || continue
    case "$t" in -*|*'$'*|*'*'*) continue ;; esac
    abs="$(rr_abspath "$t" "$cwd")"
    if rr_protected_path "$abs"; then protected="$protected ${abs#"$HOME"/}"; continue; fi
    [ "$in_repo" -eq 1 ] || continue
    rr_is_code_file "$abs" || continue          # cheap check first: no git calls for logs, /tmp files...
    if [ ! -f "$abs" ]; then
        # partial path built by a script (base + "order/X.java"): resolve against tracked files
        [ -n "$ls_files" ] || ls_files="$(git ls-files)"
        m="$(printf '%s\n' "$ls_files" | grep -E "(^|/)$(printf '%s' "$t" | sed 's/[.[\*^$/]/\\&/g')$" | head -n 2)"
        [ "$(printf '%s\n' "$m" | grep -c .)" -eq 1 ] || continue
        abs="$RR_REPO/$m"
    fi
    case "$abs" in "$RR_REPO"/*) ;; *) continue ;; esac
    case "$abs" in */.git/*) continue ;; esac   # commit-gate.sh guards gate state
    rel="${abs#"$RR_REPO"/}"
    rr_is_skipped "$rel" && continue
    grep -Fxq "R	$abs" "$ctx" 2>/dev/null && continue
    case " $unread " in *" $rel "*) ;; *) unread="$unread $rel" ;; esac
done <<EOF
$targets
EOF

if [ -n "$unread" ] && [ "$in_repo" -eq 1 ] && rr_enabled; then
    case "$(rr_config guard on)" in off|false|0|no) unread="" ;; esac
fi
if [ -z "$unread" ]; then
    if [ -n "$protected" ]; then
        rr_ask "rereview: this command changes the review gate's configuration or rules:$protected. Approve only if you asked for it."
    fi
    exit 0
fi
echo "rereview edit-guard: this command rewrites code you have not read in this session:$unread. Read those files first, then retry (prefer the Edit tool for code changes)." >&2
exit 2
