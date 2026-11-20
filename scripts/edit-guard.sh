#!/usr/bin/env bash
# PreToolUse hook on Edit|Write|MultiEdit|NotebookEdit.
# Blocks code edits made without looking at the related code first:
#   1. editing an existing code file that was never read in this session
#   2. changing/removing a non-private signature whose name is used in other files,
#      without having searched for it (the block message lists those files, so
#      a retry after reading them goes through - no extra search call needed)
#   3. creating a new code file in a directory never looked at (the block
#      message lists the neighbours, then the retry goes through)
# Exit 0 = allow silently. Exit 2 = block with a short reason for Claude.

. "$(dirname "$0")/lib/common.sh"
rr_read_input

tool="$(rr_json tool_name)"
cwd="$(rr_json cwd)"; [ -n "$cwd" ] || cwd="$PWD"
file="$(rr_json file_path)"
[ -n "$file" ] || file="$(rr_json notebook_path)"
[ -n "$file" ] || exit 0
abs="$(rr_abspath "$file" "$cwd")"

block() { printf 'rereview edit-guard: %s\n' "$1" >&2; exit 2; }

case "$abs" in
    */.git/*) block "files inside .git (including the review gate state) are not edited by Claude." ;;
esac
if rr_protected_path "$abs"; then
    rr_ask "rereview: this edit changes the review gate's configuration or rules (${abs#"$HOME"/}). Approve only if you asked for it."
    exit 0
fi

dir="$(dirname "$abs")"
rr_cd_repo "$(rr_existing_dir "$dir")" || exit 0
rr_enabled || exit 0
case "$(rr_config guard on)" in off|false|0|no) exit 0 ;; esac
rr_is_code_file "$abs" || exit 0
rel="${abs#"$RR_REPO"/}"
rr_is_skipped "$rel" && exit 0

sd="$(rr_session_dir "$(rr_json session_id)")"
ctx="$sd/ctx"
mkdir -p "$sd" 2>/dev/null
touch "$ctx" 2>/dev/null

seen_file() { grep -Fxq "R	$1" "$ctx" 2>/dev/null; }

# Has DIR been explored: listed/searched at or above it, or a file read in it?
seen_dir() {
    local d="$1"
    awk -F'\t' -v d="$d" '
        $1 == "D" && (d == $2 || index(d "/", $2 "/") == 1) { found = 1; exit }
        $1 == "R" { p = $2; sub(/\/[^\/]*$/, "", p); if (p == d) { found = 1; exit } }
        END { exit !found }' "$ctx" 2>/dev/null
}

if [ -f "$abs" ]; then
    # ---- rule 1: read before edit
    if ! seen_file "$abs"; then
        block "read $rel before editing it (no edits to code you have not looked at)."
    fi

    # ---- rule 2: signature changes need a look at the callers
    case "$(rr_config guard_signature on)" in off|false|0|no) exit 0 ;; esac
    tmp="$(mktemp "${TMPDIR:-/tmp}/rereview-guard.XXXXXX")" || exit 0
    trap 'rm -f "$tmp" "$tmp".*' EXIT
    case "$tool" in
        Edit)
            rr_json old_string > "$tmp.old"
            rr_json new_string > "$tmp.new"
            ;;
        MultiEdit)
            if rr_have_jq; then
                printf '%s' "$RR_INPUT" | jq -r '.tool_input.edits[]?.old_string' > "$tmp.old"
                printf '%s' "$RR_INPUT" | jq -r '.tool_input.edits[]?.new_string' > "$tmp.new"
            else
                rr_json old_string > "$tmp.old"; rr_json new_string > "$tmp.new"
            fi
            ;;
        Write)
            cp "$abs" "$tmp.old"
            rr_json content > "$tmp.new"
            ;;
        *) exit 0 ;;
    esac
    LC_ALL=C awk -f "$RR_LIB_DIR/decls.awk" "$tmp.old" | sort -u > "$tmp.d_old"
    LC_ALL=C awk -f "$RR_LIB_DIR/decls.awk" "$tmp.new" | sort -u > "$tmp.d_new"
    # names whose declaration line disappeared (changed signature, rename, removal)
    changed="$(comm -23 "$tmp.d_old" "$tmp.d_new" | cut -f1 | sort -u)"
    [ -n "$changed" ] || exit 0

    msg=""
    for name in $changed; do
        # Already searched for this name in the session?
        if awk -F'\t' -v n="$name" '
            BEGIN { gsub(/\$/, "[$]", n); re = "(^|[^A-Za-z0-9_$])" n "([^A-Za-z0-9_$]|$)" }
            $1 == "S" && $2 ~ re { f = 1; exit } END { exit !f }' "$ctx"; then
            continue
        fi
        users="$(git grep --untracked -l -w -F -e "$name" -- . 2>/dev/null | grep -v -x -F "$rel" | head -n 12)"
        [ -n "$users" ] || continue
        count="$(git grep --untracked -l -w -F -e "$name" -- . 2>/dev/null | grep -v -x -F "$rel" | grep -c .)"
        msg="$msg\`$name\` is referenced in $count other file(s): $(printf '%s\n' "$users" | rr_join_limit 8). "
        # The list is now in Claude's context: count it as searched so a retry passes.
        printf 'S\t%s\n' "$name" >> "$ctx"
    done
    [ -z "$msg" ] || block "this edit changes a signature used elsewhere. ${msg}Check those call sites (read the relevant ones) and update them in the same change, then retry."
    exit 0
fi

# ---- rule 3: new file - look at the neighbourhood first
case "$(rr_config guard_new_file on)" in off|false|0|no) exit 0 ;; esac
probe="$dir"
[ -d "$probe" ] || probe="$(rr_existing_dir "$dir")"
seen_dir "$probe" && exit 0

neighbours="$(ls -1 "$probe" 2>/dev/null | head -n 15)"
if [ -z "$neighbours" ]; then
    exit 0   # empty directory: nothing to look at
fi
printf 'D\t%s\n' "$probe" >> "$ctx"
block "before creating $rel, look at the existing code next to it (${probe#"$RR_REPO"/}/: $(printf '%s\n' "$neighbours" | rr_join_limit 15)). Read the closest sibling to follow its conventions and make sure this is not a duplicate, then retry."
