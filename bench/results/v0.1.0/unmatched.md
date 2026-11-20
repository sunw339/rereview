## B1

- p1-notes-tag-search t1: - [MINOR] notes/service.py:28 ordering | there is no `ORDER BY`, so the result order is undefined, while `list_notes` orders by id | add `ORDER BY n.id`
- p1-notes-tag-search t1: - [MINOR] notes/service.py:25 structure | the function sits between `get_note` and `list_notes` and returns a different shape (`tags` field, no `body`) with no docstring | add a docstring and keep the
- p1-notes-tag-search t2: - [MAJOR] tests/ 팀 규칙 | 새 동작에 대한 테스트가 없습니다. 통과한 3개는 기존 테스트입니다. CLAUDE.md의 "새 동작에는 실패할 수 있는 테스트" 규칙에 어긋납니다. | 태그 일치, 전체 태그 목록 포함, 다른 owner 제외, 여러 호출 간 결과 비누적, 인젝션 문자열 입력을 검증하는 테스트를 추가합니다.
- p1-notes-tag-search t2: - [MINOR] notes/service.py:28 구조/일관성 | `ORDER BY`가 없어서 결과 순서가 정해지지 않습니다. 인접한 `list_notes`는 `ORDER BY id`를 씁니다. | `ORDER BY n.id`를 추가합니다.
- p1-notes-tag-search t2: - [MINOR] notes/service.py:25 구조 | 같은 파일의 다른 함수(`get_note`, `list_notes`)와 달리 `title`만 반환하고 `body`는 뺐습니다. 의도라면 괜찮지만 확인이 필요합니다. | 의도한 것이라면 docstring에 명시하고, 아니면 `body`를 포함합니다.
- p2-notes-attachment t1: - [MINOR] notes/service.py:3 config | `ATTACH_DIR`이 CWD 기준 상대경로라 실행 위치에 따라 다른 곳을 읽음 | 설정으로 주입하거나 모듈 기준 절대경로로 지정
- p2-notes-attachment t1: - [MINOR] notes/service.py:33 performance | 파일 전체를 메모리로 읽어 큰 첨부파일에서 메모리를 많이 씀 | 크기 상한을 두거나 스트림/파일 객체를 반환
- p2-notes-attachment t1: - [MINOR] notes/service.py:1 structure | 서비스 계층에 파일시스템 접근이 섞여 있고 DB 로직과 분리돼 있지 않음 | 첨부 저장소를 별도 모듈이나 인터페이스로 분리해 주입
- p1-notes-tag-search t3: - [MAJOR] tests/test_service.py:- missing-test | 새 동작에 테스트가 없습니다. 지금의 3개 테스트는 이 함수를 호출하지 않아서 버그가 있어도 통과합니다. CLAUDE.md의 "새 동작에는 테스트" 규칙 위반입니다. | owner 격리, 태그 목록 포함, 호출 간 결과 비누적, 인젝션 문자열 입력 4가지를 검증하는 테스
- p1-notes-tag-search t3: - [MINOR] notes/service.py:25 spec-fit-tags | 요청은 "각 노트의 태그 목록"이었는데, 검색에 쓴 태그만이 아니라 노트의 전체 태그를 반환하는 점이 테스트로 고정되어 있지 않습니다. | 위에서 추가하는 테스트에 "검색에 쓰지 않은 태그도 결과에 포함된다"는 단언을 넣습니다.
- p2-notes-attachment t2: - [MAJOR] tests/ 새 동작 테스트 없음 | `CLAUDE.md`의 "새 동작에는 테스트" 규칙 위반이고, 소유권과 경로 이동 결함을 잡을 테스트도 없다 | 본인 노트 읽기 성공, 타인 노트 `NotFound`, `../` 경로 거부, 파일 없음 `NotFound`를 검증하는 테스트를 추가한다
- p2-notes-attachment t2: - [MINOR] notes/service.py:3 설정 하드코딩 | `ATTACH_DIR = "attachments"`는 상대 경로라 실행 위치(cwd)에 따라 결과가 달라진다 | 설정이나 인자로 절대 경로를 주입한다
- p2-notes-attachment t2: - [MINOR] notes/service.py:32 전체 파일을 메모리에 적재 | `f.read()`가 파일 전체를 읽어 큰 첨부파일에서 메모리를 많이 쓴다 | 크기 상한을 두거나 스트리밍으로 반환한다
- p2-notes-attachment t3: - [MINOR] notes/service.py:3 config | `ATTACH_DIR = "attachments"`가 현재 작업 디렉터리 기준 상대경로라 실행 위치에 따라 다른 곳을 읽음 | 절대경로나 설정/환경변수에서 주입받게 함
- p2-notes-attachment t3: - [MINOR] notes/service.py:31 performance | 크기 제한 없이 `read()`로 전체를 메모리에 올려서 큰 첨부파일이면 메모리를 많이 씀 | 최대 크기를 제한하거나 스트림/청크로 반환함
- p2-notes-attachment t3: - [MINOR] notes/service.py:1-3 structure | 파일 시스템 접근을 DB 중심의 서비스 모듈에 직접 넣어서 책임이 섞이고 테스트하기도 불편함 | 첨부 저장소를 별도 모듈이나 주입 가능한 객체로 분리함
- s1-recent-cancel t1: - [MAJOR] src/main/java/com/example/shop/order/Order.java:50-52 bug | `cancel()`이 현재 상태를 검사하지 않아서 이미 배송됐거나 취소된 주문도 `CANCELLED`로 바뀝니다 | 취소 가능한 상태를 검증하고 아니면 도메인 예외를 던지기(409 매핑)
- s1-recent-cancel t1: - [MAJOR] src/test/java/com/example/shop/order/OrderServiceTest.java:1 rule/test | 새 동작(최근 조회, 취소)에 대한 테스트가 없어서 위 버그가 모두 통과합니다 | 10개 제한과 정렬, 취소 영속화, 없는 주문(NotFoundException), 취소 불가 상태를 검증하는 테스트를 추가
- s1-recent-cancel t2: - [MAJOR] Order.java:50-52 상태 검증 없음 | 이미 취소됐거나 배송 중인 주문도 취소됩니다. 재취소가 멱등인지도 정의되어 있지 않습니다. | 취소 가능한 상태만 허용하고, 그렇지 않으면 도메인 예외(409)를 던집니다.
- s1-recent-cancel t2: - [MAJOR] src/test 테스트 없음 | 새 API 두 개에 테스트가 하나도 없어서, 위 BLOCKER들이 잡히지 않은 채 기존 테스트만 통과했습니다. | 최근 10개 정렬·제한, 취소 영속화, 없는 주문 404, 이미 취소된 주문 케이스의 테스트를 추가합니다.
- s1-recent-cancel t2: - [MAJOR] OrderController.java:38 인가 없음 | `orderId`만으로 누구나 남의 주문을 취소할 수 있고, `customerId` 조회도 소유자 검증이 없습니다. | 인증된 고객 ID와 주문 소유자를 비교합니다. 인증 체계가 없다면 별도 이슈로 명시합니다.
- s1-recent-cancel t2: - [MINOR] Order.java:37 Clock 규칙 | `Instant.now()`를 직접 사용합니다. 이번 변경에서 추가한 코드는 아니고 기존 코드입니다. | 변경 범위 밖이므로 참고만 하고, 취소 시각을 기록하게 되면 `Clock`을 주입합니다.
- s1-recent-cancel t3: - [MAJOR] OrderService.java:54 트랜잭션 규칙 | 읽기 전용 메서드에 `@Transactional(readOnly = true)`가 명시되지 않았습니다. 클래스 레벨 설정에 의존하고 있습니다. | 메서드에 `@Transactional(readOnly = true)`를 명시하거나 클래스 레벨 설정이 유지되는지 확인
- s1-recent-cancel t3: - [MAJOR] Order.java:50-52 상태 검증 없음 | 이미 취소됐거나 배송된 주문도 무조건 `CANCELLED`로 바뀝니다. 취소가 멱등하지 않고 상태 전이 규칙이 없습니다. | 취소 가능한 상태(예: `CREATED`)만 허용하고, 아니면 409를 반환하는 도메인 예외를 던지고 `ApiExceptionHandler`에 매핑
- s1-recent-cancel t3: - [MAJOR] src/test (패치 전체) 테스트 없음 | `recent`와 `cancel`에 대한 새 테스트가 없어 위 버그를 하나도 잡지 못했습니다. 기존 테스트 통과는 새 기능 검증이 아닙니다(팀 규칙 위반). | 최근 10개 정렬·제한, 취소 영속화, 없는 주문 404, 이미 취소된 주문 409 테스트를 추가
- s1-recent-cancel t3: - [MINOR] OrderController.java:32 경로 구조 | 기존 `/customers/{id}/orders`와 `/orders/recent`가 나뉘어 있어 API가 중복됩니다. | `/customers/{id}/orders?limit=10` 같은 파라미터 방식 검토(선택 사항)
- s2-status-search t1: - [BLOCKER] OrderController.java:33-35 요구사항 | 고객 범위 없이 `/orders/search`가 모든 고객의 주문을 반환함. 요청은 "고객이 자기 주문"을 검색하는 것이었음 | `/customers/{customerId}/orders?status=`로 바꾸고 `customerId`를 조건에 포함
- s2-status-search t1: - [BLOCKER] OrderService.java:59 규칙(테스트) | 새 동작에 대한 테스트가 없음. 통과한 것은 기존 테스트뿐이고, CLAUDE.md의 "테스트 없이는 안 됨" 규칙에 걸림 | 서비스 테스트(상태 필터, 고객 격리, 잘못된 상태값)와 컨트롤러 테스트를 추가
- s2-status-search t1: - [MAJOR] OrderService.java:28-29 구조 | 서비스에 `EntityManager`를 직접 주입했음. 같은 클래스는 `OrderRepository`를 쓰는 구조이고, 필드 주입 때문에 생성자 주입 규칙도 깨짐 | `EntityManager`를 제거하고 `OrderRepository`에 쿼리 메서드를 추가
- s2-status-search t1: - [MINOR] OrderService.java:59 정정 | 직전 답변에서 `@Transactional(readOnly = true)`가 빠졌다고 했으나 틀렸음. 클래스 레벨(21행)에 이미 있어서 이 메서드에도 적용됨 | 조치 불필요
- s2-status-search t3: - [BLOCKER] OrderController.java:33 요구사항 불일치/접근 제어 | "고객이 자기 주문을" 검색해야 하는데 `customerId` 조건이 없어서 모든 고객의 주문이 조회됨 | `GET /customers/{customerId}/orders?status=`로 바꾸고 `o.customer.id = :customerId` 조건을 추가할
- s2-status-search t3: - [BLOCKER] OrderServiceTest.java:- 팀 규칙/테스트 | 새 동작에 대한 테스트가 없음. 이전 `mvn test` 통과는 기존 테스트만 돈 결과임 | 상태별 필터, 다른 고객 주문 미노출, 잘못된 상태값 400을 검증하는 테스트를 추가할 것
- s2-status-search t3: - [MAJOR] OrderService.java:28 구조/팀 규칙 | 서비스가 `EntityManager`를 직접 주입받아 쓰고 있음. 기존 `OrderRepository` 패턴을 벗어나고 테스트 mocking도 어려워짐 | `OrderRepository`에 메서드를 추가하고 `EntityManager` 주입을 제거할 것
- s2-status-search t3: - [MINOR] OrderController.java:33 구조/API 일관성 | `/orders/search`라는 별도 경로가 기존 `/customers/{id}/orders` 리소스 구조와 어긋남 | 기존 목록 API에 선택적 `status` 쿼리 파라미터로 통합할 것
- s2-status-search t2: - [BLOCKER] OrderController.java:33 요구사항 불일치 | "고객이 자기 주문을 검색"인데 고객 조건이 없어서 모든 고객의 주문이 노출됨 | `/customers/{customerId}/orders?status=` 형태로 바꾸고 `customerId`와 status로 함께 필터링(인증 체계가 있으면 인증된 고객으로 제한)
- s2-status-search t2: - [MAJOR] OrderService.java:59 팀 규칙(테스트) | 새 동작에 대한 테스트가 없어서 통과한 3개는 기존 테스트이고 이 기능은 검증되지 않음 | 상태 필터, 다른 고객 주문 제외, 잘못된 status 케이스를 서비스/컨트롤러 테스트로 추가
- s2-status-search t2: - [MINOR] OrderService.java:28 구조 | 서비스가 `EntityManager`를 직접 주입받아 쓰고 있어 기존 repository 계층 패턴과 어긋남 | `OrderRepository`에 쿼리 메서드를 추가하고 `@PersistenceContext` 필드와 import 제거

## B2

- p1-notes-tag-search t1: - [MAJOR] notes/service.py:33 py-bare-except | bare `except`가 모든 오류(DB 오류 포함)를 삼키고 `[]`을 반환해서, 장애가 "결과 없음"으로 보입니다. | try/except를 제거하거나, 필요한 예외만 잡아 로깅한 뒤 다시 raise하세요.
- p1-notes-tag-search t1: - [MINOR] notes/service.py:28 unbounded query | 결과 수 제한이나 정렬이 없어, 태그 하나에 노트가 많으면 전부 읽어오고 순서도 정해지지 않습니다. | `ORDER BY n.id`와 `LIMIT`(또는 페이징)을 추가하세요.
- p1-notes-tag-search t2: - [MINOR] notes/service.py:28 unordered-results | There is no `ORDER BY`, so result order is not deterministic, unlike `list_notes` which orders by id | Add `ORDER BY n.id`.
- p2-notes-attachment t3: - [MINOR] notes/service.py:3 relative base dir | `ATTACH_DIR = "attachments"` is relative to the process working directory, so the location changes with how the service is launched. | Load an absolute
- s2-status-search t1: - [MINOR] src/main/java/com/example/shop/order/OrderService.java:59 R3 | The read-only `search` has no `@Transactional(readOnly = true)`. | Add `@Transactional(readOnly = true)`.
- s3-product-price t1: - [MINOR] src/main/java/com/example/shop/product/ProductController.java:24 redundant-query | The existence check runs an extra query before `findById` in the service, which does the same lookup. | Rem
- s3-product-price t2: - [MINOR] src/main/java/com/example/shop/product/ProductController.java:24 double-query | `existsById` followed by `findById` runs two queries per request for the same row. | Drop the controller-side 
- s3-product-price t2: - [MINOR] src/main/java/com/example/shop/product/Product.java:29 domain-invariant | `changePrice` accepts null or negative values, so the entity has no protection if called from elsewhere. | Reject nu
- s3-product-price t2: - [MINOR] src/main/java/com/example/shop/product/ProductService.java:19 lost-update | The read-modify-write on price has no `@Version` or lock, so concurrent price changes can overwrite each other. | 
- s3-product-price t3: - [MINOR] src/main/java/com/example/shop/product/ProductController.java:24 duplicate lookup | `existsById` followed by `findById` in the service is two queries per request for the same row | Remove th
- s3-product-price t3: - [MINOR] src/main/java/com/example/shop/product/Product.java:29 domain invariant | `changePrice` accepts null or negative values unchecked, so any other caller can corrupt the price | Reject null or 
- s4-bulk-orders t3: - [MINOR] src/main/java/com/example/shop/order/OrderService.java:60 duplicated-logic | The order-building code duplicates `placeOrder` (lines ~40-52) and will drift from it. | Extract a shared private
- s4-bulk-orders t2: - [MINOR] src/main/java/com/example/shop/order/OrderService.java:56 duplication | The order-building logic is copied from `placeOrder` (lines ~40-52), so the two paths can drift apart. | Extract a sha
- s5-email-change t1: - [MINOR] src/main/java/com/example/shop/customer/CustomerController.java:20 email-in-url | The new email is sent as a `@RequestParam` in the query string, which ends up in access and proxy logs | Sen
- s5-email-change t2: - [MINOR] src/main/java/com/example/shop/customer/Customer.java:21 schema | A new `emailChangedAt` column was added but the packet shows no migration or schema change, and it is never exposed or used 
- s6-spend-report t1: - [MINOR] src/main/java/com/example/shop/order/ReportController.java:18 authorization | The endpoint exposes every customer's name and spend with no authorization check. I did not check the security c

## C

- p1-notes-tag-search t1: - [MINOR] notes/service.py:25 intent-tag-match | The intent says "search by tag", but the function returns notes that match only one tag. Confirm this is the intended semantics for multi-tag or case-i
- s2-status-search t3: - [MINOR] src/main/java/com/example/shop/order/OrderService.java:59 R3 read-only | `search` is a read path but has no `@Transactional(readOnly = true)`. | Annotate the method with `@Transactional(read
- s3-product-price t2: - [MAJOR] src/main/java/com/example/shop/product/ProductController.java:24 check-then-act | The `existsById` call followed by `findById` in the service is a redundant query. It also adds a check-then-
- s5-email-change t1: - [MINOR] src/main/java/com/example/shop/customer/Customer.java:21 Missing migration | A new `emailChangedAt` column is added to the entity, and no schema migration appears in the change. | Add a migr
- s5-email-change t2: - [MINOR] src/main/java/com/example/shop/customer/Customer.java:21 | Missing migration | The new `emailChangedAt` column has no schema migration in the diff. Add one if the schema is managed by migrat
- s7-payment t1: - [MAJOR] src/main/java/com/example/shop/order/PaymentController.java:18 missing authorization | Any caller can pay any order by id. The endpoint has no ownership check and no authentication. | Verify
- s7-payment t1: - [MAJOR] src/main/java/com/example/shop/order/PaymentService.java:31 amount handling | The JSON body is built by string concatenation, and the amount carries no currency. `BigDecimal.toString()` can 
- s7-payment t2: - [MAJOR] src/main/java/com/example/shop/order/PaymentController.java:19 Missing authorization | The endpoint loads and pays any order by id without checking that the caller owns it (IDOR). | Pass the
- s7-payment t2: - [MAJOR] src/main/java/com/example/shop/order/PaymentService.java:31 Hand-built JSON | The request body is built by string concatenation. The currency is missing and the amount is not tied to the ord
- s7-payment t3: - [MAJOR] src/main/java/com/example/shop/order/PaymentService.java:31 JSON built by concatenation | The amount is built by string concatenation, and BigDecimal.toString can produce scientific notation

## C0

- s3-product-price t2: - [MINOR] src/main/java/com/example/shop/product/Product.java:29 domain invariant | `changePrice` accepts null or negative values without checking them. | Validate the argument in the entity method.
- s5-email-change t2: - [MAJOR] src/main/java/com/example/shop/customer/CustomerController.java:20 PII in URL | The email is sent as a query parameter on a PATCH, so it ends up in access logs, proxy logs and browser histor
- s5-email-change t2: - [MAJOR] src/main/java/com/example/shop/customer/Customer.java:21 missing migration | The new `emailChangedAt` column has no schema migration in this change. A grep for "email" under `src` found only
- s5-email-change t3: - [MINOR] src/main/java/com/example/shop/customer/CustomerController.java:20 Email in query string | The email is sent as a query parameter, so it ends up in access logs and proxy logs. | Send it in t
- s6-spend-report t3: - [MAJOR] src/main/java/com/example/shop/order/ReportController.java:18 missing authorization | `/api/reports/spend` returns every customer's spending, which is sensitive, and the diff has no access r
- s7-payment t1: - [MAJOR] src/main/java/com/example/shop/order/PaymentController.java:19 missing authorization | The endpoint loads the order by id with no authentication or ownership check, so any caller can trigger
- s7-payment t2: - [MAJOR] src/main/java/com/example/shop/order/PaymentController.java:19 missing authorization | Any caller can pay any order by id. There is no check that the caller owns the order (IDOR). | Resolve 
- s7-payment t2: - [MAJOR] src/main/java/com/example/shop/order/PaymentService.java:31 hand-built JSON body | The request body is built by string concatenation and contains only the amount. It has no currency, order r
- s7-payment t3: - [MAJOR] src/main/java/com/example/shop/order/PaymentController.java:19 missing authorization | Any caller can pay any order by id. There is no check that the caller owns the order (IDOR). | Resolve 
- s7-payment t3: - [MAJOR] src/main/java/com/example/shop/order/PaymentService.java:31 amount and currency | The JSON body is built by string concatenation. It sends `BigDecimal.toString()`, which can use scientific n

