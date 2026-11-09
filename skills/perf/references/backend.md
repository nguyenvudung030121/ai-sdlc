# Perf — backend (Node / NestJS / Prisma; any HTTP API) with k6

## Scenario
- One endpoint or one user journey per scenario (`http` template). Steady phase ≥ 30 s after the warm-up; `--steady 60s` for noisy endpoints.
- Question decides the executor: "how slow at normal load" ⇒ `constant-vus`; "can it hold N req/s" ⇒ `constant-arrival-rate`; "where does it break" ⇒
  `ramping-arrival-rate` in steps (report the step where p95 or errors jump).
- Realistic data: the endpoint over 10 rows says nothing about 100 000. State the seed size in the module file; ask the user for the seed command.
  Seed into a container of its own (own project / sprint / account), never into one e2e or other tests read (a shared test DB's fixture project
  is one) — or ship a cleanup script next to the seed script and run it when the perf work ends (SKILL step 2).
- Auth: log a test user in once in `setup()` with credentials the user exports (`PERF_USER`/`PERF_PASS`); never read `.env`, never real accounts.
- `check()` every response (status and one body field): a fast 500 is not fast.

## Read the numbers
- p95/p99 rise with load while the app's CPU stays low ⇒ waiting: DB, locks, connection pool, an upstream call. CPU near 100 % ⇒ compute: profile it.
- Errors appearing under load ⇒ pool or rate limits, timeouts, memory — report them before any latency number.

## Find the cause (ask the user to restart the app with a flag when needed; do not restart it yourself)
- CPU: `node --cpu-prof` on the server process during a k6 run → open the `.cpuprofile` (Chrome DevTools) and name the hot functions with `file:line`.
- Queries: count per request — Prisma `new PrismaClient({ log: ['query'] })` or `DEBUG=prisma:query`; queries growing with rows ⇒ N+1
  (`include`/`select`, `in` batching). Slow query ⇒ `EXPLAIN (ANALYZE, BUFFERS)` against the test DB; seq scan on a large table ⇒ missing index.
- Pool: Prisma `connection_limit` vs concurrent requests; waits there look like slow queries.
- Payload and work on the request path: unpaginated lists, huge JSON, sync `fs`/`crypto`, AI or file work without a queue or timeout.
- Checklists with perf lines: `db-prisma`, `backend-nestjs`.

## Typical fixes (each one is a task through ai-sdlc:run, measured again)
Batch or `include` instead of a query per row · index the filter/sort columns (new migration) · paginate · `select` fewer fields · move slow work off the
request path · cache only with an invalidation rule the user agrees to · raise the pool only if the database has the capacity.
