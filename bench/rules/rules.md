# Team review rules

<!--
How rereview reads this file (this comment is not sent to the reviewer):
- Each "## " section is one rule. Optional lines inside a section:
    applies: <glob>, <glob>     send the rule only when a matching file is reviewed (keeps prompts small)
    severity: blocker | major | minor
- Anything written outside "## " sections (a plain bullet list, ### headings) is sent
  as one "General rules" block for every review, so nothing is silently dropped.
- Personal rules: .claude/rereview/rules.local.md (this repo, gitignored), ~/.claude/rereview/rules.md (all repos).
- Rules a regex can check go in checks.tsv instead: they run for free.
- Conventions already in CLAUDE.md / AGENTS.md are also sent (include_claude_md=on, capped).
-->

## R1. Controllers never call repositories directly
applies: **/*Controller.java, **/*Controller.kt
severity: major
Controllers depend on services only. Transactions and entity-to-DTO mapping live in the service layer.

## R2. API responses are DTOs, never JPA entities
applies: **/*Controller.java, **/*Controller.kt
severity: major
Returning an entity leaks lazy associations (LazyInitializationException / N+1 during serialization) and couples the API to the schema.

## R3. Read-only service methods use @Transactional(readOnly = true)
applies: **/*Service.java, **/*Service.kt
severity: minor

## R4. New behaviour comes with a test
severity: major
A change that adds or changes behaviour includes or updates a test that would fail without it.

## L-0002. Services take time from an injected Clock, never Instant.now()
applies: **/*Service.java
severity: minor
learned-from: alice · PR#41 OrderService.java:88
Tests must be able to control time; Instant.now()/LocalDateTime.now() in services make that impossible.

## L-0003. Money is BigDecimal, never double or float
applies: *.java, *.kt
severity: major
learned-from: coderabbitai[bot] · PR#57 ReportService.java:23
Floating point loses cents when summing prices.
