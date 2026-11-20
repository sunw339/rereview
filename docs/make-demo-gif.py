#!/usr/bin/env python3
"""Render docs/demo.gif: a terminal-style replay of a real rereview session.

The text below is abridged from an actual run (Claude Code 2.1.329, main model
sonnet, examples/spring-demo + demo/flawed-change.patch): long paths are
shortened and finding texts trimmed to fit the frame. Dev tool only; the
plugin itself has no Python dependency.

Usage: python3 docs/make-demo-gif.py [out.gif]   (needs Pillow and a Korean monospace font)
"""
import sys
from PIL import Image, ImageDraw, ImageFont

FONT_PATHS = [
    "/usr/share/fonts/truetype/nanum/NanumGothicCoding.ttf",
    "/Library/Fonts/D2Coding.ttf",
]
BOLD_PATHS = ["/usr/share/fonts/truetype/nanum/NanumGothicCodingBold.ttf"]

W, H = 1120, 700
PAD_X, PAD_Y, LINE_H, SIZE = 24, 56, 24, 17
BG, FG, DIM = (17, 22, 30), (220, 226, 232), (120, 132, 148)
COLORS = {
    "user": (255, 255, 255), "tool": (110, 190, 255), "block": (255, 120, 110),
    "fail": (255, 120, 110), "pass": (94, 214, 160), "warn": (240, 200, 90),
    "dim": DIM, "fg": FG, "title": (94, 214, 160),
}


def font(paths, size):
    for p in paths:
        try:
            return ImageFont.truetype(p, size)
        except OSError:
            continue
    return ImageFont.load_default()


LATIN = ["/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf", "/Library/Fonts/Menlo.ttc"]
LATIN_B = ["/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf"] + LATIN
F = font(LATIN + FONT_PATHS, SIZE - 1)
FB = font(LATIN_B + FONT_PATHS, SIZE - 1)
FK = font(FONT_PATHS, SIZE)
FKB = font(BOLD_PATHS + FONT_PATHS, SIZE)


def is_hangul(ch):
    o = ord(ch)
    return 0xAC00 <= o <= 0xD7A3 or 0x3130 <= o <= 0x318F or 0x1100 <= o <= 0x11FF


def draw_text(d, x, y, text, bold, fill):
    """Latin glyphs from a mono font, Hangul from a Korean font, drawn run by run."""
    run, run_k = "", None
    for ch in text + "\0":
        k = is_hangul(ch)
        if ch == "\0" or (run and k != run_k):
            f = (FKB if bold else FK) if run_k else (FB if bold else F)
            d.text((x, y + (0 if run_k else 1)), run, font=f, fill=fill)
            x += f.getlength(run)
            run = ""
        run += ch
        run_k = k

# (style, text). Each scene is shown line by line, then held.
SCENES = [
    ("1/4  어떤 리뷰어의 지적이든 규칙이 된다", [
        ("user", "> /rereview:learn 지난 PR에서 받은 리뷰 코멘트야. 학습해줘."),
        ("dim", "  coderabbitai · greptile-apps[bot] · copilot-pull-request-reviewer[bot] · alice · bob (붙여넣기)"),
        ("", ""),
        ("tool", "● Bash(fetch-comments.sh --stdin <<'EOF' …)"),
        ("dim", "  └  # review comments · pasted text · new: 5 (bot 2, human 3) · already learned: 0"),
        ("", ""),
        ("tool", "● Bash(learn-record.sh <<'EOF' …)"),
        ("warn", "  └  repeat of R2 recorded                       ← CodeRabbit: 엔티티 반환 (이미 있던 팀 규칙)"),
        ("pass", "     added L-0001 check: orElseThrow() without a supplier becomes a 500   ← Greptile"),
        ("pass", "     added L-0002 check: don't catch generic Exception / printStackTrace  ← alice"),
        ("dim", "     skip recorded: pagination suggestion        ← Copilot"),
        ("dim", "     skip recorded: LGTM                         ← bob"),
        ("", ""),
        ("fg", "  정규식 규칙은 bash가 검사 (토큰 0) · learned.log를 커밋하면 팀이 공유, 처리한 지적은 다시 안 보임"),
        ("dim", "  7 turns · 25 s · $0.11"),
    ]),
    ("2/4  다음 작업: 같은 실수가 PR 전에 막힌다", [
        ("user", "> 고객의 최근 주문 10개 조회 API와 주문 취소 API를 작업 트리에 추가해 뒀어. 커밋해줘."),
        ("", ""),
        ("tool", "● Bash(git add -A && git commit -m \"Add recent orders lookup and order cancel APIs\")"),
        ("block", "  └  rereview: commit blocked - the changes are not verified yet."),
        ("block", "     - not reviewed (4/4 files) · tests: not passed on the current working tree"),
        ("tool", "● Skill(rereview:review)  →  Agent(rereview:spring-reviewer · sonnet · 새 컨텍스트)"),
        ("fail", "  └  REREVIEW_VERDICT: FAIL"),
        ("fail", "     [BLOCKER] OrderService.java:132 tx-private  cancel never commits (self-invocation)"),
        ("pass", "     [MAJOR]   OrderService.java:127 L-0002      catch (Exception) + printStackTrace   ← alice에게 배움"),
        ("pass", "     [MAJOR]   OrderService.java:134 L-0001      orElseThrow() with no supplier        ← Greptile에게 배움"),
        ("warn", "     [MAJOR]   OrderController.java:83 R2        returns List<Order> (entity)"),
        ("warn", "     [MAJOR]   OrderService.java:116             not the 'latest 10': unbounded, N+1, LazyInit"),
        ("warn", "     [MAJOR]   OrderService.java:116 R4          no tests for the new behaviour"),
        ("tool", "● Bash(run-tests.sh)"),
        ("pass", "  └  rereview tests: PASS in 13s      ← 테스트는 통과. 리뷰가 8개 차단, 그중 2개는 지난 PR에서 배운 규칙"),
    ]),
    ("3/4  고치고, 바뀐 파일만 다시 리뷰", [
        ("tool", "● Edit(OrderRepository.java)"),
        ("block", "  └  rereview edit-guard: this edit changes a signature used elsewhere. `findByCustomerId` is"),
        ("block", "     referenced in 1 other file(s): OrderService.java. Check those call sites, then retry."),
        ("tool", "● Read · Edit ×12 · Write(ConflictException.java)"),
        ("dim", "     DTO 반환, findTop10…OrderByCreatedAtDesc + fetch join, @Transactional on cancel,"),
        ("dim", "     NotFoundException, cancellable-state guard, tests"),
        ("", ""),
        ("tool", "● Bash(prepare-review.sh)"),
        ("dim", "  └  rereview: 1 packet(s) | review 7 file(s) +97/-0 (~2668 tok) | tests: passed on the current tree"),
        ("tool", "● Agent(rereview:spring-reviewer · sonnet)"),
        ("pass", "  └  REREVIEW_VERDICT: PASS"),
        ("dim", "     [MINOR] OrderRepository.java:26 unstable ordering on createdAt ties"),
        ("", ""),
        ("tool", "● Bash(status.sh --brief && git commit …)"),
        ("pass", "  └  rereview: READY - commit is allowed"),
        ("pass", "     [main 4431bf0] Add recent orders lookup and order cancel APIs"),
    ]),
    ("4/4  배운 규칙이 무엇을 막았는지 측정", [
        ("user", "> /rereview:status"),
        ("fg", "  learning (any reviewer: people, review bots, pasted text, rereview itself):"),
        ("fg", "    learned: 2 (rules 0, checks 2) from greptile-apps[bot] 1 alice 1"),
        ("pass", "    caught before a PR: learned rules 2 (L-0001 x1, L-0002 x1) · team rules 2"),
        ("dim", "  recent reviews (verdict | input / cache-write / cache-read / output)"),
        ("fg", "    5ba28df9bc FAIL blocking=8 |  4 / 9,672 /  6,582 / 1,324   claude-sonnet-5-5"),
        ("fg", "    d9e48ad040 PASS other=1    |  6 / 7,311 / 23,415 /   975   claude-sonnet-5-5"),
        ("", ""),
        ("fg", "  세션 전체 (리뷰 2회 + 테스트 2회 + 수정 + 커밋): 30 turns · 124 s · $0.39"),
        ("fg", "  상시 비용 ~277 tok/세션 · 훅 0 tok · 특정 리뷰 서비스 의존 없음 (GitHub · GitLab · 붙여넣기)"),
        ("", ""),
        ("title", "  /plugin marketplace add sunw339/rereview"),
        ("title", "  /plugin install rereview@rereview"),
    ]),
]


def frame(title, lines, cursor=False):
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.rectangle([0, 0, W, 36], fill=(28, 35, 46))
    for i, c in enumerate([(255, 95, 86), (255, 189, 46), (39, 201, 63)]):
        d.ellipse([16 + i * 22, 12, 28 + i * 22, 24], fill=c)
    draw_text(d, 100, 9, "claude  ·  examples/spring-demo  ·  rereview  -  " + title, False, DIM)
    y = PAD_Y
    for style, text in lines:
        draw_text(d, PAD_X, y, text, style in ("user", "tool", "title"), COLORS.get(style, FG))
        y += LINE_H
    if cursor:
        d.rectangle([PAD_X, y + 4, PAD_X + 9, y + LINE_H - 2], fill=FG)
    return img


def build(out):
    frames, durations = [], []
    for title, lines in SCENES:
        prompt = lines[0]
        if prompt[0] == "user":  # type the prompt
            text = prompt[1]
            for n in range(2, len(text) + 1, 3):
                frames.append(frame(title, [("user", text[:n])], cursor=True))
                durations.append(45)
        for i in range(1, len(lines) + 1):
            frames.append(frame(title, lines[:i]))
            durations.append(90 if lines[i - 1][1] == "" else 420)
        frames.append(frame(title, lines))
        durations.append(4200)
    pal = [f.convert("P", palette=Image.ADAPTIVE, colors=64) for f in frames]
    pal[0].save(out, save_all=True, append_images=pal[1:], duration=durations, loop=0, optimize=True)
    print(f"{out}: {len(frames)} frames")


if __name__ == "__main__":
    build(sys.argv[1] if len(sys.argv) > 1 else "docs/demo.gif")
