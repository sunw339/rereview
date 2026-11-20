# Team review rules

Each `## ` section is one rule. Optional lines inside a section:

- `applies: <glob>, <glob>`: send the rule only when a matching file is reviewed
  (keeps the reviewer's prompt small). Without it the rule applies to every file.
- `severity: blocker | major | minor`: how a violation is reported.

Only the sections are sent to the reviewer; this header is not.
Personal rules for this repo: `.claude/rereview/rules.local.md` (gitignored).
Personal rules for every repo: `~/.claude/rereview/rules.md`.
Rules that a regex can check go in `checks.tsv` instead: they run for free.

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
