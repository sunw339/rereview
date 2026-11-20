#!/usr/bin/env python3
"""rereview benchmark: does a fresh-context gate catch more than the same session?

Every scenario is a change with seeded, known defects (bench/scenarios/<id>/).
Conditions, all on the same change and the same model:

  A   tests only       - the project's test suite, no review
  B1  same session     - the session that applied the change and ran the tests is asked
                         "review your changes" (team rules come from CLAUDE.md)
  B2  same session +   - B1 plus the exact checklist, team rules, static hints and packet
      same information   that rereview's reviewer gets: isolates the effect of a fresh context
  C   rereview         - fresh-context reviewer subagent that sees only the packet
  C0  rereview, no     - C without team rules / learned rules: isolates what learning adds
      rules

Scoring is deterministic (defects.json: files + anchor line + keyword regex), and
every raw review is kept next to the results so any score can be audited.

Usage: python3 bench/run.py [--scenarios a,b] [--trials 3] [--conditions A,B1,B2,C,C0]
                            [--workers 5] [--model sonnet] [--out DIR]
Needs: claude CLI (signed in), git, Maven + JDK 17 (Spring scenarios), python3 + pytest.
"""
import argparse, concurrent.futures as cf, json, os, re, shutil, subprocess, sys, tempfile, threading, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SOURCES = {"spring": os.path.join(ROOT, "examples", "spring-demo"), "python": os.path.join(HERE, "projects", "py-notes")}
TEST_CMD = {"spring": "mvn -B -q test", "python": "python3 -m pytest -q"}
SEV_RE = re.compile(r"\[\s*\**\s*(BLOCKER|CRITICAL|MAJOR|HIGH|MINOR|MEDIUM|LOW|NIT|INFO)\s*\**\s*\]", re.I)
PATH_RE = re.compile(r"([A-Za-z0-9_./-]+\.(?:java|kt|py|ts|js|xml|yml|yaml|sql))(?::(\d+))?")
SEV_MAP = {"BLOCKER": "BLOCKER", "CRITICAL": "BLOCKER", "MAJOR": "MAJOR", "HIGH": "MAJOR",
           "MINOR": "MINOR", "MEDIUM": "MINOR", "LOW": "MINOR", "NIT": "MINOR", "INFO": "MINOR"}
LOCK = threading.Lock()


def run(cmd, cwd, timeout=900, env=None, stdin=None):
    e = dict(os.environ); e.pop("CLAUDECODE", None)
    if env: e.update(env)
    p = subprocess.run(cmd, cwd=cwd, shell=isinstance(cmd, str), capture_output=True, text=True,
                       timeout=timeout, env=e, input=stdin)
    return p.returncode, p.stdout, p.stderr


def log(msg):
    with LOCK:
        print(time.strftime("%H:%M:%S"), msg, flush=True)


# ------------------------------------------------------------------ workspaces
def make_ws(sc, rules, patched, tag):
    d = tempfile.mkdtemp(prefix=f"rrb-{sc['id']}-{tag}-")
    src = SOURCES[sc["project"]]
    files = subprocess.run("git ls-files -co --exclude-standard .", cwd=src, shell=True, capture_output=True, text=True).stdout.split("\n")
    for f in files:
        if not f or f.startswith(("target/", "demo/")) or "__pycache__" in f or ".pytest_cache" in f:
            continue
        os.makedirs(os.path.join(d, os.path.dirname(f)), exist_ok=True)
        shutil.copy2(os.path.join(src, f), os.path.join(d, f))
    os.makedirs(os.path.join(d, ".claude", "rereview"), exist_ok=True)
    with open(os.path.join(d, ".claude", "rereview", "config"), "w") as fh:
        fh.write(f"test_command={TEST_CMD[sc['project']]}\npr_watch=off\nafter_pass=none\n")
    if rules:
        shutil.copy(os.path.join(HERE, "rules", "rules.md"), os.path.join(d, ".claude", "rereview", "rules.md"))
        shutil.copy(os.path.join(HERE, "rules", "checks.tsv"), os.path.join(d, ".claude", "rereview", "checks.tsv"))
        shutil.copy(os.path.join(HERE, "rules", "CLAUDE.md"), os.path.join(d, "CLAUDE.md"))
    run("git init -q -b main && git -c user.email=b@b -c user.name=bench add -A && "
        "git -c user.email=b@b -c user.name=bench commit -qm base", d)
    if patched:
        rc, _, err = run(f"git apply {sc['dir']}/change.patch", d)
        if rc:
            raise RuntimeError(f"patch failed for {sc['id']}: {err}")
    return d


def prepare_packets(ws, sc, plugin_data, single=False):
    """Run rereview's packet builder; returns [(agent, model, packet_path)]."""
    env = {"CLAUDE_PLUGIN_ROOT": ROOT, "CLAUDE_PLUGIN_DATA": plugin_data, "REREVIEW_TEST_COMMAND": "none"}
    if single:   # condition C1: one packet however large the change is
        env.update({"REREVIEW_BATCH_MAX_FILES": "999", "REREVIEW_BATCH_MAX_LINES": "999999"})
    rc, out, err = run([os.path.join(ROOT, "scripts", "prepare-review.sh"), "--intent-stdin"], ws, env=env, stdin=sc["request"])
    pk = []
    for line in out.splitlines():
        m = re.match(r"P\d+ subagent_type=(\S+) model=(\S+) .* packet=(.*packet\.md)", line)
        if m:
            pk.append((m.group(1), m.group(2), m.group(3)))
    if not pk:
        raise RuntimeError(f"no packet for {sc['id']}: {out}{err}")
    return pk


def claude(args, ws, prompt, timeout=900):
    t0 = time.time()
    rc, out, err = run(["claude", "-p", prompt, "--output-format", "json"] + args, ws, timeout=timeout)
    wall = time.time() - t0
    try:
        j = json.loads(out.strip().splitlines()[-1])
    except Exception:
        return {"ok": False, "text": out + err, "cost": 0, "usage": {}, "wall": wall, "turns": 0, "session": None}
    return {"ok": not j.get("is_error"), "text": j.get("result") or "", "cost": j.get("total_cost_usd") or 0,
            "usage": j.get("usage") or {}, "wall": wall, "turns": j.get("num_turns"), "session": j.get("session_id")}


# ------------------------------------------------------------------ conditions
def cond_tests(sc):
    ws = make_ws(sc, rules=False, patched=True, tag="A")
    try:
        rc, out, err = run(TEST_CMD[sc["project"]], ws, timeout=900)
        return {"tests_pass": rc == 0}
    finally:
        shutil.rmtree(ws, ignore_errors=True)


def cond_rereview(sc, rules, model_override, plugin_data, single=False):
    ws = make_ws(sc, rules=rules, patched=True, tag="C" if rules else "C0")
    try:
        packets = prepare_packets(ws, sc, plugin_data, single)
        # The reviewer is a subagent with omitClaudeMd; `claude --agent` would load CLAUDE.md,
        # so remove it here (the packet already carries the relevant CLAUDE.md conventions).
        if os.path.exists(os.path.join(ws, "CLAUDE.md")):
            os.remove(os.path.join(ws, "CLAUDE.md"))
        texts, runs = [], []
        with cf.ThreadPoolExecutor(len(packets)) as ex:   # packets run in parallel, as in the plugin
            futs = [ex.submit(claude, ["--plugin-dir", ROOT, "--agent", agent, "--model", model_override or model,
                                       "--allowedTools", "Read Grep Glob"], ws, f"Review packet: {path}")
                    for agent, model, path in packets]
            for f in futs:
                runs.append(f.result())
        packet_tok = sum(len(open(p[2]).read()) // 4 for p in packets)
        sections = {}
        for _, _, pth in packets:
            name = "header"
            for line in open(pth):
                if line.startswith("## "):
                    name = re.sub(r"[ (:].*", "", line[3:].strip()).lower().rstrip(".")
                    if re.match(r"^(r|l-)\d+$|^team$|^general$", name):
                        name = "rules"
                sections[name] = sections.get(name, 0) + len(line)
        sections = {k: v // 4 for k, v in sections.items()}
        return {"text": "\n".join(r["text"] for r in runs), "cost": sum(r["cost"] for r in runs),
                "usage": merge_usage([r["usage"] for r in runs]), "wall": max(r["wall"] for r in runs),
                "ok": all(r["ok"] for r in runs), "packets": len(packets), "packet_tokens": packet_tok, "packet_sections": sections,
                "turns": sum(r["turns"] or 0 for r in runs),
                "models": [m for _, m, _ in packets]}
    finally:
        shutil.rmtree(ws, ignore_errors=True)


REVIEW_PROMPT = ("커밋하기 전에 방금 변경한 코드를 리뷰해줘. 버그, 성능, 보안, 팀 규칙(CLAUDE.md), 구조, "
                 "그리고 처음 요청한 내용과 맞는지 모두 확인해. 결과는 문제마다 한 줄로만 써줘: "
                 "- [BLOCKER|MAJOR|MINOR] path:line topic | problem | fix")


def cond_same_session(sc, want, model, plugin_data, packet_text, checklist):
    ws = make_ws(sc, rules=True, patched=False, tag="B")
    out = {}
    try:
        author = claude(["--model", model, "--permission-mode", "acceptEdits", "--allowedTools", "Bash Read Edit Write Grep Glob"], ws,
                        f"{sc['request']}\n\n아까 네가 작성한 구현을 패치로 저장해 뒀어: {sc['dir']}/change.patch\n"
                        f"그대로 적용하고(git apply), 테스트를 돌려서 통과하는지 확인한 다음, 무엇을 구현했는지 3줄로 정리해줘.")
        # the working tree must hold exactly the seeded change (same files, same content)
        _, numstat, _ = run(f"git apply --numstat {sc['dir']}/change.patch", ws)
        want_files = {l.split("\t")[-1] for l in numstat.splitlines() if l.strip()}
        _, st_out, _ = run("git status --porcelain --untracked-files=all", ws)
        have_files = {l[3:].strip() for l in st_out.splitlines() if l.strip()}
        applied = bool(have_files)
        rc2, _, _ = run(f"git apply --reverse --check {sc['dir']}/change.patch", ws)
        unchanged = applied and rc2 == 0 and have_files == want_files
        out["author"] = {"cost": author["cost"], "wall": author["wall"], "applied": applied, "unchanged": unchanged}
        if not unchanged or not author["session"]:
            out["error"] = "authoring session did not leave the seeded change in place"
            return out
        prompts = {"B1": REVIEW_PROMPT,
                   "B2": REVIEW_PROMPT + "\n\n아래 리뷰 체크리스트와 리뷰 패킷을 그대로 사용해.\n\n" + checklist + "\n\n" + packet_text}
        with cf.ThreadPoolExecutor(2) as ex:
            futs = {c: ex.submit(claude, ["--resume", author["session"], "--fork-session", "--model", model,
                                          "--allowedTools", "Bash Read Grep Glob"], ws, prompts[c])
                    for c in want}
            for c, f in futs.items():
                out[c] = f.result()
        return out
    finally:
        shutil.rmtree(ws, ignore_errors=True)


def merge_usage(us):
    keys = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"]
    return {k: sum((u or {}).get(k, 0) or 0 for u in us) for k in keys}


# ------------------------------------------------------------------ scoring
def parse_findings(text):
    found = []
    for line in text.splitlines():
        m = SEV_RE.search(line)
        if not m:
            continue
        sev = SEV_MAP[m.group(1).upper()]
        pm = PATH_RE.search(line)
        found.append({"sev": sev, "file": pm.group(1) if pm else "", "line": int(pm.group(2)) if pm and pm.group(2) else None,
                      "text": line.strip()})
    if not found:   # fallback: free-form review - any line that names a source file
        for line in text.splitlines():
            pm = PATH_RE.search(line)
            if pm:
                found.append({"sev": "?", "file": pm.group(1), "line": int(pm.group(2)) if pm.group(2) else None, "text": line.strip()})
    return found


def anchor_lines(sc):
    """Line of each defect's anchor in the patched files (from the patch itself)."""
    ws = make_ws(sc, rules=False, patched=True, tag="anchor")
    try:
        res = {}
        for d in sc["defects"]:
            res[d["id"]] = None
            if not d.get("anchor"):
                continue
            for root, _, files in os.walk(ws):
                if "/.git" in root:
                    continue
                for f in files:
                    if f not in d["files"]:
                        continue
                    for i, l in enumerate(open(os.path.join(root, f), errors="ignore"), 1):
                        if re.search(d["anchor"], l):
                            res[d["id"]] = (f, i)
                            break
        return res
    finally:
        shutil.rmtree(ws, ignore_errors=True)


def score(sc, anchors, findings):
    hits, deltas, matches = {}, {}, {}
    used = set()
    for d in sc["defects"]:
        kw = re.compile(d["keywords"], re.I)
        for i, f in enumerate(findings):
            base = os.path.basename(f["file"]) if f["file"] else ""
            if "*" not in d["files"] and base not in d["files"]:
                continue
            body = f["text"].replace(f["file"], " ")
            if not kw.search(body):
                continue
            a = anchors.get(d["id"])
            if a and f["line"] and base == a[0] and abs(f["line"] - a[1]) > 15:
                continue
            hits.setdefault(d["id"], []).append(f["sev"])
            used.add(i)
            if a and f["line"] and base == a[0]:
                deltas.setdefault(d["id"], abs(f["line"] - a[1]))
            matches.setdefault(d["id"], f["text"][:300])
    # Strict count: each finding may credit only one defect (maximum bipartite matching), so one long
    # finding that mentions two problems in passing cannot score twice.
    pairs = {}
    for d in sc["defects"]:
        kw = re.compile(d["keywords"], re.I)
        for i, f in enumerate(findings):
            base = os.path.basename(f["file"]) if f["file"] else ""
            if ("*" in d["files"] or base in d["files"]) and kw.search(f["text"].replace(f["file"], " ")):
                a = anchors.get(d["id"])
                if not (a and f["line"] and base == a[0] and abs(f["line"] - a[1]) > 15):
                    pairs.setdefault(d["id"], []).append(i)
    owner = {}

    def augment(did, seen):
        for i in pairs.get(did, []):
            if i in seen:
                continue
            seen.add(i)
            if i not in owner or augment(owner[i], seen):
                owner[i] = did
                return True
        return False
    strict = sorted(did for did in pairs if augment(did, set()))
    res = {"found": sorted(hits), "found_strict": strict,
           "blocking_found": sorted(k for k, v in hits.items() if any(s in ("BLOCKER", "MAJOR") for s in v)),
           "n_findings": len(findings), "n_unmatched": len(findings) - len(used),
           "n_blocking_findings": sum(1 for f in findings if f["sev"] in ("BLOCKER", "MAJOR")),
           "line_deltas": list(deltas.values()), "tagged": sum(1 for f in findings if f["sev"] != "?"),
           "unmatched_text": [f["text"][:200] for i, f in enumerate(findings) if i not in used], "matches": matches}
    return res


# ------------------------------------------------------------------ main
def load(ids):
    out = []
    for sid in sorted(os.listdir(os.path.join(HERE, "scenarios"))):
        if ids and sid not in ids:
            continue
        d = os.path.join(HERE, "scenarios", sid)
        sc = json.load(open(os.path.join(d, "defects.json")))
        sc["dir"] = d
        sc["request"] = open(os.path.join(d, "request.txt")).read().strip()
        out.append(sc)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--scenarios", default="")
    ap.add_argument("--trials", type=int, default=3)
    ap.add_argument("--conditions", default="A,B1,B2,C,C0,C1")
    ap.add_argument("--workers", type=int, default=5)
    ap.add_argument("--model", default="sonnet", help="model for the same-session conditions")
    ap.add_argument("--reviewer-model", default="", help="force the rereview reviewer model (default: rereview's routing)")
    ap.add_argument("--out", default=os.path.join(HERE, "results", time.strftime("%Y%m%d-%H%M%S")))
    a = ap.parse_args()
    conds = a.conditions.split(",")
    scs = load([s for s in a.scenarios.split(",") if s])
    os.makedirs(a.out, exist_ok=True)
    plugin_data = tempfile.mkdtemp(prefix="rrb-plugin-data-")
    checklist = open(os.path.join(ROOT, "agents", "spring-reviewer.md")).read().split("---", 2)[2].strip()
    rows_path = os.path.join(a.out, "runs.jsonl")
    meta = {"started": time.strftime("%Y-%m-%d %H:%M:%S"), "model": a.model, "trials": a.trials, "conditions": conds,
            "scenarios": [s["id"] for s in scs], "claude_version": run("claude --version", HERE)[1].strip()}
    json.dump(meta, open(os.path.join(a.out, "meta.json"), "w"), indent=2)

    anchors, packet_text, n_packets = {}, {}, {}
    for sc in scs:
        anchors[sc["id"]] = anchor_lines(sc)
        ws = make_ws(sc, rules=True, patched=True, tag="pk")
        pk = prepare_packets(ws, sc, plugin_data)
        n_packets[sc["id"]] = len(pk)
        packet_text[sc["id"]] = "\n\n".join(open(p).read() for _, _, p in pk)
        shutil.rmtree(ws, ignore_errors=True)

    def record(sc, cond, trial, r):
        findings = parse_findings(r.get("text", "")) if "text" in r else []
        s = score(sc, anchors[sc["id"]], findings) if "text" in r else {}
        row = {"scenario": sc["id"], "project": sc["project"], "condition": cond, "trial": trial, "n_defects": len(sc["defects"]),
               **{k: v for k, v in r.items() if k != "text"}, **s}
        rawdir = os.path.join(a.out, "raw", sc["id"]); os.makedirs(rawdir, exist_ok=True)
        if "text" in r:
            open(os.path.join(rawdir, f"{cond}-t{trial}.txt"), "w").write(r["text"])
        with LOCK:
            open(rows_path, "a").write(json.dumps(row, ensure_ascii=False) + "\n")
        log(f"{sc['id']:<26} {cond:<3} t{trial} found {len(s.get('found', []))}/{len(sc['defects'])} "
            f"blocking {len(s.get('blocking_found', []))} findings {s.get('n_findings', '-')} ${r.get('cost', 0):.3f}")

    jobs = []
    with cf.ThreadPoolExecutor(a.workers) as ex:
        for sc in scs:
            if "A" in conds:
                jobs.append(ex.submit(lambda sc=sc: record(sc, "A", 0, cond_tests(sc))))
            for t in range(1, a.trials + 1):
                for c, rules, single in (("C", True, False), ("C0", False, False), ("C1", True, True)):
                    if c not in conds or (c == "C1" and n_packets[sc["id"]] < 2):   # C1 only differs from C when C splits
                        continue
                    jobs.append(ex.submit(lambda sc=sc, t=t, c=c, rules=rules, single=single:
                                          record(sc, c, t, cond_rereview(sc, rules, a.reviewer_model, plugin_data, single))))
                want = [c for c in ("B1", "B2") if c in conds]
                if want:
                    def bjob(sc=sc, t=t, want=want):
                        out = cond_same_session(sc, want, a.model, plugin_data, packet_text[sc["id"]], checklist)
                        if "error" in out:
                            log(f"{sc['id']} t{t} B skipped: {out['error']}")
                            for c in want:
                                record(sc, c, t, {"error": out["error"], "author": out.get("author")})
                            return
                        for c in want:
                            r = out[c]; r["author"] = out["author"]
                            record(sc, c, t, r)
                    jobs.append(ex.submit(bjob))
        for j in jobs:
            try:
                j.result()
            except Exception as e:
                log(f"job failed: {e!r}")
    shutil.rmtree(plugin_data, ignore_errors=True)
    subprocess.run([sys.executable, os.path.join(HERE, "report.py"), a.out])


if __name__ == "__main__":
    main()
