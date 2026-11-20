#!/usr/bin/env python3
"""Summarise a benchmark run: python3 bench/report.py bench/results/<run>"""
import json, os, re, statistics as st, sys
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
NAMES = {"A": "A. tests only", "B1": "B1. same session, \"review your changes\"",
         "B2": "B2. same session + rereview's checklist/rules/packet", "C": "C. rereview (fresh-context reviewer)",
         "C0": "C0. rereview without team/learned rules", "C1": "C1. rereview, whole change in one packet (no parallel split)"}
ORDER = ["A", "B1", "B2", "C", "C0", "C1"]


def load(out):
    rows = [json.loads(l) for l in open(os.path.join(out, "runs.jsonl")) if l.strip()]
    # Re-score every review without the line check: a same-session reviewer that applied a patch file sometimes
    # cites the patch's line numbers, which says nothing about whether it found the problem.
    sys.path.insert(0, HERE)
    import run as bench
    scs = {sc["id"]: sc for sc in bench.load([])}
    for r in rows:
        raw = os.path.join(out, "raw", r["scenario"], f"{r['condition']}-t{r['trial']}.txt")
        if "found" in r and os.path.exists(raw) and r["scenario"] in scs:
            r["found_noline"] = bench.score(scs[r["scenario"]], {}, bench.parse_findings(open(raw).read()))["found"]
    defects, groups = {}, {}
    for sid in os.listdir(os.path.join(HERE, "scenarios")):
        j = json.load(open(os.path.join(HERE, "scenarios", sid, "defects.json")))
        defects[sid], groups[sid] = j["defects"], j.get("group")
    return rows, defects, groups


def large_section(rows, defects, sids):
    """Large multi-feature change: what the parallel packet split buys (C vs C1) and how the others fare."""
    out = []
    for sid in sids:
        rs_all = [r for r in rows if r["scenario"] == sid and "found" in r]
        if not rs_all:
            continue
        n = len(defects[sid])
        out += [f"## Large change: {sid} ({n} seeded defects, five features in one change)", "",
                "C splits the change into packets reviewed by parallel reviewers; C1 reviews the same change as one packet.", "",
                "| condition | found | strict | ignoring line numbers | found as BLOCKER/MAJOR | $ per review | review wall time | packets | packet tokens | runs |",
                "|---|---|---|---|---|---|---|---|---|---|"]
        for c in ORDER:
            rs = [r for r in rs_all if r["condition"] == c]
            if not rs:
                continue
            blk_def = sum(1 for d in defects[sid] if d["severity"] in ("BLOCKER", "MAJOR"))
            out.append(f"| {NAMES[c]} | {st.mean(len(r['found']) for r in rs):.1f}/{n} ({pct(sum(len(r['found']) for r in rs), n * len(rs))}) | "
                       f"{pct(sum(len(r.get('found_strict', r['found'])) for r in rs), n * len(rs))} | "
                       f"{pct(sum(len(r.get('found_noline', r['found'])) for r in rs), n * len(rs))} | "
                       f"{pct(sum(1 for r in rs for d in defects[sid] if d['severity'] in ('BLOCKER', 'MAJOR') and d['id'] in r['blocking_found']), blk_def * len(rs))} | "
                       f"${st.mean(r.get('cost', 0) for r in rs):.3f} | {st.mean(r.get('wall', 0) for r in rs):.0f}s | "
                       f"{st.mean(r.get('packets') or 0 for r in rs):.0f} | {st.mean(r.get('packet_tokens') or 0 for r in rs):,.0f} | {len(rs)} |".replace("| 0 | 0 |", "| - | - |"))
        au = [r["author"] for r in rs_all if r.get("author")]
        if au:
            out += ["", f"Same-session authoring turn for this change: ${st.mean(a['cost'] for a in au):.3f}, {st.mean(a['wall'] for a in au):.0f}s."]
        out.append("")
    return out


def pct(a, b):
    return f"{100 * a / b:.0f}%" if b else "-"


def main(out):
    rows, defects, groups = load(out)
    large = sorted({r["scenario"] for r in rows if groups.get(r["scenario"]) == "large"})
    all_rows = rows
    rows = [r for r in rows if r["scenario"] not in large]   # the main tables cover the one-feature scenarios
    meta = json.load(open(os.path.join(out, "meta.json")))
    by = defaultdict(list)
    for r in rows:
        by[r["condition"]].append(r)
    lines = [f"# rereview benchmark - {meta['started']}", "",
             f"Claude Code {meta.get('claude_version', '?')}, same-session model `{meta['model']}`, "
             f"rereview reviewer model from its own routing, {meta['trials']} trial(s) per scenario.", ""]

    # ---- tests only
    a_rows = [r for r in all_rows if r["condition"] == "A"]
    if a_rows:
        seeded_a = [r for r in a_rows if r.get("n_defects")]
        lines += ["## A. Do the existing tests catch the seeded defects?", "",
                  f"Tests pass on {sum(1 for r in seeded_a if r.get('tests_pass'))}/{len(seeded_a)} changes with seeded defects "
                  f"(and on {sum(1 for r in a_rows if not r.get('n_defects') and r.get('tests_pass'))}/{len(a_rows) - len(seeded_a)} correct change), "
                  "so tests alone catch none of the seeded defects.", ""]

    # ---- recall
    summary = {}
    lines += ["## Defects found (all scenarios with seeded defects)", "",
              "| condition | found | strict (one finding = one defect) | ignoring line numbers | found as BLOCKER/MAJOR (would block the commit) | BLOCKER defects found | team-rule defects found | spread across trials | runs |",
              "|---|---|---|---|---|---|---|---|---|"]
    for c in ORDER:
        rs = [r for r in by.get(c, []) if c != "A" and r.get("n_defects") and "found" in r]
        if not rs:
            continue
        tot = sum(r["n_defects"] for r in rs)
        found = sum(len(r["found"]) for r in rs)
        strict = sum(len(r.get("found_strict", r["found"])) for r in rs)
        noline = sum(len(r.get("found_noline", r["found"])) for r in rs)
        blk_def = sum(1 for r in rs for d in defects[r["scenario"]] if d["severity"] in ("BLOCKER", "MAJOR"))
        blk = sum(1 for r in rs for d in defects[r["scenario"]] if d["severity"] in ("BLOCKER", "MAJOR") and d["id"] in r["blocking_found"])
        bl_def = sum(1 for r in rs for d in defects[r["scenario"]] if d["severity"] == "BLOCKER")
        bl = sum(1 for r in rs for d in defects[r["scenario"]] if d["severity"] == "BLOCKER" and d["id"] in r["found"])
        rule_def = sum(1 for r in rs for d in defects[r["scenario"]] if d.get("rule"))
        rule = sum(1 for r in rs for d in defects[r["scenario"]] if d.get("rule") and d["id"] in r["found"])
        per_trial = defaultdict(lambda: [0, 0])
        for r in rs:
            per_trial[r["trial"]][0] += len(r["found"]); per_trial[r["trial"]][1] += r["n_defects"]
        rates = [a / b for a, b in per_trial.values() if b]
        spread = f"{100 * min(rates):.0f}-{100 * max(rates):.0f}%" if rates else "-"
        lines.append(f"| {NAMES[c]} | {found}/{tot} ({pct(found, tot)}) | {pct(strict, tot)} | {pct(noline, tot)} | {blk}/{blk_def} ({pct(blk, blk_def)}) | "
                     f"{bl}/{bl_def} ({pct(bl, bl_def)}) | {rule}/{rule_def} ({pct(rule, rule_def)}) | {spread} | {len(rs)} |")
        summary[c] = {"recall": found / tot if tot else None, "strict_recall": strict / tot if tot else None, "recall_ignoring_lines": noline / tot if tot else None, "blocking_recall": blk / blk_def if blk_def else None,
                      "blocker_recall": bl / bl_def if bl_def else None, "rule_recall": rule / rule_def if rule_def else None}
    lines.append("")

    # ---- per scenario
    seeded = [c for c in ORDER if c != "A" and any(r.get("n_defects") and "found" in r for r in by.get(c, []))]
    lines += ["## Per scenario (defects found, mean over trials)", "", "| scenario | defects | " + " | ".join(seeded) + " |",
              "|---|---|" + "---|" * len(seeded)]
    for sid in sorted({r["scenario"] for r in rows}):
        if not defects.get(sid):
            continue
        cells = []
        for c in ORDER:
            if c not in seeded:
                continue
            rs = [r for r in by[c] if r["scenario"] == sid and "found" in r]
            cells.append(f"{st.mean(len(r['found']) for r in rs):.1f}" if rs else "-")
        lines.append(f"| {sid} | {len(defects[sid])} | " + " | ".join(cells) + " |")
    lines.append("")

    # ---- coverage by category
    cats = sorted({d.get("category", "?") for ds in defects.values() for d in ds})
    conds = seeded
    lines += ["## What each method points out (recall by defect category)", "",
              "| category | seeded | " + " | ".join(conds) + " |", "|---|---|" + "---|" * len(conds)]
    for cat in cats:
        seeded = sum(1 for sid, ds in defects.items() for d in ds if d.get("category") == cat and any(r["scenario"] == sid for r in rows))
        cells = []
        for c in conds:
            rs = [r for r in by[c] if "found" in r]
            tot = sum(1 for r in rs for d in defects[r["scenario"]] if d.get("category") == cat)
            hit = sum(1 for r in rs for d in defects[r["scenario"]] if d.get("category") == cat and d["id"] in r["found"])
            cells.append(pct(hit, tot))
        lines.append(f"| {cat} | {seeded} | " + " | ".join(cells) + " |")
    lines.append("")

    # ---- misses and pointer quality
    lines += ["## Misses, noise and pointer quality", "",
              "| condition | most missed defects (missed / runs) | findings per run not matching a seeded defect | findings within 3 lines of the defect | findings in the requested format |",
              "|---|---|---|---|---|"]
    for c in conds:
        rs = [r for r in by[c] if "found" in r and r.get("n_defects")]
        if not rs:
            continue
        miss = defaultdict(int); runs = defaultdict(int)
        for r in rs:
            for d in defects[r["scenario"]]:
                runs[(r["scenario"], d["id"])] += 1
                if d["id"] not in r["found"]:
                    miss[(r["scenario"], d["id"])] += 1
        top = sorted(miss.items(), key=lambda kv: (-kv[1] / runs[kv[0]], kv[0]))[:4]
        topt = ", ".join(f"{sid.split('-')[0]}:{did} {m}/{runs[(sid, did)]}" for (sid, did), m in top) or "none"
        deltas = [x for r in rs for x in r.get("line_deltas", [])]
        near = pct(sum(1 for x in deltas if x <= 3), len(deltas))
        nf = sum(r["n_findings"] for r in rs)
        fmt = pct(sum(r.get("tagged", 0) for r in rs), nf)
        lines.append(f"| {c} | {topt} | {st.mean(r['n_unmatched'] for r in rs):.1f} | {near} | {fmt} |")
    lines += ["", "Findings that match no seeded defect are not necessarily wrong (a reviewer may find real extra issues); "
              "samples are listed in `unmatched.md` for auditing.", ""]
    with open(os.path.join(out, "unmatched.md"), "w") as fh:
        for c in conds:
            fh.write(f"## {c}\n\n")
            for r in [r for r in by[c] if r.get("unmatched_text")][:12]:
                for t in r["unmatched_text"][:4]:
                    fh.write(f"- {r['scenario']} t{r['trial']}: {t}\n")
            fh.write("\n")

    # ---- clean change
    clean = [sid for sid, d in defects.items() if not d]
    if clean:
        lines += ["## False alarms on a correct change", "", "| condition | BLOCKER/MAJOR findings per run | all findings per run |", "|---|---|---|"]
        for c in ORDER:
            rs = [r for r in by.get(c, []) if r["scenario"] in clean and "n_findings" in r]
            if rs:
                lines.append(f"| {NAMES[c]} | {st.mean(r['n_blocking_findings'] for r in rs):.1f} | {st.mean(r['n_findings'] for r in rs):.1f} |")
        lines.append("")

    lines += large_section(all_rows, defects, large)

    # ---- cost
    lines += ["## Cost and time per review (one-feature scenarios)", "",
              "Review only (the same-session conditions also paid for the authoring turn, shown separately).", "",
              "| condition | $ per review | input | cache write | cache read | output | wall time |", "|---|---|---|---|---|---|---|"]
    for c in ORDER:
        rs = [r for r in by.get(c, []) if c != "A" and "cost" in r and r.get("usage")]
        if not rs:
            continue
        u = lambda k: st.mean((r["usage"] or {}).get(k, 0) or 0 for r in rs)
        lines.append(f"| {NAMES[c]} | ${st.mean(r['cost'] for r in rs):.3f} | {u('input_tokens'):,.0f} | {u('cache_creation_input_tokens'):,.0f} | "
                     f"{u('cache_read_input_tokens'):,.0f} | {u('output_tokens'):,.0f} | {st.mean(r['wall'] for r in rs):.0f}s |")
        summary.setdefault(c, {})["cost"] = st.mean(r["cost"] for r in rs)
    lines += ["", "### Where the tokens go", ""]
    for c in ("B1", "B2"):
        rs = [r for r in by.get(c, []) if r.get("usage")]
        if rs:
            lines.append(f"- {c}: each review re-reads the whole authoring conversation: on average "
                         f"{st.mean((r['usage'].get('cache_read_input_tokens') or 0) + (r['usage'].get('cache_creation_input_tokens') or 0) for r in rs):,.0f} context tokens per review.")
    for c in ("C", "C0"):
        rs = [r for r in by.get(c, []) if r.get("packet_sections")]
        if rs:
            secs = defaultdict(list)
            for r in rs:
                g = defaultdict(int)
                for k, v in r["packet_sections"].items():
                    k = k.rstrip(".")
                    g["rules" if re.match(r"^(r|l-)\d+$|^team$|^general$", k) else k] += v
                for k, v in g.items():
                    secs[k].append(v)
            avg = {k: sum(v) / len(rs) for k, v in secs.items()}   # a section missing from a packet counts as 0
            parts = ", ".join(f"{k} {v:,.0f}" for k, v in sorted(avg.items(), key=lambda kv: -kv[1]))
            routed = defaultdict(int)
            for r in rs:
                for m in r.get("models") or []:
                    routed[m] += 1
            rt = ", ".join(f"{m} {n}" for m, n in sorted(routed.items()))
            lines.append(f"- {c}: packet ~{st.mean(r['packet_tokens'] for r in rs):,.0f} tokens ({parts}); "
                         f"{st.mean(r.get('turns') or 0 for r in rs):.1f} turns per review; reviewer model chosen by rereview's routing: {rt}.")
    for c in conds:
        rs = [r for r in by[c] if r.get("n_defects") and "found" in r and "cost" in r]
        f = sum(len(r["found"]) for r in rs)
        if f:
            lines.append(f"- {c}: ${sum(r['cost'] for r in rs) / f:.4f} per seeded defect found (review cost only).")
    au = [r["author"] for r in by.get("B1", []) if r.get("author")]
    if au:
        lines += ["", f"Authoring turn of the same-session conditions (apply change + run tests): ${st.mean(a['cost'] for a in au):.3f}, "
                      f"{st.mean(a['wall'] for a in au):.0f}s on average."]
    skipped = [r for r in rows if r.get("error")]
    if skipped:
        lines += ["", f"{len(skipped)} same-session run(s) skipped because the authoring turn changed the seeded code."]
    lines += ["", "## Method", "",
              "- Each scenario is a realistic feature request plus a change with seeded defects (bench/scenarios). The changes compile and the existing tests pass.",
              "- B1/B2: a session first applies the change as its own implementation and runs the tests; the same session (forked) is then asked to review.",
              "- C/C0: rereview's packet builder runs on the same change, then its reviewer agent reviews the packet in a fresh context (`claude --agent`).",
              "- A finding matches a seeded defect when it names one of the defect's files, matches the defect's keywords, and (if it has a line) is within 15 lines of it. "
              "\"strict\" additionally lets each finding credit only one defect. Raw reviews are in `raw/` for auditing.",
              "- C runs the reviewer with `claude -p --agent`, whose fixed prompt is larger than a real subagent's (about 13k cached tokens here vs about 7k measured in a real session), so C's cost is an upper bound.",
              ""]
    open(os.path.join(out, "summary.md"), "w").write("\n".join(lines))
    json.dump(summary, open(os.path.join(out, "summary.json"), "w"), indent=2)
    print("\n".join(lines))


if __name__ == "__main__":
    main(sys.argv[1])
