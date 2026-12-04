---
name: survey
description: Learn the whole system once — research every module of every app from the source code and write ai-sdlc/specs (draft, every line with its code evidence), fill the empty rule files, ask the user about conflicts. Writes only inside ai-sdlc/. On demand — the whole project, one module, or resume.
disable-model-invocation: true
argument-hint: "[<module> | resume | map]"
---

# AI-SDLC survey — what the product does, from its source code

Daily work records specs lazily, one task at a time. This command researches the whole system up front, so every later task starts from facts.
Tokens are not the constraint here; accuracy is.

**Ground rules (the user's, not negotiable)**
- **The running code is the truth.** Repo documents (requirements, user stories — e.g. `backend/documents/`, `.kiro/specs/`, `docs/`) are read only
  where the code is unclear, and linked from the spec (`docs:`) for later; never copied as facts. A conflict between them is asked, not decided.
- **Write only inside `ai-sdlc/`** — specs, empty rule files, `queue.md`. No code, test, document, config or git change in the project, on any branch.
  Running nothing that changes state (no tests, builds, servers, migrations).
- Everything is `draft` until the user confirms it (`sdlc specs confirm`), so a hint until then — never binding.

Arguments: none = the whole project (a project with more than ~15 modules: propose one module first, as a pilot) · `<module>` = only that module
(re-researched if done) · `resume` = continue the todo list · `map` = step 1 only. A session above several projects: one project at a time, every
command inside it (`cd <project> && …`), every agent prompt naming the folder.

## 0. Before anything
`git status --porcelain > /tmp/sdlc-survey-start.txt` — the project's working tree as you found it; step 5 checks nothing else changed.
`bash ai-sdlc/bin/sdlc specs survey` — an earlier survey's map and progress (then go to step 2 or 3), `bash ai-sdlc/bin/sdlc rules status`.

## 1. Map the modules (once; the user approves it)
- One `ai-sdlc:scout` per app (`SDLC_APPS`, dirs from `ai-sdlc/sdlc.config.sh`), all in one message so they run in parallel: "module map of `<app dir>`:
  its feature modules with path prefixes, file count, entry points (routes/controllers, consumers, cron jobs · screens/routes), and the repo documents
  that describe the same feature (search the repo's doc folders by the feature's name)".
- A module = one feature area with its own entry points: a backend module, a frontend feature/route folder, a mobile feature. The same feature in two apps
  is two modules, named `<app>-<feature>` (e.g. `backend-facility`, `frontend-facility`, `mobile_app-facility`) — each surveyor reads one codebase, and
  their specs name each other as related. Shared/technical folders (utils, config, generated code, design system) are no modules: rules cover them.
- Show the map as one table — module · app · path prefixes · files · documents — and ask the user to approve or adjust it (one message; adjust in chat).
- Then, per approved module: `bash ai-sdlc/bin/sdlc specs new <module> <prefix>... --survey [--docs <doc path>...]` (a placeholder, `status: empty`,
  ignored by daily work until researched), and one row per module in `ai-sdlc/specs/index.md`.

## 2. Empty rule files
`sdlc rules status`: an app whose rule files are `empty` gets init's rules scan for those files only
(`../init/references/rules-scan.md`, `${CLAUDE_SKILL_DIR}/../init/references/rules-scan.md`, one scout per app in parallel, no file-count budget). Drafts only; existing drafts are extended, never rewritten.
The surveyors read these rules, so this comes first.

## 3. Research, module by module
`bash ai-sdlc/bin/sdlc specs survey` lists the `todo` modules. Spawn one `ai-sdlc:surveyor` per module, up to 5 in one message (they run in parallel),
in the foreground, and wait for all of them. Each prompt gives: the spec file · module · path prefixes · its `docs:` · related modules (the same feature in
the other apps) · the app's rule files · `ai-sdlc/project.md` (Decisions, Guardrails). Repeat until nothing is `todo` (or only the module you were asked for).
- `SPLIT:` in a report ⇒ narrow that spec's `paths:` to what it covered, create placeholders for the rest (`specs new … --survey`), research them in the next batch.
- A report that is empty or off-task ⇒ that module again, once; still nothing ⇒ leave it `todo` and say so.

## 4. Conflicts — the user decides
After each batch, ask about its CONFLICTS: AskUserQuestion / `ask_question`, at most 4 questions per round, the surveyor's options, "the code is right" first (the user's default).
- Record each answer in that module's spec as a fact tagged `[user <YYYY-MM-DD>]` and take it out of *Open questions*.
- "The code is wrong" ⇒ the spec records the intended behavior with `[user …]`, and `ai-sdlc/queue.md` gets a bug row (module, `path:line`, expected vs actual).
  Nothing is fixed now: code and documents change only when the user says so.
- "The document is outdated" ⇒ a line under the spec's *Open questions*: `doc outdated: <doc path#section> — <what the code does>` (a list for the user;
  the document itself is not touched).
- Not answered ⇒ it stays under *Open questions*.

## 5. Close
- `git status --porcelain` must equal `/tmp/sdlc-survey-start.txt` (`ai-sdlc/` is not part of git). Anything else changed ⇒ say exactly what and stop —
  never revert it yourself.
- Report: `bash ai-sdlc/bin/sdlc specs survey` (done / todo) · facts and open questions per module · conflicts asked / answered / left · bugs queued ·
  outdated documents noted · rule files filled.
- Offer to confirm what the user has reviewed: `bash ai-sdlc/bin/sdlc specs confirm <module>` (the hook asks them, one module at a time or `all`).
  Confirmed specs bind the agents and the gatekeeper — confirm only what the user has read.
