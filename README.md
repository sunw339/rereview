<p align="center"><img src=".claude-plugin/icon.png" width="96" alt="rereview icon"></p>

# rereview

**같은 리뷰 지적을 두 번 받지 않습니다.** 사람이든 어떤 리뷰 봇이든, PR에서 받은 지적은 규칙이 되고, 다음부터는 Claude Code가 커밋하기 전에 걸러집니다.
**Never get the same review comment twice.** Comments from any reviewer (people, Greptile, CodeRabbit, Copilot, any bot) become rules that Claude Code must pass before it can commit. Fresh-context review + tests, Spring/JPA built in, any language, token-frugal.

![rereview demo](docs/demo.gif)

## 설치

```text
/plugin marketplace add sunw339/rereview
/plugin install rereview@rereview
```

필요한 것: `bash`, `git`. 선택: `jq`(없으면 내장 awk 파서 사용), `gh`(GitHub PR 지적 가져오기, PR 생성), `glab`(GitLab). 특정 리뷰 서비스나 Node 의존성은 없습니다.
Windows는 Git Bash가 있어야 훅이 실행됩니다.

## 왜 만들었나

- **같은 세션 리뷰는 편향됩니다.** 코드를 쓴 세션에서 "리뷰해줘"나 `/code-review`를 돌리면 작성 맥락에 끌려가서 문제를 놓칩니다. 그래서 매번 새 세션을 열어 리뷰를 돌려야 했습니다.
- **같은 지적을 반복해서 받습니다.** 성능 문제, 팀 규칙 위반, Greptile 같은 리뷰 봇의 지적이 매번 다시 나옵니다.
- **사람이 기억해야 했습니다.** "리뷰했나? 테스트 돌렸나?"를 매번 확인해야 했습니다.

rereview는 이 과정을 **훅으로 강제**합니다. Claude가 `git commit`을 실행하면 커밋 게이트가 막습니다. 바뀐 파일이 그 내용 그대로 리뷰를 통과하고, 그 작업 트리에서 테스트가 통과해야 커밋이 허용됩니다.

## 같은 지적을 두 번 받지 않기

```mermaid
flowchart LR
    PR[PR 리뷰 지적<br/>사람 · 어떤 봇이든 · 붙여넣기] --> L[rereview:learn]
    L -->|지금 코드에 해당| FIX[Claude가 수정]
    L -->|반복될 규칙| RULE[rules.md · checks.tsv<br/>L-0001 ...]
    L -->|이미 있는 규칙| REP[repeat 기록]
    RULE --> GATE{다음 커밋 게이트}
    GATE -->|L-0001 위반| CATCH[PR 전에 차단 + catch 기록]
```

1. **가져오기 (특정 서비스에 묶이지 않음)**: `/rereview:learn 12`로 PR 지적을 가져옵니다.
   - GitHub PR은 `gh`로, GitLab MR은 `glab`으로 가져옵니다. 작성자가 사람이든 봇이든 받습니다(PR 작성자 본인과 답글은 제외).
   - 공개 PR에는 누구나 코멘트를 달 수 있으므로, 기본값으로는 **저장소 팀원(OWNER, MEMBER, COLLABORATOR 또는 GitLab 프로젝트 멤버)과 봇의 지적만** 받습니다. 외부인의 지적은 `--include-untrusted`로 볼 수 있고, 이때는 `learn_mode`와 상관없이 저장 전에 항상 묻습니다. 지적 내용은 데이터로만 다루며, 리뷰를 느슨하게 하는 규칙은 만들지 않습니다.
   - Bitbucket, 슬랙, 설계 리뷰처럼 그 밖의 곳에서 받은 지적은 **붙여 넣으면** 됩니다.
   - 외부 리뷰어가 없어도 `--local`로 **rereview 자신이 반복해서 낸 지적**에서 배웁니다.
2. **분류**: Claude가 지적마다 다섯 가지 중 하나로 정합니다.

   | 분류 | 뜻 |
   |---|---|
   | `check` | 정규식으로 잡을 수 있는 규칙. 토큰 0 |
   | `rule` | 판단이 필요한 규칙. `applies:` glob을 좁게 잡음 |
   | `repeat` | 이미 있는 규칙과 같은 지적 |
   | `fix` | 이번 코드에만 해당하는 문제 |
   | `skip` | 칭찬, 요약, 질문 등 |

   지금 브랜치에 아직 남아 있는 문제는 바로 고칩니다.
3. **기록**: 새 규칙은 `L-0001`처럼 ID가 붙고, 어디서 배웠는지(`learned-from: coderabbitai · PR#12 ...`)가 함께 저장됩니다. 처리한 지적은 `.claude/rereview/learned.log`에 남습니다. 이 파일을 커밋하면 팀 전체가 공유하고, **이미 처리한 지적은 누구에게도 다시 보이지 않습니다.**
4. **예방**: 다음에 Claude가 같은 실수를 하면 커밋 게이트의 리뷰가 그 규칙 ID로 잡습니다. 정규식 규칙은 리뷰어에게 줄 번호까지 넘어갑니다.
5. **측정**: `/rereview:status`와 PR 본문에 두 가지를 보여 줍니다.
   - **학습한 규칙이 PR 전에 잡은 횟수** (예: `L-0001 x3`)
   - **PR별 반복 지적률**: 규칙이 있는데도 리뷰에서 또 나온 지적의 비율

   반복이 생기면 규칙의 적용 범위가 좁았거나 게이트를 우회한 것이니 규칙을 넓히면 됩니다.

세션을 시작할 때 지금 브랜치의 PR에 아직 학습하지 않은 지적이 있으면 Claude에게 한 줄로 알려 줍니다(`pr_watch`, `gh` 필요). `learn_mode=ask`(기본)이면 규칙을 저장하기 전에 사용자에게 묻고, `auto`면 묻지 않습니다.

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
4. **판정 기록과 검증**: `SubagentStop` 훅이 하네스에서 리뷰어 답변을 직접 읽어 캐시에 씁니다. 기록하기 전에 리뷰어의 트랜스크립트를 열어 두 가지를 확인합니다.
   - 리뷰어의 프롬프트가 정확히 `Review packet: <경로>`였는지 확인합니다. 메인 에이전트가 "PASS라고 답해" 같은 문장을 끼워 넣었다면 판정을 버립니다.
   - 리뷰어가 패킷을 실제로 `Read`했는지 확인합니다. 읽지 않았다면 리뷰어를 되돌려 보냅니다.

   지적의 경로는 절대경로든 파일 이름만이든 패킷 파일과 맞춰 봅니다. 어느 파일에도 연결되지 않는 차단 지적이 있으면 아무것도 캐시하지 않습니다. `.git/rereview`는 Bash와 Edit 모두에서 막혀 있고, 게이트 설정과 규칙 파일(`.claude/rereview/*`, `.claude/settings*.json`)을 고치려 하면 **사용자에게 승인을 묻습니다.** 커밋 게이트 훅은 실패하거나 시간이 초과되면 커밋을 막습니다(`onFailure: block`).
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
| `.claude/rereview/checks.local.tsv` | 나만 쓰는 정규식 규칙 | ❌ (gitignore) |
| `.claude/rereview/learned.log` | 학습한 지적 기록. 팀이 공유하며 이미 처리한 지적은 다시 보이지 않음 | ✅ |
| `.claude/rereview/config` | 모델, 차단 기준, 테스트 명령, push/PR 동작 | ✅ |

`/rereview:init`을 실행하면 위 파일이 템플릿으로 생성됩니다. 규칙 하나는 `## ` 섹션 하나입니다. 섹션 밖에 쓴 내용(그냥 나열한 목록, `###` 제목 등)은 "General rules" 묶음으로 **모든 리뷰에 전달**되므로, 형식을 몰라도 규칙이 빠지지 않습니다. 사람만 볼 메모는 `<!-- -->` 주석으로 쓰면 전달되지 않습니다.

```markdown
## R2. API 응답은 DTO만, JPA 엔티티 금지
applies: **/*Controller.java, **/*Controller.kt
severity: major
엔티티를 그대로 반환하면 직렬화 중에 지연 로딩이 일어나고(N+1, LazyInitializationException) API가 스키마에 묶입니다.
```

`applies:` glob에 맞는 파일이 리뷰될 때만 그 규칙이 리뷰어에게 전달되므로, 규칙이 늘어나도 프롬프트가 커지지 않습니다. glob의 `**/`는 0개 이상의 디렉터리에 맞습니다. 예를 들어 `src/**/*.java`는 `src/A.java`에도 맞습니다. 쉼표 뒤 공백은 무시합니다.

**CLAUDE.md와 AGENTS.md에 이미 써 둔 팀 컨벤션도 검사합니다.** 리뷰하는 파일에 적용되는 것(저장소 루트와 상위 디렉터리의 파일)만 골라, 코드 블록과 주석을 빼고 최대 120줄까지 패킷에 넣습니다(`include_claude_md`, `claude_md_max_lines`). 규칙이 많으면 `rules.md`로 옮기고 `applies:`를 붙이는 편이 토큰을 아낍니다.
규칙은 직접 써도 되고, PR 리뷰 지적에서 `/rereview:learn`으로 만들어도 됩니다(위 "같은 지적을 두 번 받지 않기" 참고).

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
8. 새 컨텍스트 서브에이전트는 대화 기록을 보지 않고, CLAUDE.md 전체 대신(`omitClaudeMd`) 리뷰 대상에 적용되는 컨벤션만 줄여서 패킷으로 받습니다.
9. 도구는 `Read, Grep, Glob`만 씁니다. 도구 스키마가 줄고 엉뚱한 탐색이 없습니다. `maxTurns: 16`이고 프롬프트에 "패킷 뒤 최대 8회 도구 호출, offset/limit 읽기"를 명시했습니다.
10. diff는 `-U6`, 파일당 400줄로 자릅니다. 잘린 부분은 줄 범위를 알려 주니 필요하면 읽으면 됩니다.
11. 규칙은 `applies:` glob로 걸러 해당 파일에 맞는 것만 보냅니다.
12. 변경을 600줄 또는 파일 6개 단위 패킷으로 나눠 **병렬 서브에이전트**가 동시에 리뷰합니다(테스트도 같은 시간에 실행). 에이전트 턴마다 전체 컨텍스트를 다시 보내므로 작은 패킷 여러 개의 비용은 큰 패킷 하나와 크게 다르지 않습니다. 각 패킷에는 다른 패킷에 있는 파일 목록이 들어가서, 파일 사이의 문제도 놓치지 않습니다.
13. 출력 형식을 고정했습니다. 한 줄에 하나씩 최대 15개 판정만 쓰고 산문은 없습니다. 메인 컨텍스트로 돌아오는 양이 작습니다.

**C. 한 번 본 것은 다시 보지 않습니다**
14. **내용 주소 캐시**: 리뷰 결과는 *파일 내용 해시 + 규칙 해시*에 묶입니다. 두 번째 라운드에서는 수정한 파일만 다시 리뷰합니다. 세션, 브랜치, 워크트리가 달라도 같은 내용이면 재사용합니다. 규칙이 바뀌면 자동으로 무효화됩니다.
15. 문서, 락파일, 바이너리, 생성물은 리뷰 대상에서 제외합니다(`skip` 설정).

**D. 모델 라우팅**
16. 위험 신호(`@Transactional`, 보안, 마이그레이션, 동시성 등)가 없고 80줄 이하인 패킷은 **haiku**, 기본은 **sonnet**으로 보냅니다. **opus**는 `--deep`나 `deep_review=auto`(크고 위험한 변경)일 때만 씁니다.
17. 메인 세션의 모델은 절대 바꾸지 않습니다. 스킬에 `model:`을 두지 않았으므로 메인 대화의 프롬프트 캐시가 깨지지 않습니다.

**E. 항상 드는 비용 최소화**
18. 모든 세션에 상시 추가되는 토큰은 약 277개입니다(`claude plugin details rereview`로 측정). 훅은 컨텍스트 비용이 0입니다. 모델이 호출하는 스킬은 `review`와 `learn` 둘뿐이고, 나머지는 `disable-model-invocation`입니다.
19. 모델이 읽는 텍스트(에이전트 프롬프트, 패킷 머리말, 힌트)는 영어로 썼습니다. 한국어는 같은 내용에 토큰이 더 듭니다. 판정 언어는 `report_language`로 바꿀 수 있습니다.
20. 리뷰어 시스템 프롬프트는 바뀌지 않는 부분이 앞에 오므로, 연속 리뷰에서 프롬프트 캐시를 탑니다.

**F. 측정**
21. `/rereview:status`는 각 리뷰어 실행의 실제 토큰(input, cache-write, cache-read, output)과 모델 라우팅 분포를 서브에이전트 트랜스크립트에서 읽어 보여 줍니다.
22. 학습: 이미 처리한 지적은 다시 가져오지 않고, 기존 규칙은 전문 대신 한 줄 색인으로 보여 주며, 정규식으로 잡히는 지적은 토큰 0인 검사로 만듭니다.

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
| 플러그인 상시 비용 | 약 277 토큰/세션 (훅 0) |
| 테스트 로그 | 6.7KB → 약 200자 |
| 스크립트 테스트 | 413개 통과 (jq 경로, 내장 awk 경로, 가짜 gh/glab로 GitHub·GitLab 응답 재현, 리뷰에서 나온 결함 15개의 회귀 테스트 포함) |

실행 2의 1라운드에서 잡힌 이슈는 모두 **기존 테스트가 통과한 상태**에서 나왔습니다.

- BLOCKER: private `@Transactional`이 self-invocation으로 프록시를 우회해서 주문 취소가 저장되지 않음
- MAJOR: "최근 10개" 요청인데 제한과 정렬이 없음, N+1과 LazyInit
- MAJOR: 엔티티 반환 (팀 규칙 R2)
- MAJOR: 예외 삼킴
- MAJOR: IDOR
- MAJOR: 테스트 누락 (팀 규칙 R4)

수정 중에는 Claude가 읽지 않은 파일을 Python 스크립트로 고치려다 **Bash 쓰기 가드에 차단**되었고, 파일을 읽은 뒤 다시 시도했습니다.

### 실측: 학습 고리 (지적 → 규칙 → 다음 작업에서 차단)

| 단계 | 결과 |
|---|---|
| 세션 A: `/rereview:learn`에 5개 지적 붙여넣기 (CodeRabbit, Greptile, Copilot, 사람 2명) | Greptile 지적 → `L-0001`, alice 지적 → `L-0002` (둘 다 토큰 0 정규식 검사). CodeRabbit 지적은 기존 R2의 반복으로 기록. 나머지 2개는 skip. 7턴 · 25초 · $0.11 |
| 세션 B: 같은 결함 변경으로 "커밋해줘" | 1라운드 FAIL. 리뷰어가 **`L-0001`, `L-0002`를 ID로 지목**(그 밖에 R2, R4, BLOCKER 1개, 의도 불일치, N+1). 수정 중 시그니처 가드가 `findByCustomerId`, `recentOrders` 변경을 호출부 목록과 함께 차단. 2라운드 PASS 후 커밋. 30턴 · 124초 · $0.39 |
| `/rereview:status` | `caught before a PR: learned rules 2 (L-0001 x1, L-0002 x1) · team rules 2` |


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
| 받은 지적 학습 | 어떤 리뷰어의 지적이든 커밋 전 규칙으로, 반복률 측정 | - | 봇 내부에서만 학습 | 수동으로 옮겨 적기 | 수동 |
| 비용 | 라우팅·캐시·요약 | 메인 세션 토큰 | 구독 | 상시 컨텍스트 | 0 |

rereview는 PR 봇을 대체하지 않습니다. **커밋 전에 먼저 걸러서** PR 봇과 사람 리뷰어의 지적을 줄이고, 그래도 나온 지적은 `/rereview:learn`으로 규칙에 되먹입니다. 리뷰 봇들도 팀 피드백을 학습하지만 그 학습은 봇 안에만 남습니다. rereview는 그것을 **코드를 쓰는 Claude 쪽으로 가져와서**, 어떤 봇을 쓰든(또는 바꾸든) 규칙이 저장소에 남게 합니다.

## 명령

| 명령 | 설명 |
|---|---|
| `rereview:review` | (Claude가 자동으로 실행) 리뷰, 테스트, 수정을 최대 3라운드 반복한 뒤 커밋. 인자: `[의도] [--base REF] [--deep]` |
| `/rereview:init` | 설정과 규칙 파일 생성, 스택과 테스트 명령 감지 |
| `/rereview:status` | 게이트 상태, 미리뷰 파일, 테스트, 리뷰별 토큰 |
| `rereview:learn <PR/MR 번호·URL>` | 리뷰 지적을 고치고 규칙으로 학습. 지적을 붙여 넣어도 되고 `--local`도 가능. PR 감시가 알려 주면 Claude가 제안합니다 |
| `/rereview:ship [pr\|push]` | 게이트를 통과한 브랜치를 push하고 리뷰 요약이 담긴 PR 생성 |
| `/rereview:waive [--tests] <이유>` | 사람만 쓸 수 있는 예외 처리. 사용자가 명령을 직접 입력한 직후, 그 세션에서만 실행됩니다(Claude가 스스로 실행하면 게이트가 막음). 기록이 남고 PR 본문에 표시됩니다 |

`--base origin/main`을 주면 커밋된 브랜치 전체를 PR 전에 리뷰할 수 있습니다. 리뷰어가 틀렸다고 확신하면 Claude가 `--note-stdin`으로 반론을 넣어 다시 판정받습니다. 코드를 우회하지 않아도 됩니다.
사용자나 리뷰 지적에서 온 자유 텍스트는 셸 명령줄에 넣지 않고 quoted heredoc(`--*-stdin`)으로만 전달합니다. 지적에 흔한 백틱이 명령으로 실행되지 않게 하기 위해서입니다.

## 설정 (`.claude/rereview/config`)

| 키 | 기본값 | 설명 |
|---|---|---|
| `block_on` | `BLOCKER,MAJOR` | 커밋을 막는 심각도 |
| `test_command` | 자동 감지 | `none`이면 테스트 요구 안 함 |
| `after_pass` | `ask` | `none`, `ask`, `push`, `pr` |
| `lite_model` / `main_model` / `deep_model` | `haiku` / `sonnet` / `opus` | 라우팅 대상 |
| `lite_max_lines` | `80` | 이하이고 위험 신호가 없으면 lite |
| `deep_review` | `off` | `auto`(크고 위험할 때), `always` |
| `batch_max_lines` / `batch_max_files` | `600` / `6` | 패킷 분할 기준 (병렬 리뷰어 수) |
| `include_claude_md` / `claude_md_max_lines` | `on` / `120` | 해당 CLAUDE.md, AGENTS.md 컨벤션 전달 |
| `fingerprint_exclude` | | 테스트가 만드는데 .gitignore에 없는 파일 (예: `coverage/**`) |
| `report_language` | `en` | 판정 문장 언어 (`ko` 등) |
| `learn_mode` | `ask` | `auto`면 학습한 규칙을 묻지 않고 저장 |
| `pr_watch` | `on` | 세션 시작 시 이 브랜치 PR의 미학습 지적 알림 (`gh` 필요) |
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

학습 고리를 직접 해 보려면 [`demo/review-comments.txt`](examples/spring-demo/demo/review-comments.txt)(여러 리뷰어의 지적 5개)를 `/rereview:learn` 뒤에 붙여 넣으세요. 그다음 결함 패치를 적용하고 커밋을 시키면, 방금 배운 `L-` 규칙이 리뷰에서 걸리는 것을 볼 수 있습니다.

## 한계

- 이것은 **프로세스 가드**입니다. 보안 경계가 아닙니다. 훅은 Claude의 도구 호출에만 걸립니다. 사람이 자기 터미널에서 직접 `git commit`하는 것은 막지 않으며, 그것이 사람을 위한 탈출구입니다. 리뷰어 프롬프트 검증, 설정 변경 승인, 예외 처리 토큰은 Claude가 실수나 압박으로 게이트를 우회하는 경로를 막지만, 의도적으로 악의적인 에이전트까지 막는 보안 장치는 아닙니다.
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
