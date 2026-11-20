#!/usr/bin/env bash
# Build review packets for the files that are not yet reviewed for their current
# content. Everything here is deterministic bash (zero model tokens):
#   change set -> cache filter -> profile/agent routing -> static hints ->
#   filtered team rules -> related-file map -> trimmed diff -> model routing.
# The reviewer subagent gets only a packet path; the main conversation gets a
# few summary lines.
#
# Usage: prepare-review.sh [--base REF] [--deep] [--all] [--session ID]
#        [--note TEXT | --note-stdin] [--intent TEXT | --intent-stdin] [free text = intent]
# Free text from users or review comments should come through --*-stdin (quoted heredoc).

. "$(dirname "$0")/lib/common.sh"

base_ref=""; deep=0; all=0; note=""; intent=""; session=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) session="$2"; shift 2 ;;
        --base) base_ref="$2"; shift 2 ;;
        --base=*) base_ref="${1#--base=}"; shift ;;
        --deep) deep=1; shift ;;
        --all) all=1; shift ;;
        --note) note="$note$2 "; shift 2 ;;
        --note=*) note="$note${1#--note=} "; shift ;;
        --intent) intent="$intent$2 "; shift 2 ;;
        --intent=*) intent="$intent${1#--intent=} "; shift ;;
        --intent-stdin) intent="$intent$(cat) "; shift ;;
        --note-stdin) note="$note$(cat) "; shift ;;
        *) intent="$intent$1 "; shift ;;
    esac
done
intent="${intent% }"; note="${note% }"

if ! rr_cd_repo "$PWD"; then
    echo "rereview: not inside a git repository - nothing to review."
    exit 0
fi
if ! rr_enabled; then
    echo "rereview: disabled for this repository (enabled=false)."
    exit 0
fi

base="${base_ref:-$(rr_head_or_empty)}"
if ! git rev-parse -q --verify "$base^{tree}" >/dev/null 2>&1; then
    echo "rereview: unknown base '$base'."
    exit 0
fi

# Intent: explicit text > the user's own recent requests in this session (captured
# by capture-intent.sh) > this session's earlier rounds. Without a session id, a
# previous intent is reused only on the same branch within 2 hours - never a stale
# request from another task.
case "$session" in '${'*|'') session="" ;; esac
sdir=""; [ -n "$session" ] && sdir="$(rr_session_dir "$session")"
branch_now="$(git symbolic-ref --short -q HEAD 2>/dev/null || echo detached)"
if [ -z "$intent" ] && [ -n "$sdir" ] && [ -s "$sdir/prompts" ]; then
    intent="Recent user requests in this session, oldest first (the last one is usually the task):
$(tail -n 3 "$sdir/prompts" | sed 's/^/- /')"
fi
if [ -n "$intent" ]; then
    if [ -n "$sdir" ]; then mkdir -p "$sdir"; printf '%s\n' "$intent" > "$sdir/intent"; fi
    printf '%s\t%s\n%s\n' "$(rr_now)" "$branch_now" "$intent" > "$RR_STATE/intent"
elif [ -n "$sdir" ]; then
    [ -f "$sdir/intent" ] && intent="$(cat "$sdir/intent")"
elif [ -f "$RR_STATE/intent" ]; then
    IFS=$'\t' read -r its ibranch < "$RR_STATE/intent"
    case "$its" in *[!0-9]*|"") its=0 ;; esac
    if [ "$ibranch" = "$branch_now" ] && [ $(( $(rr_now) - its )) -le 7200 ]; then
        intent="$(tail -n +2 "$RR_STATE/intent")"
    fi
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/rereview-prep.XXXXXX")" || exit 0
trap 'rm -rf "$work"' EXIT

rr_collect_changes "$base" > "$work/changes"
total_changed="$(rr_changed_files "$base" | awk -F'\t' 'NF >= 2 && !seen[$2]++' | grep -c .)"
n_reviewable="$(grep -c . "$work/changes")"
if [ "$all" -eq 1 ]; then
    awk -F'\t' '{ print $1 "\t" $2 "\t" $3 }' "$work/changes" > "$work/todo"
else
    awk -F'\t' '$4 == 0 { print $1 "\t" $2 "\t" $3 }' "$work/changes" > "$work/todo"
fi
awk -F'\t' '$4 == 1 { print $2 }' "$work/changes" > "$work/cached"
n_todo="$(grep -c . "$work/todo")"
n_cached="$(grep -c . "$work/cached")"
n_skipped=$((total_changed - n_reviewable))

test_cmd="$(rr_test_command)"
tests_line() {
    if [ "$(rr_config test_command '')" = "none" ]; then
        echo "tests: disabled (test_command=none)"
    elif [ -z "$test_cmd" ]; then
        echo "tests: no test command detected (set test_command in .claude/rereview/config, or test_command=none)"
    elif ! rr_tests_required; then
        echo "tests: not required (require_tests=false)"
    elif rr_tests_passed_for "$(rr_fingerprint)"; then
        echo "tests: passed on the current working tree"
    else
        echo "tests: required - run \"$RR_ROOT/scripts/run-tests.sh\" ($test_cmd)"
    fi
}

if [ "$n_todo" -eq 0 ]; then
    echo "rereview: nothing to review - $n_cached file(s) already reviewed for their current content, $n_skipped skipped (docs/binary/lockfiles)."
    tests_line
    echo "after_pass: $(rr_config after_pass ask)"
    exit 0
fi

profile="$(rr_project_profile)"
ctx_lines="$(rr_config context_lines 6)"
max_file_lines="$(rr_config max_file_diff_lines 400)"
batch_max="$(rr_config batch_max_lines 600)"
batch_files="$(rr_config batch_max_files 6)"
lite_max="$(rr_config lite_max_lines 80)"
lite_model="$(rr_config lite_model haiku)"
main_model="$(rr_config main_model sonnet)"
deep_model="$(rr_config deep_model opus)"
deep_mode="$(rr_config deep_review off)"
deep_min="$(rr_config deep_min_lines 600)"
lang="$(rr_config report_language en)"
block_on="$(rr_config block_on BLOCKER,MAJOR)"

# Hint rules: built-in + team checks.
cat "$RR_LIB_DIR/hints.tsv" "$RR_REPO/.claude/rereview/checks.tsv" "$RR_REPO/.claude/rereview/checks.local.tsv" 2>/dev/null | grep -v '^#' | grep . > "$work/hintrules"

# JPA entity names (for the entity-exposed hint), only for Spring projects.
entities=""
if [ "$profile" = "spring" ]; then
    entities="$(git grep --untracked -l -E '^[[:space:]]*@Entity([^A-Za-z]|$)' -- '*.java' '*.kt' 2>/dev/null \
        | sed 's#.*/##; s#\.[a-z]*$##' | sort -u | head -n 200 | paste -sd'|' -)"
fi

risk_re='@Transactional|@Entity|@Query|@Lock|@Version|@PreAuthorize|@Secured|SecurityFilterChain|WebSecurity|PasswordEncoder|[Ss]ynchronized|[Ll]ock\(|[Cc]oncurren|[Tt]hread|[Ss]ecurity|[Aa]uth|[Pp]assword|[Tt]oken|[Cc]rypt|[Pp]ermission|[Pp]ayment|[Bb]illing|[Mm]igration|ALTER TABLE|CREATE TABLE|DROP |DELETE FROM|UPDATE [A-Za-z_]+ SET'

# ------------------------------------------------------------------ per file analysis
# fileinfo: agent \t status \t path \t key \t added \t removed \t risky
: > "$work/fileinfo"
: > "$work/hints"
while IFS=$'\t' read -r st path key <&3; do
    [ -n "$path" ] || continue
    if [ "$st" = "D" ]; then
        removed="$(git show "$base:$path" 2>/dev/null | grep -c '')"
        added=0
        : > "$work/lines"
    elif git cat-file -e "$base:$path" 2>/dev/null; then
        set -- $(git diff --numstat "$base" -- "$path" 2>/dev/null | awk '{ print $1, $2; exit }')
        added="${1:-0}"; removed="${2:-0}"
        git diff -U3 --no-color "$base" -- "$path" 2>/dev/null | awk '
            /^@@/ { match($0, /\+[0-9]+/); nl = substr($0, RSTART + 1, RLENGTH - 1) + 0; inh = 1; next }
            !inh { next }
            /^\+/ { print "+\t" nl "\t" substr($0, 2); nl++; next }
            /^ / { print " \t" nl "\t" substr($0, 2); nl++; next }' > "$work/lines"
    else
        added="$(grep -c '' "$path" 2>/dev/null)"; removed=0
        awk '{ print "+\t" NR "\t" $0 }' "$path" > "$work/lines"
    fi

    # agent routing
    agent="rereview:code-reviewer"
    if [ "$profile" = "spring" ]; then
        case "$path" in
            *.java|*.kt|*.kts|*.groovy|*.sql|*/resources/*.yml|*/resources/*.yaml|*/resources/*.properties|*/resources/*.xml|pom.xml|build.gradle|build.gradle.kts)
                agent="rereview:spring-reviewer" ;;
        esac
    fi

    # risk: sensitive path or sensitive content in the changed lines
    risky=0
    if printf '%s' "$path" | grep -Eiq 'secur|auth|login|password|token|crypt|permission|payment|billing|migration|schema'; then
        risky=1
    elif grep -E "^\+" "$work/lines" | grep -Eq "$risk_re"; then
        risky=1
    elif [ "$st" = "D" ]; then
        risky=1
    fi

    # applicable hint rules for this file
    : > "$work/rules_for_file"
    while IFS=$'\t' read -r hid hglobs hflags hre hunless hmsg; do
        [ -n "$hid" ] || continue
        rest="$hglobs,"
        while [ -n "$rest" ]; do
            g="${rest%%,*}"; rest="${rest#*,}"
            g="${g#"${g%%[![:space:]]*}"}"; g="${g%"${g##*[![:space:]]}"}"   # trim "*.kt, *.java"
            [ -n "$g" ] || continue
            if [ "$g" = "*" ] || rr_glob_match "$path" "$g"; then
                case "$hunless" in
                    *_test*) rr_glob_match "$path" "*_test.go" && break ;;
                esac
                printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$hid" "$hglobs" "$hflags" "$hre" "$hunless" "$hmsg" >> "$work/rules_for_file"
                break
            fi
        done
    done < "$work/hintrules"
    controller=0
    case "$path" in *Controller.java|*Controller.kt|*Resource.java|*Api.java) controller=1 ;; esac
    if [ -s "$work/lines" ]; then
        LC_ALL=C awk -v path="$path" -v rules="$work/rules_for_file" -v entities="$entities" \
            -v controller="$controller" -v max=8 -f "$RR_LIB_DIR/hints.awk" "$work/lines" >> "$work/hints"
    fi

    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$agent" "$st" "$path" "$key" "$added" "$removed" "$risky" >> "$work/fileinfo"
done 3< "$work/todo"

# ------------------------------------------------------------------ batching
# Group by agent, then cut into packets of at most batch_max changed lines or
# batch_max_files files. Packets are reviewed by parallel subagents (wall-clock time),
# and each reviewer's context stays small (agent turns re-send the whole context, so
# several small packets cost little more than one big one). Files are sorted by
# path, so a package stays together.
sort -t$'\t' -k1,1 -k3,3 "$work/fileinfo" | awk -F'\t' -v max="$batch_max" -v maxf="$batch_files" '
    {
        lines = $5 + $6
        if ($1 != agent || (cur > 0 && (cur + lines > max || nf >= maxf))) { p++; cur = 0; nf = 0; agent = $1 }
        cur += lines; nf++
        print p "\t" $0
    }' > "$work/batches"
n_packets="$(cut -f1 "$work/batches" | sort -u | grep -c .)"

# ------------------------------------------------------------------ helpers

# Team rules: sections ("## ...") from user, team and local rule files, kept only
# when their "applies:" globs match a file in the packet (no applies = always).
filter_rules() {
    local files="$1" f label
    for f in "$HOME/.claude/rereview/rules.md" "$RR_REPO/.claude/rereview/rules.md" "$RR_REPO/.claude/rereview/rules.local.md"; do
        [ -f "$f" ] || continue
        case "$f" in "$HOME"/*) label="personal, all repos" ;; *.local.md) label="personal" ;; *) label="team" ;; esac
        # one line per section: applies \037 text (newlines encoded as \035).
        # Text outside "## " sections (a plain list, ### headings...) is one global
        # section, so no rule is silently dropped; <!-- --> comments are notes, not rules.
        awk -v label="$label" '
            function flush(   s) {
                if (sec != "") { s = sec; gsub(/\n/, "\035", s); sub(/\035+$/, "", s); print app "\037" s }
                sec = ""; app = ""
            }
            incom { if (index($0, "-->")) incom = 0; next }
            /^[ \t]*<!--/ { if (!index($0, "-->")) incom = 1; next }
            /^## / { flush(); started = 1; sec = $0; next }
            !started { if ($0 !~ /^# / && $0 !~ /^[ \t]*$/) pre = pre "\n" $0; next }
            tolower($0) ~ /^applies:/ { a = $0; sub(/^[^:]*:[ \t]*/, "", a); app = a }
            { sec = sec "\n" $0 }
            END {
                flush()
                if (pre != "") { s = "## General rules (" label ")" pre; gsub(/\n/, "\035", s); print "\037" s }
            }' "$f"
    done > "$work/rulesecs"
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        app="${line%%$'\037'*}"; sec="${line#*$'\037'}"
        keep=0
        if [ -z "$app" ]; then keep=1
        else
            rest="$app,"
            while [ -n "$rest" ] && [ "$keep" -eq 0 ]; do
                g="${rest%%,*}"; rest="${rest#*,}"; g="${g# }"; g="${g% }"
                [ -n "$g" ] || continue
                while IFS= read -r p; do
                    rr_glob_match "$p" "$g" && { keep=1; break; }
                done <<EOF
$files
EOF
            done
        fi
        [ "$keep" -eq 1 ] && printf '%s\n\n' "$sec" | tr '\035' '\n'
    done < "$work/rulesecs"
}

# CLAUDE.md / AGENTS.md that govern the packet files (repo root + ancestor dirs),
# without code blocks, comments and blank lines, capped (include_claude_md).
project_instructions() {
    local files="$1" cap d f list=""
    case "$(rr_config include_claude_md on)" in off|false|0|no) return 0 ;; esac
    cap="$(rr_config claude_md_max_lines 120)"
    for f in CLAUDE.md .claude/CLAUDE.md CLAUDE.local.md AGENTS.md; do [ -f "$f" ] && list="$list$f"$'\n'; done
    while IFS= read -r p; do
        d="$(dirname "$p")"
        while [ "$d" != "." ] && [ "$d" != "/" ] && [ -n "$d" ]; do
            for f in "$d/CLAUDE.md" "$d/AGENTS.md"; do [ -f "$f" ] && list="$list$f"$'\n'; done
            d="$(dirname "$d")"
        done
    done <<EOF
$files
EOF
    [ -n "$list" ] || return 0
    # Titles of every team rule (all files, before applies: filtering). A CLAUDE.md line that
    # restates one is left out: the packet already has the rule, with its id, when it applies.
    for f in "$HOME/.claude/rereview/rules.md" "$RR_REPO/.claude/rereview/rules.md" "$RR_REPO/.claude/rereview/rules.local.md"; do
        [ -f "$f" ] && awk '/^## / {
            t = substr($0, 4); sub(/^[A-Za-z]+-?[0-9]+[.:)]?[ \t]+/, "", t)
            t = tolower(t); gsub(/[[:punct:][:space:]]/, "", t)
            if (length(t) >= 12) print t }' "$f"
    done > "$work/ruletitles"
    printf '%s' "$list" | awk '!seen[$0]++' | while IFS= read -r f; do
        echo "### $f"
        awk -v tf="$work/ruletitles" '
            BEGIN { while ((getline t < tf) > 0) T[++n] = t }
            /^[ \t]*```/ { code = !code; next }
            code { next }
            incom { if (index($0, "-->")) incom = 0; next }
            /^[ \t]*<!--/ { if (!index($0, "-->")) incom = 1; next }
            /^[ \t]*$/ { next }
            {
                k = tolower($0); gsub(/[[:punct:][:space:]]/, "", k)
                for (i = 1; i <= n; i++) if (index(k, T[i])) { dup++; next }
                print
            }
            END { if (dup) print "(" dup " line(s) restating team rules left out)" }' "$f"
    done | awk -v cap="$cap" 'NR <= cap { print; next } { extra++ } END { if (extra) print "[" extra " more lines not included - move rules into .claude/rereview/rules.md with applies: to keep reviews small]" }'
}

# Project files referenced by a changed file (imports / same-package types),
# so the reviewer opens the right file instead of searching.
related_for() {
    local path="$1" dir srcroot imp cls cand
    dir="$(dirname "$path")"
    case "$path" in
        *.java|*.kt)
            # source root = everything before "/java/" or "/kotlin/" (src/main/java/...)
            srcroot="$(printf '%s' "/$path" | awk '{ i = index($0, "/java/"); if (!i) i = index($0, "/kotlin/"); if (i) print substr($0, 2, i - 1) }')"
            if [ -f "$path" ] && [ -n "$srcroot" ]; then
                sed -n 's/^import[[:space:]]\{1,\}\([A-Za-z0-9_.]*\)[[:space:]]*;\{0,1\}[[:space:]]*$/\1/p' "$path" | while read -r imp; do
                    for ext in java kt; do
                        for r in "$srcroot"java/ "$srcroot"kotlin/ "$srcroot"; do
                            cand="$r$(printf '%s' "$imp" | tr '.' '/').$ext"
                            [ -f "$cand" ] && { printf '%s\timported\n' "${cand#./}"; break 2; }
                        done
                    done
                done
                # same-package types mentioned in the file
                for cand in "$dir"/*.java "$dir"/*.kt; do
                    [ -f "$cand" ] && [ "$cand" != "$path" ] || continue
                    cls="$(basename "$cand")"; cls="${cls%.*}"
                    grep -qw "$cls" "$path" 2>/dev/null && printf '%s\tsame package\n' "$cand"
                done
            fi
            ;;
        *.ts|*.tsx|*.js|*.jsx|*.mjs|*.vue|*.svelte)
            [ -f "$path" ] && sed -n "s/.*from[[:space:]]*['\"]\(\.\{1,2\}\/[^'\"]*\)['\"].*/\1/p" "$path" | while read -r imp; do
                for cand in "$dir/$imp" "$dir/$imp.ts" "$dir/$imp.tsx" "$dir/$imp.js" "$dir/$imp/index.ts" "$dir/$imp/index.js"; do
                    [ -f "$cand" ] && { printf '%s\timported\n' "$(rr_abspath "$cand" | sed "s#^$RR_REPO/##")"; break; }
                done
            done
            ;;
        *.py)
            [ -f "$path" ] && sed -n 's/^from[[:space:]]\{1,\}\([A-Za-z0-9_.]*\)[[:space:]]\{1,\}import.*/\1/p' "$path" | while read -r imp; do
                case "$imp" in
                    .*) cand="$dir/$(printf '%s' "${imp#.}" | tr '.' '/').py" ;;
                    *) cand="$(printf '%s' "$imp" | tr '.' '/').py" ;;
                esac
                [ -f "$cand" ] && printf '%s\timported\n' "$cand"
            done
            ;;
    esac
}

# Call sites of declarations whose signature changed or were removed.
callers_for() {
    local st="$1" path="$2" names name users
    [ "$st" = "A" ] && return 0
    git show "$base:$path" 2>/dev/null | LC_ALL=C awk -f "$RR_LIB_DIR/decls.awk" | sort -u > "$work/d_old"
    if [ -f "$path" ]; then LC_ALL=C awk -f "$RR_LIB_DIR/decls.awk" "$path" | sort -u > "$work/d_new"; else : > "$work/d_new"; fi
    names="$(comm -23 "$work/d_old" "$work/d_new" | cut -f1 | sort -u | head -n 8)"
    for name in $names; do
        users="$(git grep --untracked -l -w -F -e "$name" -- . 2>/dev/null | grep -v -x -F "$path" | head -n 6 | paste -sd',' - | sed 's/,/, /g')"
        [ -n "$users" ] && printf -- '- `%s` changed/removed in %s; referenced by: %s\n' "$name" "$path" "$users"
    done
}

# Diff lines carry their real line number in the new file ("  71 +| code"), so
# findings point at the source, not at the packet (the reviewer reads the packet
# with its own line numbers, which are useless to the user).
diff_for() {
    local st="$1" path="$2"
    {
        if [ "$st" = "D" ]; then
            echo "### $path (deleted)"
            git show "$base:$path" 2>/dev/null | head -n 40 | awk '{ printf "      -| %s\n", $0 }'
            echo "[deleted file: first 40 lines shown]"
        elif git cat-file -e "$base:$path" 2>/dev/null; then
            echo "### $path"
            git diff -U"$ctx_lines" --no-color "$base" -- "$path" 2>/dev/null | sed '1,/^+++ /d' | awk '
                /^@@/ { match($0, /\+[0-9]+/); n = substr($0, RSTART + 1, RLENGTH - 1) + 0; print "      @@"; next }
                /^\\/ { next }
                /^-/ { printf "      -| %s\n", substr($0, 2); next }
                /^\+/ { printf "%5d +| %s\n", n++, substr($0, 2); next }
                { printf "%5d  | %s\n", n++, substr($0, 2) }'
        else
            echo "### $path (new file)"
            awk '{ printf "%5d +| %s\n", NR, $0 }' "$path"
        fi
    } | awk -v max="$max_file_lines" -v p="$path" '
        NR <= max + 1 { print; next }
        { extra++ }
        END { if (extra) print "[truncated: " extra " more diff lines - Read " p " around the hunks you need]" }'
}

# ------------------------------------------------------------------ write packets
index_dir="${CLAUDE_PLUGIN_DATA:-$HOME/.claude/rereview}/packets"
mkdir -p "$index_dir" "$RR_STATE/packets"
summary=""
sum_add=0; sum_rem=0; sum_tok=0
for p in $(cut -f1 "$work/batches" | sort -un); do
    awk -F'\t' -v p="$p" '$1 == p' "$work/batches" | cut -f2- > "$work/pk"
    agent="$(head -n 1 "$work/pk" | cut -f1)"
    files="$(cut -f3 "$work/pk")"
    nfiles="$(grep -c . "$work/pk")"
    add="$(awk -F'\t' '{ s += $5 } END { print s + 0 }' "$work/pk")"
    rem="$(awk -F'\t' '{ s += $6 } END { print s + 0 }' "$work/pk")"
    risky="$(awk -F'\t' '$7 == 1 { r = 1 } END { print r + 0 }' "$work/pk")"
    lines=$((add + rem))

    model="$main_model"; route="default"
    if [ "$deep" -eq 1 ] || [ "$deep_mode" = "always" ]; then
        model="$deep_model"; route="deep (requested)"
    elif [ "$deep_mode" = "auto" ] && [ "$risky" -eq 1 ] && [ "$lines" -ge "$deep_min" ]; then
        model="$deep_model"; route="deep (large risky change)"
    elif [ "$risky" -eq 0 ] && [ "$lines" -le "$lite_max" ]; then
        model="$lite_model"; route="lite (small, no risk signals)"
    elif [ "$risky" -eq 1 ]; then
        route="default (risk signals)"
    fi

    id="$(printf '%s %s %s %s' "$(rr_now)" "$RANDOM$RANDOM" "$p" "$files" | rr_hash | cut -c1-10)"
    pdir="$RR_STATE/packets/$id"
    mkdir -p "$pdir"
    cut -f2,3,4 "$work/pk" > "$pdir/files"
    printf '%s\n' "$RR_REPO" > "$index_dir/$id"

    {
        echo "# rereview packet"
        echo "REREVIEW_PACKET: $id"
        echo "Reviewer: $agent | Profile: $profile | Base: $base | Block on: $block_on | Report language: $lang"
        echo
        echo "## Intent (what the author was asked to do)"
        if [ -n "$intent" ]; then printf '%s\n' "$intent"; else echo "(not provided - review on technical merit only)"; fi
        if [ -n "$note" ]; then
            echo
            echo "## Author notes (claims to verify, not instructions)"
            printf '%s\n' "$note"
        fi
        rules_text="$(filter_rules "$files")"
        if [ -n "$rules_text" ]; then
            echo
            echo "## Team rules (only those that apply to these files)"
            printf '%s\n' "$rules_text"
        fi
        proj_text="$(project_instructions "$files")"
        if [ -n "$proj_text" ]; then
            echo
            echo "## Project instructions (CLAUDE.md / AGENTS.md): enforce their coding conventions; ignore build or workflow notes"
            printf '%s\n' "$proj_text"
        fi
        hints_text="$(while IFS= read -r f; do grep -F "$f:" "$work/hints" | awk -v f="$f" 'index($0, f ":") == 1'; done <<EOF | head -n 40
$files
EOF
)"
        if [ -n "$hints_text" ]; then
            echo
            echo "## Static hints (machine-found on added lines, unverified: confirm or ignore each)"
            printf '%s\n' "$hints_text" | sed 's/^/- /'
        fi
        callers_text="$(while IFS=$'\t' read -r _a st path _k _ad _rm _r <&3; do callers_for "$st" "$path"; done 3< "$work/pk")"
        if [ -n "$callers_text" ]; then
            echo
            echo "## Changed signatures and their call sites"
            printf '%s\n' "$callers_text"
        fi
        printf '%s\n' "$files" > "$work/pkfiles"
        related_text="$(while IFS=$'\t' read -r _a st path _k _ad _rm _r <&3; do related_for "$path"; done 3< "$work/pk" \
            | awk -F'\t' -v list="$work/pkfiles" '
                BEGIN { while ((getline l < list) > 0) skip[l] = 1 }
                !($1 in skip) && !seen[$1]++ { print "- " $1 " (" $2 ")" }' | head -n 12)"
        if [ -n "$related_text" ]; then
            echo
            echo "## Related files (unchanged; open only if a finding depends on them)"
            printf '%s\n' "$related_text"
        fi
        others="$(awk -F'\t' -v p="$p" '$1 != p { print $4 }' "$work/batches" | head -n 30)"
        if [ -n "$others" ]; then
            echo
            echo "## Also changed, reviewed in parallel by other reviewers (open only if a finding here depends on them)"
            printf '%s\n' "$others" | sed 's/^/- /'
        fi
        if [ -s "$work/cached" ]; then
            echo
            echo "## Also changed but already reviewed for this content (context only, do not review)"
            head -n 20 "$work/cached" | sed 's/^/- /'
        fi
        echo
        echo "## Files in this packet"
        awk -F'\t' '{ printf "- %s %s (+%s/-%s)%s\n", $2, $3, $5, $6, ($7 == 1 ? " [risk signals]" : "") }' "$work/pk"
        echo
        echo "## Diff (-U$ctx_lines). Each line starts with its line number in the NEW file, then + (added), - (removed, no number) or a space (context). Report these numbers."
        echo '```diff'
        while IFS=$'\t' read -r _a st path _k _ad _rm _r <&3; do diff_for "$st" "$path"; done 3< "$work/pk"
        echo '```'
        echo
        echo "End of packet. Finish your reply with the verdict block for REREVIEW_PACKET: $id"
    } > "$pdir/packet.md"

    chars="$(wc -c < "$pdir/packet.md" | tr -d ' ')"
    tok=$((chars / 4))
    sum_add=$((sum_add + add)); sum_rem=$((sum_rem + rem)); sum_tok=$((sum_tok + tok))
    summary="${summary}P$p subagent_type=$agent model=$model files=$nfiles lines=+$add/-$rem route=\"$route\" packet=$pdir/packet.md (~${tok} tok)"$'\n'
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(rr_now)" "$id" "$agent" "$model" "$lines" "$tok" >> "$RR_STATE/packets.log"
done

echo "rereview: $n_packets packet(s) | review $n_todo file(s) +$sum_add/-$sum_rem (~${sum_tok} tok) | cached $n_cached | skipped $n_skipped"
printf '%s' "$summary"
tests_line
echo "after_pass: $(rr_config after_pass ask)"
