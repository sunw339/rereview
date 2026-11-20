# decls.awk - print "name<TAB>normalized declaration line" for every non-private
# function / method / type declaration found in the input. Language-agnostic
# heuristics (Java, Kotlin, Scala, C#, TS/JS, Python, Go, Rust, PHP, Ruby, Swift).
#
# Used by edit-guard.sh: a declaration line present before an edit but missing
# after it means a signature changed or a symbol was removed/renamed.

function norm(s) {
    gsub(/[ \t\r]+/, " ", s)
    sub(/^ /, "", s); sub(/ $/, "", s)
    sub(/ *\{ *$/, "", s); sub(/ *:$/, "", s)
    return s
}

function emit(name, line) {
    if (name == "" || name in KW) return
    if (name ~ /^_/) return                      # python/js private convention
    if (line ~ /(^|[ \t])private[ \t]/) return   # java/kotlin/c#/scala/php private
    if (line ~ /(^|[ \t])fileprivate[ \t]/) return
    print name "\t" norm(line)
}

BEGIN {
    split("if for while switch catch return new throw else case do try finally await yield typeof sizeof synchronized function super this assert print elif with lambda match when", kw, " ")
    for (k in kw) KW[kw[k]] = 1
}

{
    line = $0
    # strip line comments
    t = line
    sub(/^[ \t]*/, "", t)
    if (t ~ /^(\/\/|#|\*|\/\*)/) next

    # python / ruby
    if (match(t, /^(async[ \t]+)?def[ \t]+[A-Za-z_][A-Za-z0-9_]*/)) {
        s = substr(t, RSTART, RLENGTH); sub(/^(async[ \t]+)?def[ \t]+/, "", s); sub(/^self\./, "", s)
        emit(s, t); next
    }
    # go: func Name( / func (r *T) Name(   (lowercase = package private, still exported to package; keep)
    if (match(t, /^func[ \t]+(\([^)]*\)[ \t]*)?[A-Za-z_][A-Za-z0-9_]*[ \t]*[\[(]/)) {
        s = substr(t, RSTART, RLENGTH); sub(/^func[ \t]+(\([^)]*\)[ \t]*)?/, "", s); sub(/[ \t]*[\[(]$/, "", s)
        emit(s, t); next
    }
    # rust: pub fn name  (non-pub fns are module private)
    if (match(t, /^pub(\([a-z]+\))?[ \t]+(async[ \t]+)?(unsafe[ \t]+)?fn[ \t]+[A-Za-z_][A-Za-z0-9_]*/)) {
        s = substr(t, RSTART, RLENGTH); sub(/^.*fn[ \t]+/, "", s)
        emit(s, t); next
    }
    # kotlin / swift / scala: fun name( / func name( / def name(
    if (match(t, /(^|[ \t])(fun|func)[ \t]+(<[^>]*>[ \t]*)?([A-Za-z_][A-Za-z0-9_]*\.)?[A-Za-z_][A-Za-z0-9_]*[ \t]*[(<]/)) {
        s = substr(t, RSTART, RLENGTH); sub(/^.*(fun|func)[ \t]+(<[^>]*>[ \t]*)?([A-Za-z_][A-Za-z0-9_]*\.)?/, "", s); sub(/[ \t]*[(<]$/, "", s)
        emit(s, t); next
    }
    # js/ts: function name( / export const name = (...) => / export const name = async (
    if (match(t, /^(export[ \t]+)?(default[ \t]+)?(async[ \t]+)?function\*?[ \t]+[A-Za-z_$][A-Za-z0-9_$]*/)) {
        s = substr(t, RSTART, RLENGTH); sub(/^.*function\*?[ \t]+/, "", s)
        emit(s, t); next
    }
    if (match(t, /^export[ \t]+(const|let|var)[ \t]+[A-Za-z_$][A-Za-z0-9_$]*[ \t]*(:[^=]*)?=[ \t]*(async[ \t]+)?(\(|function|[A-Za-z_$][A-Za-z0-9_$]*[ \t]*=>)/)) {
        s = t; sub(/^export[ \t]+(const|let|var)[ \t]+/, "", s); sub(/[^A-Za-z0-9_$].*$/, "", s)
        emit(s, t); next
    }
    # type declarations: class / interface / enum / record / struct / trait / object
    if (match(t, /(^|[ \t])(class|interface|enum|record|struct|trait|object|protocol)[ \t]+[A-Za-z_][A-Za-z0-9_]*/)) {
        if (t ~ /^(return|new|throw)[ \t]/ || t ~ /\.class/) next
        s = substr(t, RSTART, RLENGTH); sub(/^.*(class|interface|enum|record|struct|trait|object|protocol)[ \t]+/, "", s)
        emit(s, t); next
    }
    # c-family methods: [modifiers] Type name(   -- requires a type token before the name
    # (a call like "repo.save(x);" has no "Type<space>name(" shape, so it never matches)
    if (match(t, /^([@A-Za-z_][A-Za-z0-9_.]*(\([^)]*\))?[ \t]+)*[A-Za-z_][A-Za-z0-9_<>,.?\[\] ]*[>\] \t][ \t]*[A-Za-z_][A-Za-z0-9_]*[ \t]*\(/)) {
        if (t ~ /=[^=]/ && t !~ /^[^=(]*\(/) next      # assignment, not a declaration
        if (t ~ /^(return|new|throw|raise|else|case|await|yield|import|package|using|defer|go|delete|puts|echo|print|not|and|or|in|is|assert|sizeof|typeof)[ \t(]/) next
        s = substr(t, RSTART, RLENGTH); sub(/[ \t]*\($/, "", s); sub(/^.*[^A-Za-z0-9_]/, "", s)
        emit(s, t); next
    }
}
