# hints.awk - static hints for one file's diff (zero model tokens).
#
# Input lines:  KIND<TAB>LINENO<TAB>TEXT   KIND "+" = added line, " " = context line
# Variables:    path (repo-relative), rules (TSV of applicable hint rules),
#               entities (regex alternation of JPA entity names, may be empty),
#               controller (1 when the file is a web controller), max (per-file cap)
# Output:       path:line [id] message

function out(ln, hid, m,    key) {
    if (cnt >= max) return
    key = ln SUBSEP hid
    if (key in seen) return
    seen[key] = 1
    cnt++
    print path ":" ln " [" hid "] " m
}

BEGIN {
    FS = "\t"
    if (max == "") max = 8
    while ((getline r < rules) > 0) {
        if (r ~ /^#/ || r == "") continue
        nf = split(r, f, "\t")
        if (nf < 6) continue
        n++
        id[n] = f[1]; flags[n] = f[3]; re[n] = f[4]; unless[n] = f[5]; msg[n] = f[6]
    }
    close(rules)
    LOOP_RE = "(^|[^A-Za-z_])(for|while)[ \t]*\\(|\\.forEach[ \t]*\\(|\\.stream\\(\\)|\\.(map|flatMap|filter)[ \t]*\\(|^[ \t]*for[ \t].*[ \t]in[ \t]|\\.each[ \t]*(do|\\{)"
    DB_RE = "([Rr]epository|[Rr]epo|[Dd]ao|[Mm]apper|entityManager|jdbcTemplate|[Ss]ession|objects|prisma|knex|[Cc]lient)\\.[A-Za-z_]+[ \t]*\\(|\\.get[A-Z][A-Za-z]*\\(\\)\\.(size|stream|forEach|iterator|isEmpty|get)\\("
    if (entities != "")
        ENTITY_RE = "(ResponseEntity<|List<|Page<|Set<|Optional<|Collection<|public[ \t]+)(" entities ")([ \t>,]|$)"
    win = 0; tx_left = 0
}

{
    kind = $1; ln = $2
    text = $0
    sub(/^[^\t]*\t[^\t]*\t/, "", text)

    # --- state over added + context lines
    if (text ~ LOOP_RE) win = 7
    if (text ~ /@Transactional/) { tx_left = 4; tx_added = (kind == "+") }

    if (kind == "+") {
        for (i = 1; i <= n; i++) {
            t = (flags[i] ~ /i/) ? tolower(text) : text
            if (t ~ re[i] && (unless[i] == "-" || unless[i] == "" || text !~ unless[i]))
                out(ln, id[i], msg[i])
        }
        if (win > 0 && text ~ DB_RE)
            out(ln, "n-plus-one", "data access inside a loop/stream: N+1 risk; batch, fetch join or prefetch")
        if (tx_left > 0 && text ~ /(^|[ \t])private[ \t]/ && text ~ /\(/)
            out(ln, "tx-private", "@Transactional on a private method is ignored by the proxy")
        if (controller == 1 && ENTITY_RE != "" && text ~ ENTITY_RE)
            out(ln, "entity-exposed", "controller exposes a JPA entity: lazy-load/serialization and over-posting risk; use a DTO")
    } else if (tx_added && tx_left > 0 && text ~ /(^|[ \t])private[ \t]/ && text ~ /\(/) {
        out(ln, "tx-private", "@Transactional on a private method is ignored by the proxy")
    }

    if (win > 0) win--
    if (tx_left > 0) tx_left--
}
