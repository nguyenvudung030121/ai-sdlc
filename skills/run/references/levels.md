# Step 0 — pick the level (ceremony scales with risk)

| | MICRO | LIGHT (default) | FULL |
|---|---|---|---|
| When | **no source file touched**: docs, config, assets, i18n JSON, comments in non-source files | 1 surface · risk `none` · no UNKNOWN data-state area · one session | ≥2 surfaces · OR risk ≠ `none` · OR touches UNKNOWN area · OR multi-session |
| Paperwork | none | none in git — local checkpoint via `sdlc progress` (`ai-sdlc/.state/`) | task folder: `index.md` + `PROGRESS.md` + `Snn-*.md` |
| Who codes | you | you | one `dev` agent per subtask, one after another on the task branch — not in worktrees (they check out tracked files only, so the local `ai-sdlc/` is missing, and they branch from the default branch) |
| Tests | none required | test-first where the app has a runner | test-first + edge branches; impact analysis |
| Plan approval | no | no | **yes** — present the plan at the end of INTAKE, wait for the user's ok |
| Gate | `--fast` | `--full --e2e` (G5: whole suite within `SDLC_SUITE_BUDGET`, else related tests) | `--full --e2e --all-tests` (whole suites) |
| Review | no | `sdlc review tier`: a self-review for a small, low-risk diff, else the gatekeeper | gatekeeper |
| Test tag (only with `SDLC_TRACE_TAG` on; off by default) | — | `@<branch without prefix>` | `@<TASK-ID>-<shortname>` (= branch without prefix) |

**Risk classes:** `rbac` (permissions/auth) · `secret` (keys, tokens, encryption) · `public-exposure` (unauthenticated routes, share links) · `ai` (AI features that read/write user data) · `data-migration` (schema/data changes) · `none`.

A surface is one deployable app (`SDLC_APPS` in config), plus `e2e` when cross-app tests are needed.

Rules:
- **Mechanical rule, not a judgement call:** changing any source file (an app's `SRC_RE`) is at least LIGHT, however small or "trivial" — it gets one review (a small, low-risk diff: your own checklist review, `sdlc review tier`). MICRO is only for changes that touch no source file.
- **A covering e2e spec lifts the level to at least LIGHT**: before choosing MICRO run `bash ai-sdlc/bin/sdlc e2e plan <paths you expect to touch>`; if it says e2e applies, the change gets the full VERIFY (`gate --full --e2e`) even if it is only a label or style tweak — specs assert on text and layout.
- MICRO that turns out to touch logic ⇒ upgrade to LIGHT, add tests.
- Unsure between two levels ⇒ pick the one whose criteria fit best, say which and why in one line, and log it (`sdlc log agent`). The user can redirect.
- MICRO skips RECORD; LIGHT/FULL record only when the user stated a rule or the task changed product behavior (`references/record-specs.md`).
- LIGHT: record the one-line checkpoint at the end of INTAKE (`sdlc progress set BUILD "<goal; AC -> test map; files>"`), log dead ends with `sdlc progress fail`, update major phase changes (`sdlc progress step <STEP>`), and mark `sdlc progress done` at HAND-OFF so interrupted or cross-platform sessions can `resume` with zero git paperwork.
- FULL: update `PROGRESS.md` **before** each step change so a crashed session can resume.
