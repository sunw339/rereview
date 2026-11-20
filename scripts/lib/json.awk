# json.awk - dependency-free JSON string extractor (fallback when jq is missing).
#
# Usage: LC_ALL=C awk -v KEY=command -f json.awk < input.json
#
# Prints the decoded string value of the FIRST object key named KEY (any depth).
# Prints nothing when the key is absent or its value is not a string.
#
# Why this is safe without a full parser: inside a JSON string every quote is
# escaped, so the byte sequence  [{,] "KEY" :  "  can only appear where KEY is a
# real object key, never inside a string value.

function hexval(h,    i, c, v) {
    v = 0
    h = tolower(h)
    for (i = 1; i <= length(h); i++) {
        c = index("0123456789abcdef", substr(h, i, 1))
        if (c == 0) return -1
        v = v * 16 + (c - 1)
    }
    return v
}

function utf8(cp) {
    if (cp < 128)   return sprintf("%c", cp)
    if (cp < 2048)  return sprintf("%c%c", 192 + int(cp / 64), 128 + cp % 64)
    if (cp < 65536) return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
    return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
}

function decode_unicode(str,    out, p, cp, lo) {
    out = ""
    while ((p = index(str, "\\u")) > 0) {
        cp = hexval(substr(str, p + 2, 4))
        if (cp < 0) {            # not a valid escape: keep literally
            out = out substr(str, 1, p + 1)
            str = substr(str, p + 2)
            continue
        }
        out = out substr(str, 1, p - 1)
        str = substr(str, p + 6)
        if (cp >= 55296 && cp <= 56319 && substr(str, 1, 2) == "\\u") {
            lo = hexval(substr(str, 3, 4))
            if (lo >= 56320 && lo <= 57343) {
                cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
                str = substr(str, 7)
            }
        }
        out = out utf8(cp)
    }
    return out str
}

{ doc = (NR > 1) ? doc "\n" $0 : $0 }

END {
    pat = "[{,][ \t\r\n]*\"" KEY "\"[ \t\r\n]*:[ \t\r\n]*\""
    if (!match(doc, pat)) exit 0
    rest = substr(doc, RSTART + RLENGTH)

    # Neutralise escaped backslashes first so every remaining backslash starts an escape.
    gsub(/\\\\/, "\001", rest)
    if (substr(rest, 1, 1) == "\"") {
        raw = ""
    } else if (match(rest, /[^\\]"/)) {
        raw = substr(rest, 1, RSTART)
    } else {
        exit 0
    }

    gsub(/\\"/, "\"", raw)
    gsub(/\\n/, "\n", raw)
    gsub(/\\t/, "\t", raw)
    gsub(/\\r/, "\r", raw)
    gsub(/\\b/, "\b", raw)
    gsub(/\\f/, "\f", raw)
    gsub(/\\\//, "/", raw)
    raw = decode_unicode(raw)

    n = split(raw, parts, "\001")
    out = parts[1]
    for (i = 2; i <= n; i++) out = out "\\" parts[i]
    printf "%s", out
}
