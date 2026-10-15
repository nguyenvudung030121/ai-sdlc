# Step 0 — pick the level (ceremony scales with risk)

| | MICRO | LIGHT (default) | FULL |
|---|---|---|---|
| When | docs / copy / config / comments, no logic change | 1 surface · risk `none` · no UNKNOWN data-state area · one session | ≥2 surfaces · OR risk ≠ `none` · OR touches UNKNOWN area · OR multi-session |
| Paperwork | none | none — the branch name is the id | task folder: `index.md` + `PROGRESS.md` + `Snn-*.md` |
| Who codes | you | you | one `dev` agent per subtask (parallel only if independent; use worktree isolation for parallel runs) |
| Tests | none required | test-first where the app has a runner | test-first + edge branches; impact analysis |
| Gate | `--fast` | `--full` | `--full` |
| Gatekeeper | no | yes | yes |
| Test tag | — | `@<branch without prefix>` | `@<TASK-ID>-<shortname>` (= branch without prefix) |

**Risk classes:** `rbac` (permissions/auth) · `secret` (keys, tokens, encryption) · `public-exposure` (unauthenticated routes, share links) · `ai` (AI features that read/write user data) · `data-migration` (schema/data changes) · `none`.

A surface is one deployable app (`SDLC_APPS` in config), plus `e2e` when cross-app tests are needed.

Rules:
- MICRO that turns out to touch logic ⇒ upgrade to LIGHT, add tests.
- Unsure between two levels ⇒ ask one question stating what each choice costs.
- MICRO skips RECORD; LIGHT/FULL record what they learned (`references/record-specs.md`).
- FULL: update `PROGRESS.md` **before** each step change so a crashed session can resume.
