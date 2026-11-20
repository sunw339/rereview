<p align="center"><img src=".claude-plugin/icon.png" width="96" alt="rereview icon"></p>

# rereview

**Claude Code가 쓴 코드는 새 컨텍스트의 리뷰와 테스트를 통과해야만 커밋됩니다.**
Fresh-context review + tests before Claude Code can commit. Spring/JPA built in, any language, token-frugal.

![rereview demo](docs/demo.gif)

## 설치

```text
/plugin marketplace add sunw339/rereview
/plugin install rereview@rereview
```

필요한 것: `bash`, `git`. 선택: `jq`(없으면 내장 awk 파서 사용), `gh`(PR 자동 생성). Node 의존성은 없습니다.
Windows는 Git Bash가 있어야 훅이 실행됩니다.

## 왜 만들었나

- **같은 세션 리뷰는 편향됩니다.** 코드를 쓴 세션에서 "리뷰해줘"나 `/code-review`를 돌리면 작성 맥락에 끌려가서 문제를 놓칩니다. 그래서 매번 새 세션을 열어 리뷰를 돌려야 했습니다.
- **같은 지적을 반복해서 받습니다.** 성능 문제, 팀 규칙 위반, Greptile 같은 리뷰 봇의 지적이 매번 다시 나옵니다.
- **사람이 기억해야 했습니다.** "리뷰했나? 테스트 돌렸나?"를 매번 확인해야 했습니다.

rereview는 이 과정을 **훅으로 강제**합니다. Claude가 `git commit`을 실행하면 커밋 게이트가 막습니다. 바뀐 파일이 그 내용 그대로 리뷰를 통과하고, 그 작업 트리에서 테스트가 통과해야 커밋이 허용됩니다.

## 동작 방식

```mermaid
flowchart LR
    A[Claude: git commit] -->|PreToolUse 훅| G{커밋 게이트}
    G -->|리뷰 안 된 파일 / 테스트 미통과| S[rereview:review 스킬]
    S --> P[prepare-review.sh<br/>diff, 정적 힌트, 팀 규칙,<br/>관련 파일, 모델 라우팅]
    P --> R[리뷰어 서브에이전트<br/>새 컨텍스트, 패킷만 봄]
    S --> T[run-tests.sh<br/>요약만 출력]
    R -->|SubagentStop 훅이 판정 기록| C[(내용 주소 캐시<br/>.git/rereview)]
    T -->|정확한 트리 지문 기록| C
    R -->|FAIL| F[Claude가 수정] --> P
    C --> G
    G -->|모두 통과| OK[커밋 허용] --> X[선택: push + PR]
```

1. **커밋 게이트** (`PreToolUse` Bash): 바뀐 파일 각각이 *현재 내용 그대로* 리뷰를 통과했는지(blob 해시 기준), 그리고 *지금 작업 트리*에서 테스트가 통과했는지 확인합니다. 하나라도 아니면 차단하고 다음 행동을 알려 줍니다.
2. **리뷰 스킬**: 스크립트가 리뷰가 필요한 파일만 패킷으로 묶습니다. 메인 에이전트는 서브에이전트에 **패킷 경로만** 넘깁니다. 자기 설명을 덧붙이지 않으니 편향이 없습니다.
3. **리뷰어 서브에이전트**: 대화 기록 없이 새 컨텍스트로 시작합니다. `Read/Grep/Glob`만 쓸 수 있고 최대 16턴입니다. 결과는 정해진 형식의 판정 블록으로 냅니다.
4. **판정 기록**: `SubagentStop` 훅이 하네스에서 리뷰어 답변을 직접 읽어 캐시에 씁니다. 메인 세션은 판정을 쓸 수 없고, `.git/rereview`는 Bash와 Edit 모두에서 접근이 막혀 있습니다.
5. **수정 전 가드** (`PreToolUse` Edit/Write와 Bash 쓰기):
   - 읽지 않은 코드를 고치려 하면 차단합니다.
   - 다른 파일에서 쓰는 시그니처를 바꾸면 차단하고, 메시지에 **호출부 목록**을 넣어 줍니다.
   - 처음 보는 디렉터리에 새 파일을 만들면 차단하고, **이웃 파일 목록**을 넣어 줍니다.
6. **선택: push와 PR**: `after_pass=pr`로 두거나 `/rereview:ship`을 실행하면, 게이트를 통과한 커밋만 push하고 리뷰 요약을 본문에 넣어 PR을 만듭니다.

## 규칙은 어디에 쓰나요?

| 위치 | 용도 | 커밋 |
|---|---|---|
| `.claude/rereview/rules.md` | 팀 규칙 | ✅ |
| `.claude/rereview/rules.local.md` | 이 저장소에서 나만 쓰는 규칙 | ❌ (gitignore) |
| `~/.claude/rereview/rules.md` | 모든 저장소에 적용할 내 규칙 | - |
| `.claude/rereview/checks.tsv` | 정규식으로 검사할 수 있는 규칙. bash가 실행하므로 **토큰 0** | ✅ |
| `.claude/rereview/config` | 모델, 차단 기준, 테스트 명령, push/PR 동작 | ✅ |

`/rereview:init`을 실행하면 위 파일이 템플릿으로 생성됩니다. 규칙 하나는 `## ` 섹션 하나입니다.

```markdown
## R2. API 응답은 DTO만, JPA 엔티티 금지
applies: **/*Controller.java, **/*Controller.kt
severity: major
엔티티를 그대로 반환하면 직렬화 중에 지연 로딩이 일어나고(N+1, LazyInitializationException) API가 스키마에 묶입니다.
```

`applies:` glob에 맞는 파일이 리뷰될 때만 그 규칙이 리뷰어에게 전달되므로, 규칙이 늘어나도 프롬프트가 커지지 않습니다.
PR에서 사람이나 Greptile, CodeRabbit 같은 봇에게 받은 지적은 `/rereview:learn <PR 번호>`로 규칙 후보로 바꿀 수 있습니다. 승인한 것만 추가됩니다. 같은 지적을 다시 받지 않게 하려는 기능입니다.

## 무엇을 리뷰하나

공통 관점(모든 언어)은 정확성, 보안, 성능, 팀 규칙, 구조와 확장성, **사용자 의도와의 일치**, 테스트입니다.

- **사용자 의도**: `UserPromptSubmit` 훅이 사용자의 실제 요청 문장을 저장해 패킷에 넣습니다. 메인 에이전트가 요약한 의도가 아니라 사용자의 원문입니다. 예를 들어 "최근 10개"를 요청했는데 전부 반환하면 MAJOR로 잡습니다.
- **Spring/JPA 프로파일** (`spring-reviewer`)
  - N+1과 지연 로딩: 루프나 직렬화 중의 lazy 접근, `@ManyToOne` 기본 EAGER, 컬렉션 fetch join과 페이징 조합, OSIV
  - `@Transactional` 경계: private 메서드나 self-invocation 프록시 우회, readOnly에서의 쓰기, checked 예외 롤백, 트랜잭션 안의 외부 호출, lost update
  - 예외 처리: 삼킨 예외, rollback-only 상태, 에러 응답 매핑
  - 보안: IDOR, `@Valid` 누락, 쿼리 문자열 결합, CSRF/CORS, 비밀값
  - 구조: 계층, DTO와 엔티티 경계, 생성자 주입
- **다른 언어** (`code-reviewer`): TS/JS, Python, Go, Rust, SQL 마이그레이션, 셸의 대표적인 함정
- 빌드 파일에 Spring이 있으면 Java, Kotlin, 설정 파일은 Spring 리뷰어가, 나머지는 범용 리뷰어가 맡습니다. 한 저장소에서 섞여도 됩니다.
- 테스트 명령 자동 감지: Gradle, Maven, npm/pnpm/yarn/bun, pytest, go, cargo, make

## 토큰 절감: 적용한 방법 전체

토큰은 대부분 **모델이 읽는 양**과 **턴 수**에서 나옵니다. 둘을 줄이는 방법을 모두 넣었습니다.

**A. 모델이 하지 않아도 되는 일은 bash가 합니다 (토큰 0)**
1. diff 수집, 변경 분류, 위험도 판정, 패킷 구성은 전부 셸 스크립트가 합니다.
2. **정적 힌트**: 추가된 줄에 정규식 검사(N+1 루프, EAGER, private `@Transactional`, 넓은 catch, 비밀값 등 30여 개와 팀의 `checks.tsv`)를 돌려 `file:line`으로 넘깁니다. 리뷰어는 찾아다니지 않고 **확인만** 합니다.
3. **관련 파일 지도**: import와 같은 패키지 타입을 해석해 경로를 넘기므로 리뷰어가 Glob/Grep으로 탐색할 일이 줄어듭니다.
4. **바뀐 시그니처의 호출부**를 미리 찾아 넘깁니다.
5. **테스트 로그 요약**: Maven이나 Gradle의 전체 로그 대신 결과 줄, 실패 목록, 마지막 30줄만 보여 줍니다. 예제 프로젝트에서 6.7KB 로그가 200자 정도로 줄었습니다.
6. 사용자 의도를 훅이 캡처하므로 메인 에이전트가 의도를 다시 써서 넘기지 않습니다(출력 토큰 0).
7. 수정 전 가드는 차단 메시지에 **호출부와 이웃 파일 목록을 직접 넣습니다**. 그래서 추가 검색 호출 없이 재시도하면 통과합니다.

**B. 리뷰어 컨텍스트를 작게**
8. 새 컨텍스트 서브에이전트는 대화 기록, 그리고 `omitClaudeMd`로 CLAUDE.md도 읽지 않습니다. 패킷 하나만 봅니다.
9. 도구는 `Read, Grep, Glob`만 씁니다. 도구 스키마가 줄고 엉뚱한 탐색이 없습니다. `maxTurns: 16`이고 프롬프트에 "패킷 뒤 최대 8회 도구 호출, offset/limit 읽기"를 명시했습니다.
10. diff는 `-U6`, 파일당 400줄로 자릅니다. 잘린 부분은 줄 범위를 알려 주니 필요하면 읽으면 됩니다.
11. 규칙은 `applies:` glob로 걸러 해당 파일에 맞는 것만 보냅니다.
12. 큰 변경은 1,200줄 단위 패킷으로 나눠 병렬로 리뷰합니다. 에이전트 턴마다 전체 컨텍스트를 다시 보내므로, 작은 패킷 여러 개가 큰 패킷 하나보다 쌉니다.
13. 출력 형식을 고정했습니다. 한 줄에 하나씩 최대 15개 판정만 쓰고 산문은 없습니다. 메인 컨텍스트로 돌아오는 양이 작습니다.

**C. 한 번 본 것은 다시 보지 않습니다**
14. **내용 주소 캐시**: 리뷰 결과는 *파일 내용 해시 + 규칙 해시*에 묶입니다. 두 번째 라운드에서는 수정한 파일만 다시 리뷰합니다. 세션, 브랜치, 워크트리가 달라도 같은 내용이면 재사용합니다. 규칙이 바뀌면 자동으로 무효화됩니다.
15. 문서, 락파일, 바이너리, 생성물은 리뷰 대상에서 제외합니다(`skip` 설정).

**D. 모델 라우팅**
16. 위험 신호(`@Transactional`, 보안, 마이그레이션, 동시성 등)가 없고 80줄 이하인 패킷은 **haiku**, 기본은 **sonnet**으로 보냅니다. **opus**는 `--deep`나 `deep_review=auto`(크고 위험한 변경)일 때만 씁니다.
17. 메인 세션의 모델은 절대 바꾸지 않습니다. 스킬에 `model:`을 두지 않았으므로 메인 대화의 프롬프트 캐시가 깨지지 않습니다.

**E. 항상 드는 비용 최소화**
18. 모든 세션에 상시 추가되는 토큰은 약 246개입니다(`claude plugin details rereview`로 측정). 훅은 컨텍스트 비용이 0입니다. 모델이 호출하는 스킬은 `review` 하나뿐이고, 나머지는 `disable-model-invocation`입니다.
19. 모델이 읽는 텍스트(에이전트 프롬프트, 패킷 머리말, 힌트)는 영어로 썼습니다. 한국어는 같은 내용에 토큰이 더 듭니다. 판정 언어는 `report_language`로 바꿀 수 있습니다.
20. 리뷰어 시스템 프롬프트는 바뀌지 않는 부분이 앞에 오므로, 연속 리뷰에서 프롬프트 캐시를 탑니다.

**F. 측정**
21. `/rereview:status`는 각 리뷰어 실행의 실제 토큰(input, cache-write, cache-read, output)과 모델 라우팅 분포를 서브에이전트 트랜스크립트에서 읽어 보여 줍니다.

### 실측 (예제 Spring 프로젝트, Claude Code 2.1.329, 메인 모델 sonnet)

실제 `claude -p` 세션 두 번을 돌렸습니다. 사용자는 "커밋해줘"만 말했고 나머지는 Claude가 스스로 진행했습니다.

| 항목 | 실행 1: Claude가 먼저 고친 뒤 커밋 | 실행 2: 결함 그대로 커밋 시도 |
|---|---|---|
| 게이트 | 차단 → 리뷰 → 허용 | 차단 → 리뷰 FAIL → 수정 → 재리뷰 PASS → 허용 |
| 리뷰어 판정 | PASS, MINOR 4건 | 1라운드 BLOCKER 1, MAJOR 5 / 2라운드 PASS, MINOR 1 |
| 리뷰 패킷 | 약 2.5K 토큰 | 약 1.5K + 2.9K 토큰 |
| 리뷰어 토큰 (input / cache-write / cache-read / output) | 8 / 12.1K / 29.8K / 1.4K | 10 / 11.8K / 35.3K / 1.7K (2회 합) |
| 리뷰어 도구 호출 | 3회 (패킷 Read, Grep 1, Read 1) | 1라운드 1회 (패킷 Read뿐) / 2라운드 2회 (패킷 Read, Grep 1) |
| 세션 전체 | 12턴 · 55초 · $0.26 | 19턴 · 97초 · $0.33 |

그 밖의 측정값:

| 항목 | 값 |
|---|---|
| 플러그인 상시 비용 | 약 246 토큰/세션 (훅 0) |
| 테스트 로그 | 6.7KB → 약 200자 |
| 스크립트 테스트 | 207개 통과 (jq 경로, 내장 awk 경로) |

실행 2의 1라운드에서 잡힌 이슈는 모두 **기존 테스트가 통과한 상태**에서 나왔습니다.

- BLOCKER: private `@Transactional`이 self-invocation으로 프록시를 우회해서 주문 취소가 저장되지 않음
- MAJOR: "최근 10개" 요청인데 제한과 정렬이 없음, N+1과 LazyInit
- MAJOR: 엔티티 반환 (팀 규칙 R2)
- MAJOR: 예외 삼킴
- MAJOR: IDOR
- MAJOR: 테스트 누락 (팀 규칙 R4)

수정 중에는 Claude가 읽지 않은 파일을 Python 스크립트로 고치려다 **Bash 쓰기 가드에 차단**되었고, 파일을 읽은 뒤 다시 시도했습니다.

## 기존 도구와 차이점

| | rereview | 같은 세션에서 리뷰 요청 / `/code-review` | PR 리뷰 봇 (Greptile, CodeRabbit 등) | CLAUDE.md 지시 | pre-commit 린터 |
|---|---|---|---|---|---|
| 시점 | Claude가 **커밋하기 전** | 요청할 때 | push/PR 이후 | 상시 | 사람의 커밋 시 |
| 강제성 | 훅이 커밋 차단 | 없음 | 머지 정책에 따라 | 권고일 뿐 | 차단 |
| 편향 | 새 컨텍스트, 패킷만 봄 | 작성 맥락 그대로 | 없음 | - | - |
| 범위 | 리뷰 안 된 파일만, 내용 해시 캐시 | 매번 전체 | PR 전체 | - | 규칙 기반 |
| 사용자 의도 확인 | 사용자 원문 요청 | 세션 맥락 | PR 설명 | - | - |
| 팀 규칙 | 파일 glob별 규칙 + 토큰 0 정규식 | 프롬프트 | 서비스 설정 | 프롬프트 | 린트 규칙 |
| 테스트 | 정확한 작업 트리에서 통과 기록 | 별도 | CI | - | 별도 |
| 비용 | 라우팅·캐시·요약 | 메인 세션 토큰 | 구독 | 상시 컨텍스트 | 0 |

rereview는 PR 봇을 대체하지 않습니다. **커밋 전에 먼저 걸러서** PR 봇과 사람 리뷰어의 지적을 줄이고, 그래도 나온 지적은 `/rereview:learn`으로 규칙에 되먹입니다.

## 명령

| 명령 | 설명 |
|---|---|
| `rereview:review` | (Claude가 자동으로 실행) 리뷰, 테스트, 수정을 최대 3라운드 반복한 뒤 커밋. 인자: `[의도] [--base REF] [--deep] [--note TEXT]` |
| `/rereview:init` | 설정과 규칙 파일 생성, 스택과 테스트 명령 감지 |
| `/rereview:status` | 게이트 상태, 미리뷰 파일, 테스트, 리뷰별 토큰 |
| `/rereview:learn <PR>` | PR 리뷰 코멘트를 규칙 후보로 변환 |
| `/rereview:ship [pr\|push]` | 게이트를 통과한 브랜치를 push하고 리뷰 요약이 담긴 PR 생성 |
| `/rereview:waive [--tests] <이유>` | 사람만 쓸 수 있는 예외 처리. 기록이 남고 PR 본문에 표시됩니다 |

`--base origin/main`을 주면 커밋된 브랜치 전체를 PR 전에 리뷰할 수 있습니다. 리뷰어가 틀렸다고 확신하면 `--note "지적: 문제가 아닌 이유"`로 반론을 넣어 다시 판정받습니다. 코드를 우회하지 않아도 됩니다.

## 설정 (`.claude/rereview/config`)

| 키 | 기본값 | 설명 |
|---|---|---|
| `block_on` | `BLOCKER,MAJOR` | 커밋을 막는 심각도 |
| `test_command` | 자동 감지 | `none`이면 테스트 요구 안 함 |
| `after_pass` | `ask` | `none`, `ask`, `push`, `pr` |
| `lite_model` / `main_model` / `deep_model` | `haiku` / `sonnet` / `opus` | 라우팅 대상 |
| `lite_max_lines` | `80` | 이하이고 위험 신호가 없으면 lite |
| `deep_review` | `off` | `auto`(크고 위험할 때), `always` |
| `batch_max_lines` | `1200` | 패킷 분할 기준 |
| `report_language` | `en` | 판정 문장 언어 (`ko` 등) |
| `guard`, `guard_signature`, `guard_new_file` | `on` | 수정 전 가드 |
| `skip` | | 추가로 제외할 glob |
| `enabled` | `true` | 저장소별로 끄기 |

모든 키는 환경 변수 `REREVIEW_<KEY>`로 덮어쓸 수 있습니다. 개인 기본값은 `~/.claude/rereview/config`에 둡니다.

## 예제: Spring Boot 데모

[`examples/spring-demo`](examples/spring-demo)는 주문 도메인 샘플입니다(Spring Boot 3.5, JPA, H2). `demo/flawed-change.patch`는 **컴파일되고 기존 테스트도 통과하지만** 다음 문제를 가진 변경입니다.

- N+1 쿼리
- 엔티티 노출
- private 메서드의 `@Transactional`과 클래스의 `readOnly`가 겹쳐 취소가 실제로 저장되지 않음
- 예외 삼킴
- "최근 10개" 요청인데 전부 반환하는 의도 불일치

```bash
examples/spring-demo/demo/run-demo.sh
```

모델 호출 없이 게이트 차단과 리뷰 패킷을 재현합니다. 실제 동작을 보려면 출력된 저장소를 Claude Code에서 열고 "커밋해줘"라고 하면 됩니다.

## 한계

- 이것은 **프로세스 가드**입니다. 보안 경계가 아닙니다. 훅은 Claude의 도구 호출에만 걸립니다. 사람이 자기 터미널에서 직접 `git commit`하는 것은 막지 않으며, 그것이 사람을 위한 탈출구입니다.
- 정적 힌트와 시그니처 감지는 정규식 휴리스틱입니다. 그래서 리뷰어가 확인하는 *힌트*로만 쓰고, 단독으로 차단하지 않습니다.
- 리뷰어도 모델입니다. 놓치는 것이 있을 수 있어 테스트와 함께 씁니다.

## 개발

```bash
bash tests/run.sh              # 훅과 스크립트 테스트 (jq 경로, 내장 awk 경로 각각)
claude plugin validate --strict .
claude --plugin-dir . plugin details rereview   # 상시 토큰 비용
```

## License

MIT
