# Checklist: integration specs (an entry point called for real, on the integration DB)

Applies when the diff changes integration specs (`APP_<id>_INT_RE`) or the boundary files that usually need one (`APP_<id>_INT_REQUIRED_RE`).
When to require one: `references/test-layers.md` (I1–I7).

BLOCK if:
- A boundary change of kind I1–I7 ships without an integration spec and the hand-off gives no reason ⇒ `[weak-test]` (a faked guard, repository or DB cannot
  fail when the wiring breaks — the bug class that only shows over HTTP).
- The spec fakes what it is meant to prove: the service, the repository/ORM client or the guard under test is mocked. Only true externals may be faked
  (AI providers, mail, storage, third-party HTTP).
- A permission/visibility spec (I2/I3) checks only the allowed path: no refused role, no other tenant/project, no missing credentials.
- An I5 spec asserts only the status code: the rows written, deleted or left unchanged are not checked.
- The app is booted differently from production: global pipes, prefixes, body parsers or filters set in `main` are missing (share one setup function instead).
- The spec relies on shared seed rows (a named project, a fixed user) instead of data it creates, or leaves rows behind (no cleanup).
- It changes shared rows (roles, settings, global config) without restoring them in `afterAll`/`finally`.
- Order dependence or fixed sleeps: a test that passes only after another one, or waits a set time instead of awaiting the result.
- It runs against any DB other than the integration DB (the setup must refuse a database whose name is not the integration one).

Flag:
- One spec file per entry point/area, named after it, next to the code; helpers (app boot, auth token, factories) shared, not copied.
- A known bug kept as an expected failure (`test.failing`) without the bug id in its name.
- Very slow setup per test (booting the app in `beforeEach` instead of `beforeAll`).
