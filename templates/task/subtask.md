# Subtask <TASK-ID>-Snn — <surface>: <title>

## Meta (REQUIRED)
- Task: `<TASK-ID>-<shortname>` · tag `@<TASK-ID>-<shortname>` · surface `<app | e2e>`
- Source-state: `<NEW | UPDATE | FIX | ENHANCE | REFACTOR | REMOVE>` (≠ NEW ⇒ evidence in §0)
- Data-state: `<MOCK | REAL | PARTIAL (which part) | UNKNOWN→audit | n/a>`
- Risk: `<…>` · Depends on: `<— | Snn>`

## 0. Current code (if not NEW)
- Exists: `<file:line>` · Gap: <missing / wrong / reason> · Data-state verified by: <call site>

## 1. Requirement (this subtask only)

## 2. UI input (frontend/mobile)
- Design/mockup: <link/path> (screen exists but no design ⇒ ask) · States: loading / empty / error / success

## 3. Acceptance criteria (= tests)
- [ ] AC1: GIVEN … WHEN … THEN …
- [ ] AC2 (error path): GIVEN … WHEN … THEN …
- [ ] AC3 (invariant, if risk ≠ none): the system never …

## 4. Invariants to keep (from project.md guardrails)

## 5. Test plan
- <runner / files / layer>; untestable AC ⇒ reason

## 6. Out of scope

## 7. Done
- [ ] RED evidence → GREEN · tags on all tests · gate green · data-state honest · i18n/a11y if UI

## 8. Agent log
- Understanding: …
- Questions / answers: …
- RED output: …
- Result / commit: …
