# Which test layer — decide per AC at INTAKE, write it at RED

| Layer | Proves | Runs | Where it is configured |
|---|---|---|---|
| **unit** | one function/class; its collaborators are faked | the app's test runner, no DB, ms | `APP_<id>_TEST` (G5) |
| **integration** | one entry point for real: route → guard/auth → validation → service → real DB | in-process against the app's integration DB (`sdlc testdb create <app> --int`) | `APP_<id>_INT` (G11) |
| **e2e** | a user flow through the UI and the API | real servers / emulator, seconds per case | `APP_<id>_E2E` (G10) |

Ask in this order, for each AC:
1. Is it a main user flow visible in the UI? ⇒ an **e2e** spec as well (few, the main paths only).
2. Does the change cross a **boundary** (I1–I7 below)? ⇒ an **integration** spec. Faked collaborators cannot fail when the wiring breaks.
3. Otherwise ⇒ **unit**. Logic with many branches keeps its unit tests even when an integration spec exists — the layers do not replace each other.

**Pick the cheapest layer that proves the AC.** Rough cost per test: a pure function or hook — milliseconds; a component rendered in a DOM emulation —
about 100–500 ms; e2e — seconds. Logic (rules, formatting, filtering, state transitions) goes into pure tests; a rendered test proves only the wiring
(the right data reaches the screen, an action calls the right handler). Moving coverage to another layer (a slow rendered test replaced by an e2e spec)
is safe only when that layer is reliable — green on every run (G10 PASS, never FLAKY) — otherwise the gap is simply lost.

## Boundary changes that need an integration spec

| # | The change | Minimum integration spec |
|---|---|---|
| I1 | a route is added or changed (method, path, params, query, body binding) | one call that succeeds + one that is refused |
| I2 | guards, auth, permission/role decorators, pipes, interceptors, middleware | the matrix: each role allowed / refused, another tenant/project, no credentials, a disabled account |
| I3 | who may see or do what (permissions, sharing, membership, visibility) | I2 + "nothing leaks to another tenant/project" |
| I4 | validation that changes the accepted input (DTO, schema) | one valid + one invalid input → the documented error status |
| I5 | writes to several tables, transactions, cascades/deletes, unique constraints, raw SQL, non-trivial filters/search | the database state after the call, not only the status |
| I6 | a bug fix where the bug lived at the HTTP/DB boundary | the regression spec reproduces it at that layer (fails before the fix) |
| I7 | a schema change to constraints (unique, foreign key, on-delete) | the violating call → the right error |

## Data, Search, MCP & CLI boundaries (Python / DFIR / pipelines)

| # | The change | Minimum boundary / integration proof |
|---|---|---|
| D1 | parser, archive extractor, or binary reader | adversarial fixture (UTF-8 BOM, lone surrogates, `\x00` NUL, corrupt/truncated record, symlink/zip-bomb) — not clean 3-line ASCII alone |
| D2 | OpenSearch / search mapping, bulk ingestion, DLQ, PIT query | ephemeral container test (`G11`, e.g. `OpenSearchContainer`): strict ECS mapping acceptance, `indexed + dlq == total`, `PIT` leak count `== 0`, multi-index `unmapped_type` sort |
| D3 | MCP server or HTTP-to-stdio gateway | real stdio pipe framing test (`fd 1` stays valid JSON-RPC under heavy `stderr`, child process tree cleaned on timeout, oversized output spooled with `truncated: true`) |
| D4 | subprocess wrapper, file-lock ledger, or cross-OS path guard | `shell=False` + scrubbed `env` + `.bat`/`.cmd`/`@file`/flag rejection, canonical symlink containment, and lock-held load→append→verify |
| D5 | streaming large-file I/O or batch pipeline | `O(1)` memory scale-ladder check (`sdlc perf run <mod> <scen> --ladder ...` or `@pytest.mark.limit_memory`) proving memory stays flat as input scales ≥ 5–10× |

Recommended, not required: flows across several modules (create → add member → act); event listeners that write to the DB.
Not needed: pure logic, formatting, prompt text, logging, a refactor with no behavior change (say so), client-only changes.

## How the gate and the reviewer use it
- `APP_<id>_INT_REQUIRED_RE` lists the boundary **files** (routes, guards, DTOs, schema …). G11 WARNs when they change without an `INT_RE` spec in the diff;
  I5 is visible in the code, not the path — the reviewer judges it. The gatekeeper decides: missing for I1–I7 ⇒ `[weak-test]`, unless the hand-off says why none is needed.
- G11 runs the whole integration suite at `--full` (on the integration DB, pending migrations applied first) and judges failures against the merge base like G5.
- While building, run only your spec: `bash ai-sdlc/bin/sdlc testdb run <app> --int -- <APP_<id>_INT with your file>`.
- Known bugs the task does not fix stay as expected failures with their bug id (jest/vitest `test.failing`), so the fix that lands later turns them red and they get flipped.
- Writing one ⇒ `bash ai-sdlc/bin/sdlc checklist integration-specs` first.
