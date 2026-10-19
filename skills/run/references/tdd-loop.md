# Step 3 — BUILD: RED → GREEN → EDGE

**RED.** One or more tests per AC, each file carrying the trace tag (see levels.md) in a comment or test name.
Run it; it must fail **for the expected reason**. Keep the failing output (FULL: paste into subtask §8).
A test that passes before the code exists is a wrong test — fix the test, don't conclude "already implemented".
App without a test runner ⇒ say "no test gate for <app>" explicitly; never write fake tests.

Run **only the test file(s) you wrote or changed** while building (e.g. `node --test <file>`, `npx jest <file>`, `npx vitest run <file>`, `flutter test <file>`). The tests related to the change run once, in the gate.

**GREEN.** Smallest change that turns the tests green, in the right layer, shaped like the golden file for that kind of code (`sdlc rules`). Change code, not tests; if a test must
change, intake was wrong — go back, note why. After schema/codegen changes, regenerate before typechecking
(stale generated code produces fake type errors).

**EDGE.** Cover error and boundary branches: empty/null input, boundaries (`>` vs `>=`, 0 / 1 / many), missing record, no permission, upstream failure
(network, AI provider, storage), special characters (unicode, quotes) where text is parsed or stored. Every new `if/else` you wrote has a test that goes through it.

**Always**
- Some test runners do not type-check (e.g. ts-jest with `isolatedModules`): green tests are not a clean typecheck. The gate measures the typecheck (G4) once at VERIFY —
  don't run it separately while building.
- A hook lints every file right after you edit it (apps whose `LINT` takes `{files}`; whole-project linters run in the gate); fix what it reports before moving on.
  Never run a lint script that auto-fixes.
- Writing or changing an e2e spec ⇒ read `bash ai-sdlc/bin/sdlc checklist e2e-specs` first (the gatekeeper applies it to spec files).
- Follow the project's text/i18n, comment and layering rules from `ai-sdlc/project.md`.
- Out-of-scope issue found ⇒ write it down as a follow-up, don't fix it in this change.

Report: tests added + RED output · files changed and why · final test/typecheck/lint numbers · ACs not covered + why ·
guardrails touched and how they were kept.
