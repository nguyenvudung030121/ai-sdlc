# Step 3 — BUILD: RED → GREEN → FAST → EDGE

**RED.** One or more tests per AC (with `SDLC_TRACE_TAG` on — SessionStart says so — each file carries the trace tag of levels.md in a comment or test name), in the layer INTAKE picked
(`references/test-layers.md`): a boundary change starts with its **integration** spec — run it with `bash ai-sdlc/bin/sdlc testdb run <app> --int -- <APP_<id>_INT with your file>`.
Run it; it must fail **for the expected reason**. Keep the failing output (FULL: paste into subtask §8).
A test that passes before the code exists is a wrong test — fix the test, don't conclude "already implemented". The gate checks it too: at VERIFY
the new and changed unit-test files run against the merge-base code (G5 proof, jest/vitest), and a file whose tests all pass there WARNs.
App without a test runner ⇒ say "no test gate for <app>" explicitly; never write fake tests.

Run **only the test file(s) you wrote or changed** while building (e.g. `node --test <file>`, `npx jest <file>`, `npx vitest run <file>`, `flutter test <file>`). The tests related to the change run once, in the gate.

**GREEN.** Before the first edit, list every place the change must reach: callers, tests, fixtures, config, exports (`git grep` the names you change).
That list is the scope; features nobody asked for are not. Then stop at the first rung that fully does the job:
1. Does it need to exist? Leave out options and flexibility nobody asked for; name them in one line in the hand-off.
2. The repo already has it (a helper, component, service or pattern — INTAKE step 8 searched): use it the way the code around it does.
3. The standard library or a platform feature — unless the project has its own: a house component beats a native widget.
4. A dependency already installed. Never a new one for a few lines (a new one needs the user's OK anyway).
5. One line a reader gets at a glance.
6. Otherwise the least code that works: no abstraction, wrapper, option or config nobody asked for.
Small never cuts validation at a trust boundary, error handling that prevents data loss, security, accessibility, or anything an AC asks for.
A deliberate shortcut with a known limit (a map in memory instead of a shared store, a fixed page size, one instance only) gets one comment:
`shortcut: <the limit>, <when to upgrade>` — `sdlc debt` lists them. The project's comment rule in `ai-sdlc/project.md` wins over this.
A bug: `references/bug.md` step 4. Put it in the right layer, shaped like the golden file for that kind of code (`sdlc rules`). Change code, not tests; if a test must
change, intake was wrong — go back, note why. After schema/codegen changes, regenerate before typechecking
(stale generated code produces fake type errors).

**FAST.** Read the time the runner printed for the test file you just wrote. Above the project's budget per test (`APP_<id>_TEST_SLOW_MS`, default 300 ms;
G12 measures it at VERIFY) find the expensive part and fix it now, before EDGE copies it into more tests: queries that scan the whole rendered tree,
real-time waits (sleeps, debounce, fixed delays) instead of controlled time, more rendered data than the AC needs. The project's rules
(`ai-sdlc/project.md`, the app's `testing.md`) say how for its stack. Logic that needs many cases belongs in a cheaper layer (`references/test-layers.md`).

**EDGE.** Test the branches that carry business meaning: the boundaries the request is about (`>` vs `>=`, 0 / 1 / many, rounding), empty or missing input,
no permission, upstream failure (network, AI provider, storage), special characters where text is parsed or stored. A purely technical branch (a null guard
before a call that cannot get null, logging, a defensive default) needs no test of its own — a test per `if` costs tokens and buys nothing.

**Always**
- Some test runners do not type-check (e.g. ts-jest with `isolatedModules`): green tests are not a clean typecheck. The gate measures the typecheck (G4) once at VERIFY —
  don't run it separately while building.
- A hook lints every file right after you edit it (apps whose `LINT` takes `{files}`; whole-project linters run in the gate); fix what it reports before moving on.
  Never run a lint script that auto-fixes.
- Writing or changing an e2e spec ⇒ read `bash ai-sdlc/bin/sdlc checklist e2e-specs` first (the gatekeeper applies it to spec files).
  An integration spec ⇒ `bash ai-sdlc/bin/sdlc checklist integration-specs` (real service and DB, its own data, refused cases too).
- Follow the project's text/i18n, comment and layering rules from `ai-sdlc/project.md`.
- Out-of-scope issue found ⇒ write it down as a follow-up, don't fix it in this change.

Report: tests added + RED output · files changed and why · final test/typecheck/lint numbers · ACs not covered + why ·
guardrails touched and how they were kept.
