# Step 5 — RECORD: keep what you learned (LIGHT/FULL, only when there is something to keep; skip for MICRO)

Specs are filled lazily from three sources only: what the **user told you**, what you **read in the code**, what **this task decided**
(or researched for the whole system by `/ai-sdlc:survey` — `source: survey`; extend those the same way).
A spec's `docs:` lists repo documents (requirements, user stories) to read where the code is unclear: context, never the truth — the running code is.
Never invent behavior, never copy a document you did not read.

## Record when any of these holds (no spec covers the paths yet ⇒ create one — that is not a reason to skip)
- The user answered a business question, or described a rule/behavior in the request.
- The task changed or added product behavior (what a user, a caller or the data sees).
- A rule you found in code decided how you built this change (validation, state transition, permission, calculation, side effect) and no spec has it yet.

Skip **only** for: a refactor, a fix that restores behavior a spec or test already states, styling/copy tweaks, dependency or config changes, tests only —
and say which in the hand-off ("nothing to record: refactor").

Do NOT record: obvious CRUD, framework behavior, implementation detail (that belongs in `ai-sdlc/rules/`), or anything you are unsure of
(put unsure items under *Open questions*).

## How
0. `ai-sdlc/` is **local and git-ignored** in the project repo: write specs there, never `git add` them to the project's commit (git refuses, and the attempt wastes a turn).
1. `bash ai-sdlc/bin/sdlc specs <paths you touched>` — a covering spec? Extend it. None? `bash ai-sdlc/bin/sdlc specs new <module> <path-prefix>…`.
2. Add one line per fact, `WHEN … THEN …` or `RULE …`, ending with its source tag: `[user YYYY-MM-DD]` · `[code path]` · `[task T-xxxx]`.
3. Fix a line that your work proved wrong instead of adding a contradicting one; mention the correction in the hand-off.
4. Editing a `confirmed` spec ⇒ set its `status: draft` (the user re-confirms). Never set `confirmed` yourself.
5. In the hand-off message list what you recorded ("Recorded 3 items in specs/epics.md (draft): …") so the user can review it.

## Which source wins when they disagree
the user's current explicit instruction > `confirmed` spec > what the code does today > `draft` spec.
- User vs `confirmed` spec ⇒ follow the user, update the spec (it becomes draft again).
- Code vs spec ⇒ don't silently follow either: if the task depends on it, ask; otherwise note it under Open questions.
- A `draft` spec is a hint, not a requirement: verify it against the code before relying on it.
