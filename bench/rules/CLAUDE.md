# Shop service

Team conventions (code review checks these):
- Controllers never call repositories directly; they depend on services.
- API responses are DTOs, never JPA entities.
- Read-only service methods use @Transactional(readOnly = true).
- New behaviour comes with a test that would fail without it.
- `orElseThrow()` always takes a supplier that throws NotFoundException (never the no-arg form).
- Services take time from an injected `Clock`, never `Instant.now()`.
- Money is `BigDecimal`, never `double` or `float`.
