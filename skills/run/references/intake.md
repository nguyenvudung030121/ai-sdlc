# Step 2 — INTAKE: prove you understood before writing code

A question here is cheaper than a rework after review.

1. Read `ai-sdlc/project.md`: decisions (apply them, don't re-ask), PENDING items (touching one ⇒ stop and ask), guardrails, known traps.
   Then run `bash ai-sdlc/bin/sdlc rules <paths you expect to touch>` and read only the files it lists:
   `confirmed` = binding (architecture, conventions, golden files) · `draft` = a hint, check it against the golden files before relying on it ·
   nothing listed ⇒ imitate the code around you. Before writing a new file of some kind, open its golden file and mirror its structure.
   Code around you contradicts a confirmed rule ⇒ your new code follows the rule; the old code is a follow-up; say so and `sdlc log agent` it.
   Ask only when following the rule would mean changing that old code inside this task.
   Also `bash ai-sdlc/bin/sdlc specs <paths>`: what the product is already known to do there (`confirmed` binding · `draft` verify in code; a `docs:` line
   names repo documents to read only where the code is unclear — never the truth). When starting from an SRS, business request, or planning task where `<paths>` are not yet known, read `ai-sdlc/specs/index.md` and the matching module specs **first** to identify current rules, conflicts, and `paths:`, then inspect the real code at those paths instead of scanning the whole repo. The user's current
   instruction beats any spec. Nothing covers the area ⇒ you learn it from the user and the code, and record it at step 5.
   Unless `SDLC_E2E=off`, then run `bash ai-sdlc/bin/sdlc e2e plan`: which end-to-end suites run for this change and which specs cover it. A user flow changes but no spec covers it ⇒ at FULL
   add an e2e subtask; at LIGHT add or extend a spec yourself. e2e runs automatically at VERIFY — plan its needs now (data/seed, servers) and tell the user if something must be started.
2. Read the **real code** of the area: entry points, the service/data layer, the schema, the client API wrapper. Do not conclude from README/CLAUDE.md.
   FULL level or a bug fix: then `bash ai-sdlc/bin/sdlc audit offer <paths>` and follow `references/audit-offer.md` (an audit of the area first, a recent
   report's findings, or nothing) — before mapping ACs, so findings the user folds in become ACs too.
3. Label each component you will touch:
   - **Source-state:** NEW · UPDATE (exists, incomplete) · FIX (exists, wrong) · ENHANCE (non-functional) · REFACTOR · REMOVE · SKIP (already right). Every label except NEW needs `file:line`.
   - **Data-state** (if `SDLC_DATA_STATE=on`, see `ai-sdlc/data-state.md`): MOCK · REAL · PARTIAL (say which part is which) · UNKNOWN (audit first, update data-state.md in the same change).
   - **Data / Search pipeline contract** (when touching large-file I/O, Parquet/Arrow/Polars/DuckDB, or OpenSearch/ECS): confirm (or read from `ai-sdlc/project.md` / `specs/`) before coding:
     (1) max single file size & daily volume · (2) worker RAM ceiling · (3) target ECS version/subset & `dynamic` mapping policy ·
     (4) deterministic `_id` & DLQ/retry contract (`indexed + dlq == total`) · (5) target OS/filesystems (Linux ext4/XFS vs Windows NTFS).
4. Evidence rules (learned the hard way):
   - A call site proves an API call; a type import does not (`import type` is erased).
   - A wrapper module may hide the HTTP client — follow the call chain to the actual request.
   - Zero grep hits is not evidence of absence; a wrong pattern looks the same. Re-check with a broader pattern.
   - Enumerate counted things (models, routes); never count within a guessed line range.
5. Write 3-5 sentences "I understand this as …" in business language (FULL: in the subtask log §8).
6. Map every AC → test (file, **layer**: unit / integration / e2e — decide with `references/test-layers.md`). A boundary change (route, guard/permission,
   validation, multi-table write or non-trivial query, a bug at the HTTP/DB boundary, a constraint in the schema) gets an **integration** spec when the app has
   `APP_<id>_INT`; an app that needs one but has no integration setup ⇒ say so in the plan (a follow-up, or a subtask when the user agrees). AC that cannot be
   tested yet ⇒ say why; never drop it silently.
7. List questions: **blocking** (ask now) vs **non-blocking** (note, continue).

8. **Search before you create.** Before writing a helper, component, hook or taking a dependency, look for what the repo already has (grep the feature folder, the shared UI/common
   folders, the golden files). Large search? `ai-sdlc:scout` can do it and return 5 candidates. Reuse or extend before adding; a new package needs the user's OK (a hook asks).
9. **Checkpoint / Plan gate:**
   - **Database structure changes** (new table or relation, a column's type, nullability or uniqueness): follow `references/db-design.md` now — the user's ok on the design, then the saved `db-design.md`, then the migration, at every level; a design the user gave in the request is saved too. FULL: show it with the plan, one stop for both.
   - **LIGHT:** run `bash ai-sdlc/bin/sdlc progress set BUILD "<goal; AC -> test map; files>"` (gitignored in `ai-sdlc/.state/` so a compacted, interrupted, or cross-platform session can `resume`), then go straight on to BUILD.
   - **FULL:** end INTAKE with a short plan for the user: "I understand this as … · I will change: <files/areas> · tests: <list> · risks/open points". Then **stop and wait for the user's ok** before BUILD (in a non-interactive run, end the turn with the plan).
   - **MICRO:** goes straight on.

Exit: state labels have evidence · every AC mapped · no blocking question open.

Stop and ask when: an AC has several readings · a PENDING decision is touched · an architecture choice is implied (e.g. new permission model). Docs and code disagree ⇒ code wins: follow it, note the stale doc as a follow-up.
