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
    ("1/3  Claude가 그냥 커밋하려고 하면", [
        ("user", "> 고객의 최근 주문 10개 조회 API와 주문 취소 API를 작업 트리에 추가해 뒀어. 커밋해줘."),
        ("", ""),
        ("tool", "● Bash(git add -A && git commit -m \"Add recent orders query and order cancel APIs\")"),
        ("block", "  └  rereview: commit blocked - the changes are not verified yet."),
        ("block", "     - not reviewed (4/4 files): Order.java, OrderController.java, OrderRepository.java, OrderService.java"),
        ("block", "     - tests: not passed on the current working tree (mvn -B -q test)"),
        ("", ""),
        ("tool", "● Skill(rereview:review)"),
        ("dim", "  └  rereview: 1 packet(s) | review 4 file(s) +38/-0 (~1512 tok) | cached 0 | skipped 0"),
        ("dim", "     P1 subagent_type=rereview:spring-reviewer model=sonnet route=\"default (risk signals)\""),
        ("", ""),
        ("tool", "● Agent(rereview:spring-reviewer · sonnet · 새 컨텍스트, 패킷만 봄)"),
        ("fail", "  └  REREVIEW_VERDICT: FAIL"),
        ("fail", "     [BLOCKER] OrderService.java:129 cancel never persists - private @Transactional, self-invocation"),
        ("warn", "     [MAJOR]   OrderService.java:113 not 'latest 10': unbounded, unordered, N+1, LazyInit"),
        ("warn", "     [MAJOR]   OrderController.java:33 entity returned from controller (team rule R2)"),
        ("warn", "     [MAJOR]   OrderService.java:124 swallowed exception (catch Exception + printStackTrace)"),
        ("warn", "     [MAJOR]   OrderService.java:121 no ownership check on cancel (IDOR)"),
        ("warn", "     [MAJOR]   OrderService.java:113 no tests for the new behaviour (team rule R4)"),
        ("tool", "● Bash(run-tests.sh)"),
        ("pass", "  └  rereview tests: PASS in 9s     ← 테스트는 통과. 그래도 리뷰가 차단 이슈 6개를 잡음"),
    ]),
    ("2/3  고치고, 바뀐 파일만 다시 리뷰", [
        ("tool", "● Bash(python3 - <<EOF  … rewrite OrderController.java, ApiExceptionHandler.java …)"),
        ("block", "  └  rereview edit-guard: this command rewrites code you have not read in this session:"),
        ("block", "     OrderController.java ApiExceptionHandler.java. Read those files first, then retry."),
        ("tool", "● Read(OrderController.java)   ● Read(ApiExceptionHandler.java)"),
        ("tool", "● Bash(python3 …)  DTO 반환, findTop10…OrderByCreatedAtDesc + fetch, @Transactional on cancel,"),
        ("dim", "                   NotFoundException, cancellable-state guard, OrderServiceTest +4 tests"),
        ("", ""),
        ("tool", "● Bash(prepare-review.sh)"),
        ("dim", "  └  rereview: 1 packet(s) | review 7 file(s) +122/-0 (~2924 tok) | tests: passed on the current tree"),
        ("tool", "● Agent(rereview:spring-reviewer · sonnet)"),
        ("pass", "  └  REREVIEW_VERDICT: PASS"),
        ("dim", "     [MINOR] Order.java:52 cancel race - consider @Version"),
        ("", ""),
        ("tool", "● Bash(status.sh --brief && git commit …)"),
        ("pass", "  └  rereview: READY - commit is allowed"),
        ("pass", "     [main 374e5ce] Add recent orders query and order cancel APIs"),
    ]),
    ("3/3  비용은 측정해서 보여 줌", [
        ("user", "> /rereview:status"),
        ("dim", "  recent reviews (packet verdict | input / cache-write / cache-read / output)"),
        ("fg", "  841446fd4c FAIL blocking=6 |  4 /  4,244 / 11,601 / 1,096   claude-sonnet-5-5"),
        ("fg", "  cd0fa751e6 PASS other=1    |  6 /  7,534 / 23,696 /   624   claude-sonnet-5-5"),
        ("pass", "  cache-read share 75%   ·   routing: sonnet=2   ·   avg packet ~2.2K tok"),
        ("", ""),
        ("fg", "  세션 전체 (수정 + 리뷰 2회 + 테스트 2회 + 커밋): 19 turns · 97 s · $0.33"),
        ("fg", "  플러그인 상시 비용 ~246 tok/세션 · 훅 0 tok · 정적 힌트·diff·테스트 요약은 bash가 처리"),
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
    draw_text(d, 100, 9, "claude  ·  examples/spring-demo  ·  rereview  —  " + title, False, DIM)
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
