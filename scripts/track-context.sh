#!/usr/bin/env bash
# PostToolUse / PostToolUseFailure hook on Read|Grep|Glob|Bash|Write|Edit.
# Records what Claude has looked at in this session so edit-guard.sh can tell
# "edits code it has read" from "edits code blind". Prints nothing (zero tokens).
#
# ctx lines:  R<TAB>/abs/file   (file content seen)
#             D<TAB>/abs/dir    (directory listed / searched)
#             S<TAB>text        (search pattern or search command text)

. "$(dirname "$0")/lib/common.sh"
rr_read_input

tool="$(rr_json tool_name)"
cwd="$(rr_json cwd)"
[ -n "$cwd" ] || cwd="$PWD"

lines=""
add() { lines="$lines$1"$'\t'"$2"$'\n'; }

case "$tool" in
    Read|Write|Edit|MultiEdit|NotebookEdit)
        # Content Claude wrote itself is content it has seen.
        f="$(rr_json file_path)"; [ -n "$f" ] || f="$(rr_json notebook_path)"
        [ -n "$f" ] && add R "$(rr_abspath "$f" "$cwd")"
        ;;
    Grep|Glob)
        pat="$(rr_json pattern)"
        p="$(rr_json path)"
        [ -n "$pat" ] && add S "$pat"
        add D "$(rr_abspath "${p:-$cwd}" "$cwd")"
        ;;
    Bash)
        cmd="$(rr_json command)"
        case " $cmd" in
            *" cat "*|*" head "*|*" tail "*|*" sed "*|*" less "*|*" more "*|*" bat "*|*" nl "*|*" awk "*|\
            *" grep "*|*" rg "*|*" ag "*|*" ack "*|*" find "*|*" ls "*|*" tree "*|*" fd "*|*" git grep "*|*" git show "*) ;;
            *) exit 0 ;;
        esac
        add S "$(printf '%s' "$cmd" | tr '\n\t' '  ' | cut -c1-500)"
        set -f
        n=0
        # shellcheck disable=SC2086
        for tok in $cmd; do
            n=$((n + 1)); [ "$n" -le 60 ] || break
            tok="${tok%[;|&)]}"; tok="${tok#[(]}"
            tok="${tok%\"}"; tok="${tok#\"}"; tok="${tok%\'}"; tok="${tok#\'}"
            case "$tok" in ""|-*|*'$'*|*'*'*|*'?'*) continue ;; esac
            case "$tok" in /*) abs="$tok" ;; *) abs="$cwd/$tok" ;; esac
            if [ -f "$abs" ]; then add R "$(rr_abspath "$abs")"
            elif [ -d "$abs" ]; then add D "$(rr_abspath "$abs")"; fi
        done
        set +f
        ;;
    *) exit 0 ;;
esac

[ -n "$lines" ] || exit 0
# Store under the repository of the first recorded path (may differ from cwd).
anchor="$(printf '%s' "$lines" | awk -F'\t' '$1 == "R" || $1 == "D" { print $2; exit }')"
[ -n "$anchor" ] || anchor="$cwd"
rr_cd_repo "$(rr_existing_dir "$anchor")" || rr_cd_repo "$cwd" || exit 0
sd="$(rr_session_dir "$(rr_json session_id)")"
mkdir -p "$sd" 2>/dev/null || exit 0
printf '%s' "$lines" >> "$sd/ctx"
exit 0
