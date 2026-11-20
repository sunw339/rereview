#!/usr/bin/env bash
# rereview common library. Bash 3.2 compatible (macOS default bash), no Node.
# jq is used when present; otherwise a bundled awk extractor is used.

RR_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
RR_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$RR_LIB_DIR/../.." && pwd -P)}"
RR_EMPTY_TREE="4b825dc642cb6eb9a060e54bf8d69288fbee4904"

# ---------------------------------------------------------------- input / json

# Read hook JSON from stdin once.
rr_read_input() {
    RR_INPUT="$(cat)"
}

rr_have_jq() {
    [ -z "${REREVIEW_NO_JQ:-}" ] && command -v jq >/dev/null 2>&1
}

# rr_json KEY -> first string value whose object key is KEY (any depth).
rr_json() {
    if rr_have_jq; then
        printf '%s' "$RR_INPUT" | jq -r --arg k "$1" \
            'first(.. | objects | select(has($k)) | .[$k] | strings) // empty' 2>/dev/null
    else
        printf '%s' "$RR_INPUT" | LC_ALL=C awk -v KEY="$1" -f "$RR_LIB_DIR/json.awk"
    fi
}

# rr_json_true KEY -> exit 0 when KEY is boolean true anywhere in the input.
rr_json_true() {
    printf '%s' "$RR_INPUT" | grep -Eq "\"$1\"[[:space:]]*:[[:space:]]*true"
}

# Escape a string for embedding in JSON output.
rr_json_escape() {
    if rr_have_jq; then
        printf '%s' "$1" | jq -Rs . | sed 's/^"//; s/"$//'
    else
        printf '%s' "$1" | LC_ALL=C awk '
            BEGIN { ORS = "" }
            { gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); gsub(/\t/, "\\t"); gsub(/\r/, "\\r")
              if (NR > 1) printf "\\n"; printf "%s", $0 }'
    fi
}

# ---------------------------------------------------------------- git / paths

# rr_cd_repo DIR -> cd into the repository that contains DIR; return 1 when not a repo.
rr_cd_repo() {
    local d="${1:-$PWD}"
    [ -d "$d" ] || return 1
    cd "$d" 2>/dev/null || return 1
    RR_REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || return 1
    [ -n "$RR_REPO" ] || return 1
    cd "$RR_REPO" || return 1
    local common
    common="$(git rev-parse --git-common-dir 2>/dev/null)" || return 1
    case "$common" in /*) ;; *) common="$RR_REPO/$common" ;; esac
    RR_STATE="$common/rereview"
    RR_GITDIR="$(git rev-parse --absolute-git-dir 2>/dev/null)"
    mkdir -p "$RR_STATE" 2>/dev/null
    return 0
}

rr_head_or_empty() {
    git rev-parse --verify -q HEAD >/dev/null 2>&1 && echo HEAD || echo "$RR_EMPTY_TREE"
}

# Hash stdin with git (always available, no sha256sum/shasum portability issues).
rr_hash() {
    git hash-object --stdin
}

rr_now() { date +%s; }

# ---------------------------------------------------------------- config

# Config precedence: env REREVIEW_<KEY> > .claude/rereview/config > ~/.claude/rereview/config > default.
rr_config() {
    local key="$1" def="$2" env_name val f
    env_name="REREVIEW_$(printf '%s' "$key" | tr '[:lower:]' '[:upper:]')"
    eval "val=\${$env_name:-}"
    if [ -n "$val" ]; then printf '%s' "$val"; return; fi
    for f in "${RR_REPO:-.}/.claude/rereview/config" "$HOME/.claude/rereview/config"; do
        [ -f "$f" ] || continue
        val="$(sed -n "s/^[[:space:]]*$key[[:space:]]*=[[:space:]]*//p" "$f" | sed 's/[[:space:]]*#.*$//; s/[[:space:]]*$//' | tail -n 1)"
        if [ -n "$val" ]; then printf '%s' "$val"; return; fi
    done
    printf '%s' "$def"
}

rr_enabled() {
    [ -z "${REREVIEW_DISABLED:-}" ] || return 1
    case "$(rr_config enabled true)" in false|off|0|no) return 1 ;; esac
    return 0
}

rr_plugin_version() {
    sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$RR_ROOT/.claude-plugin/plugin.json" 2>/dev/null | head -n 1
}

# ---------------------------------------------------------------- globs / skip

RR_DEFAULT_SKIP='*.md,*.markdown,*.txt,*.rst,*.adoc,LICENSE*,*.lock,package-lock.json,pnpm-lock.yaml,yarn.lock,go.sum,Cargo.lock,poetry.lock,gradle/wrapper/*,gradlew,gradlew.bat,mvnw,mvnw.cmd,.mvn/*,*.png,*.jpg,*.jpeg,*.gif,*.svg,*.ico,*.webp,*.pdf,*.jar,*.zip,*.min.js,*.map,.claude/rereview/*,.gitignore,.gitattributes,.editorconfig'

# rr_glob_match PATH GLOB  (bash pattern; '*' also crosses '/'; leading '**/' optional)
rr_glob_match() {
    local p="$1" g="$2" z
    # shellcheck disable=SC2053
    [[ "$p" == $g ]] && return 0
    # "/**/" also matches zero directories (src/**/*.java matches src/A.java)
    case "$g" in
        */\*\*/*) z="${g//\/\*\*\//\/}"; [[ "$p" == $z ]] && return 0 ;;
    esac
    case "$g" in
        '**/'*) g="${g#\*\*/}"; [[ "$p" == $g || "$p" == */$g ]] && return 0 ;;
        */*) ;;
        *) [[ "${p##*/}" == $g ]] && return 0 ;;
    esac
    return 1
}

rr_is_skipped() {
    local path="$1" rest g
    if [ -z "${RR_SKIP_LIST:-}" ]; then
        RR_SKIP_LIST="$RR_DEFAULT_SKIP,$(rr_config skip ''),"
    fi
    rest="$RR_SKIP_LIST"
    # Manual split: an unquoted "for g in $list" would glob-expand "*.md" against the disk.
    while [ -n "$rest" ]; do
        g="${rest%%,*}"; rest="${rest#*,}"
        g="${g# }"; g="${g% }"
        [ -n "$g" ] || continue
        rr_glob_match "$path" "$g" && return 0
    done
    return 1
}

# ---------------------------------------------------------------- change set

# rr_changed_files [BASE] -> "STATUS<TAB>path" for every change vs BASE (default HEAD),
# including untracked (not ignored) files. STATUS is A, M or D.
rr_changed_files() {
    local base="${1:-$(rr_head_or_empty)}"
    git -c core.quotePath=false diff --name-status --no-renames "$base" -- 2>/dev/null \
        | awk -F'\t' '{ s = substr($1, 1, 1); if (s == "T") s = "M"; print s "\t" $2 }'
    git -c core.quotePath=false ls-files --others --exclude-standard 2>/dev/null | awk '{ print "A\t" $0 }'
}

# Hash of everything that changes what a review means: plugin version, rules, checks, key config.
rr_rules_hash() {
    if [ -n "${RR_RULES_HASH:-}" ]; then printf '%s' "$RR_RULES_HASH"; return; fi
    RR_RULES_HASH="$({
        echo "v=$(rr_plugin_version)"
        cat "$HOME/.claude/rereview/rules.md" 2>/dev/null
        cat "$RR_REPO/.claude/rereview/rules.md" "$RR_REPO/.claude/rereview/rules.local.md" 2>/dev/null
        cat "$RR_REPO/.claude/rereview/checks.tsv" "$RR_REPO/.claude/rereview/checks.local.tsv" 2>/dev/null
        case "$(rr_config include_claude_md on)" in
            off|false|0|no) ;;
            *) git ls-files -- 'CLAUDE.md' '*/CLAUDE.md' 'AGENTS.md' '*/AGENTS.md' 2>/dev/null | while IFS= read -r f; do cat "$RR_REPO/$f"; done
               cat "$RR_REPO/CLAUDE.local.md" "$RR_REPO/.claude/CLAUDE.md" 2>/dev/null ;;
        esac
        echo "block_on=$(rr_config block_on BLOCKER,MAJOR)"
        echo "lang=$(rr_config report_language en)"
    } | rr_hash)"
    printf '%s' "$RR_RULES_HASH"
}

# Review cache: content-addressed. A file's review is valid for exactly one blob
# (its content) under one rules hash. Unchanged content is never reviewed twice,
# across rounds, sessions, branches and worktrees. Changing rules invalidates all.
rr_cache_dir() { printf '%s/cache/%s' "$RR_STATE" "$(rr_rules_hash)"; }

rr_cache_has() { [ -f "$(rr_cache_dir)/$1" ]; }

# rr_cache_put KEY NOTE
rr_cache_put() {
    local d
    d="$(rr_cache_dir)"
    mkdir -p "$d"
    printf '%s\n' "$2" > "$d/$1"
}

# rr_collect_changes [BASE]
#   -> "STATUS<TAB>PATH<TAB>KEY<TAB>CACHED" per reviewable change (skip globs applied).
#   KEY is the file's blob hash, or "del-<old blob>" for deletions. CACHED is 1 or 0.
rr_collect_changes() {
    local base="${1:-}" tmp cdir
    [ -n "$base" ] || base="$(rr_head_or_empty)"
    cdir="$(rr_cache_dir)"
    tmp="$(mktemp "${TMPDIR:-/tmp}/rereview-chg.XXXXXX")" || return 1
    rr_changed_files "$base" | awk -F'\t' 'NF >= 2 && !seen[$2]++' | while IFS=$'\t' read -r st path; do
        rr_is_skipped "$path" && continue
        # binary files are not reviewable
        if [ -s "$path" ] && ! grep -Iq . "$path" 2>/dev/null; then continue; fi
        if [ "$st" = "D" ] || [ ! -f "$path" ]; then
            printf 'D\t%s\tdel-%s\n' "$path" "$(git rev-parse -q --verify "$base:$path" 2>/dev/null)"
        else
            printf '%s\t%s\t-\n' "$st" "$path"
        fi
    done > "$tmp"
    # Hash all present files in one git call.
    awk -F'\t' '$3 == "-" { print $2 }' "$tmp" | git hash-object --stdin-paths 2>/dev/null > "$tmp.blobs"
    awk -F'\t' -v cdir="$cdir" -v bf="$tmp.blobs" '
        FILENAME == bf { blobs[++nb] = $0; next }
        {
            key = $3
            if (key == "-") key = blobs[++i]
            f = cdir "/" key
            cached = ((getline line < f) >= 0) ? 1 : 0
            close(f)
            print $1 "\t" $2 "\t" key "\t" cached
        }' "$tmp.blobs" "$tmp"
    rm -f "$tmp" "$tmp.blobs"
}

# ---------------------------------------------------------------- fingerprint

# Build output never counts as "the code changed" (tests write here). Generic names
# (target, build, out, dist) only at the root or a module root (depth <= 2), so a
# source package such as src/main/java/com/acme/build/ is still fingerprinted.
RR_FP_EXCLUDES=(
    ':(exclude,glob)**/node_modules/**' ':(exclude,glob)**/__pycache__/**' ':(exclude,glob)**/.pytest_cache/**'
    ':(exclude,glob)**/.gradle/**' ':(exclude,glob)**/.venv/**'
)
for _d in target build out dist; do
    RR_FP_EXCLUDES+=(":(exclude,glob)$_d/**" ":(exclude,glob)*/$_d/**" ":(exclude,glob)*/*/$_d/**")
done
unset _d

# Tree hash of the whole working tree (tracked + untracked, honouring .gitignore).
# Uses a throwaway index so the user's index is never touched.
rr_fingerprint() {
    local tmp tree extra=() rest g
    tmp="$(mktemp "${TMPDIR:-/tmp}/rereview-index.XXXXXX")" || return 1
    if [ -f "$RR_GITDIR/index" ]; then cp "$RR_GITDIR/index" "$tmp"; else rm -f "$tmp"; fi
    # Project-specific test artifacts: fingerprint_exclude=coverage/**,reports/**
    rest="$(rr_config fingerprint_exclude ''),"
    while [ -n "$rest" ]; do
        g="${rest%%,*}"; rest="${rest#*,}"; g="${g# }"; g="${g% }"
        [ -n "$g" ] && extra+=(":(exclude,glob)$g")
    done
    GIT_INDEX_FILE="$tmp" git add -A -- . "${RR_FP_EXCLUDES[@]}" ${extra[@]+"${extra[@]}"} >/dev/null 2>&1
    tree="$(GIT_INDEX_FILE="$tmp" git write-tree 2>/dev/null)"
    rm -f "$tmp"
    printf '%s' "$tree"
}

# ---------------------------------------------------------------- tests

# Detect the project's test command. Prints nothing when none is found.
rr_test_command() {
    local cfg
    cfg="$(rr_config test_command '')"
    if [ -n "$cfg" ]; then
        [ "$cfg" = "none" ] || printf '%s' "$cfg"
        return
    fi
    if [ -x ./gradlew ]; then printf './gradlew test --console=plain'; return; fi
    if [ -x ./mvnw ]; then printf './mvnw -B -q test'; return; fi
    if [ -f pom.xml ] && command -v mvn >/dev/null 2>&1; then printf 'mvn -B -q test'; return; fi
    if { [ -f build.gradle ] || [ -f build.gradle.kts ]; } && command -v gradle >/dev/null 2>&1; then
        printf 'gradle test --console=plain'; return
    fi
    if [ -f package.json ] && grep -q '"test"[[:space:]]*:' package.json; then
        if [ -f pnpm-lock.yaml ]; then printf 'pnpm test'
        elif [ -f yarn.lock ]; then printf 'yarn test'
        elif [ -f bun.lockb ] || [ -f bun.lock ]; then printf 'bun test'
        else printf 'npm test --silent'; fi
        return
    fi
    if [ -f pyproject.toml ] || [ -f pytest.ini ] || [ -f setup.cfg ] || [ -f tox.ini ]; then
        if [ -d tests ] || [ -d test ] || grep -qs pytest pyproject.toml setup.cfg tox.ini pytest.ini; then
            printf 'python -m pytest -q'; return
        fi
    fi
    if [ -f go.mod ]; then printf 'go test ./...'; return; fi
    if [ -f Cargo.toml ]; then printf 'cargo test --quiet'; return; fi
    if [ -f Makefile ] && grep -q '^test:' Makefile; then printf 'make test'; return; fi
}

rr_tests_required() {
    case "$(rr_config require_tests true)" in false|off|0|no) return 1 ;; esac
    [ -n "$(rr_test_command)" ]
}

rr_tests_passed_for() { [ -f "$RR_STATE/tests/$1" ]; }

# ---------------------------------------------------------------- project profile

# Prints "spring" when the repository looks like a Spring project, else "generic".
rr_project_profile() {
    local forced
    forced="$(rr_config profile '')"
    if [ -n "$forced" ]; then printf '%s' "$forced"; return; fi
    if grep -qs -i 'spring' pom.xml build.gradle build.gradle.kts settings.gradle settings.gradle.kts 2>/dev/null; then
        printf 'spring'; return
    fi
    # multi-module: look one level down
    if ls */pom.xml */build.gradle */build.gradle.kts >/dev/null 2>&1 && \
       grep -qs -i 'spring' */pom.xml */build.gradle */build.gradle.kts 2>/dev/null; then
        printf 'spring'; return
    fi
    printf 'generic'
}

# ---------------------------------------------------------------- paths

# rr_abspath PATH [BASE] -> absolute, symlink-resolved path (file need not exist).
rr_abspath() {
    local p="$1" base="${2:-$PWD}" d
    case "$p" in
        "~"*) p="$HOME${p#\~}" ;;
        /*) ;;
        *) p="$base/$p" ;;
    esac
    if [ -d "$p" ]; then
        (cd "$p" 2>/dev/null && pwd -P) && return 0
    fi
    d="$(dirname "$p")"
    if [ -d "$d" ]; then
        printf '%s/%s\n' "$(cd "$d" && pwd -P)" "$(basename "$p")"
    else
        printf '%s\n' "$p"
    fi
}

# Nearest existing directory at or above PATH.
rr_existing_dir() {
    local d="$1"
    while [ -n "$d" ] && [ "$d" != "/" ] && [ ! -d "$d" ]; do d="$(dirname "$d")"; done
    printf '%s' "${d:-/}"
}

RR_DEFAULT_CODE_EXT='java kt kts groovy scala py js jsx ts tsx mjs cjs go rs rb php cs swift c cc cpp h hpp m mm sql vue svelte dart ex exs clj sh'

rr_is_code_file() {
    local ext="${1##*.}" e
    [ "$ext" != "$1" ] || return 1
    for e in $(rr_config guard_ext "$RR_DEFAULT_CODE_EXT"); do
        [ "$e" = "$ext" ] && return 0
    done
    return 1
}

# ---------------------------------------------------------------- protected files

# Files that switch the gate off or change what it checks. Claude may change them
# only with the user's approval (PreToolUse "ask"), never silently.
rr_protected_path() {
    case "$1" in
        */.claude/rereview/config|*/.claude/rereview/rules.md|*/.claude/rereview/rules.local.md|\
        */.claude/rereview/checks.tsv|*/.claude/rereview/checks.local.tsv|*/.claude/rereview/learned.log|\
        */.claude/settings.json|*/.claude/settings.local.json) return 0 ;;
    esac
    return 1
}

# Print a PreToolUse "ask" decision (the user confirms in the permission prompt).
rr_ask() {
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$(rr_json_escape "$1")"
}

# ---------------------------------------------------------------- learned rules

# Next free id for a learned rule/check: L-0001, L-0002, ...
rr_next_learn_id() {
    local d="$RR_REPO/.claude/rereview" n
    n="$(cat "$d/rules.md" "$d/rules.local.md" "$d/checks.tsv" "$d/checks.local.tsv" "$d/learned.log" 2>/dev/null \
        | grep -Eo 'L-[0-9]+' | sed 's/^L-0*//' | sort -n | tail -n 1)"
    printf 'L-%04d' "$(( ${n:-0} + 1 ))"
}

# Every rule/check id that exists (team, local, user rules and checks), one per line.
rr_known_rule_ids() {
    local d="$RR_REPO/.claude/rereview"
    cat "$d/rules.md" "$d/rules.local.md" "$HOME/.claude/rereview/rules.md" 2>/dev/null \
        | sed -n 's/^## \([A-Za-z]\{1,\}-\{0,1\}[0-9]\{1,\}\)\..*/\1/p'
    cat "$d/checks.tsv" "$d/checks.local.tsv" 2>/dev/null | awk -F'\t' '!/^#/ && NF >= 6 { print $1 }'
}

# ---------------------------------------------------------------- misc

rr_log() {
    # Append an audit line to the state log (never printed to Claude).
    [ -n "${RR_STATE:-}" ] || return 0
    printf '%s\t%s\n' "$(rr_now)" "$*" >> "$RR_STATE/events.log" 2>/dev/null
}

rr_session_dir() {
    local sid="${1:-unknown}"
    sid="$(printf '%s' "$sid" | tr -c 'A-Za-z0-9_-' '_')"
    printf '%s/sessions/%s' "$RR_STATE" "$sid"
}

# Join first N lines of stdin with ", " and add "(+K more)".
rr_join_limit() {
    awk -v max="${1:-5}" '
        NF { n++; if (n <= max) out = (out == "" ? $0 : out ", " $0) }
        END { if (n > max) out = out " (+" (n - max) " more)"; printf "%s", out }'
}
