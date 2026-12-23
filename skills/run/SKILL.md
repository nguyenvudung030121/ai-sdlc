---
name: run
description: Run the AI-SDLC workflow for any code change in a repo that has ai-sdlc/sdlc.config.sh (or in a folder holding such repos) — feature, bug fix, refactor, audit, or "resume" an unfinished task. Picks the paperwork level, enforces test-first and the ratchet gate, hands off to an independent gatekeeper. Use whenever the user asks to implement, fix or change code there, even if they never name the workflow.
argument-hint: "<what to do> | <TASK-ID> | resume"
---

# AI-SDLC router

Load only the reference for the step you are on (`references/…` paths are next to this `SKILL.md`, i.e. `${CLAUDE_SKILL_DIR}/` when set). Project specifics live in the project, not here:
`ai-sdlc/project.md` (decisions, guardrails, traps — read at INTAKE) · `ai-sdlc/rules/` (how the code is built — `sdlc rules` lists what applies) · `ai-sdlc/specs/` (what the product does, per module, recorded while working or researched by `/ai-sdlc:survey` — `sdlc specs <paths>`) · `ai-sdlc/sdlc.config.sh` (commands, flags) ·
`ai-sdlc/data-state.md` (only if `SDLC_DATA_STATE=on`). Tool shim: `bash ai-sdlc/bin/sdlc <gate|rules|specs|e2e|checklist|review|status|progress|bb|doctor>`.

**Resume** (`resume` / continuing an interrupted or rate-limited session across Claude Code, Gemini CLI or Antigravity): run `bash ai-sdlc/bin/sdlc progress`, `bash ai-sdlc/bin/sdlc status` and `git status` first. Switch to the task's branch if on the base branch, honour its `Tried and failed` list and `sdlc log`, and continue from its recorded step without repeating finished work.

## Pipeline

| # | Step | Do | Load |
|---|---|---|---|
| 0 | CLASSIFY | Pick MICRO / LIGHT / FULL. **Touching any source file is at least LIGHT** (MICRO = no source file touched). Unsure ⇒ pick the one that fits best, say which and why in one line, `sdlc log agent` it. Before MICRO, when `SDLC_E2E` is not `off`, run `bash ai-sdlc/bin/sdlc e2e plan <paths>`: if an e2e spec covers them it is at least LIGHT. | `references/levels.md` |
| 1 | BRANCH | `git checkout <base> && git pull && git checkout -b <prefix><slug>` before editing (hooks block edits on protected branches). | — |
| 2 | INTAKE | **First run** `bash ai-sdlc/bin/sdlc rules <paths you will touch>` and `… specs <same paths>` (or `bash ai-sdlc/bin/sdlc preflight <paths>` on hosts without a SessionStart hook, such as Antigravity) and read what they list (code edits are blocked until the rules were read). Unsure of `<paths>` (SRS, planning, or business request)? Read `ai-sdlc/specs/index.md` and matching module specs first to map rules & `paths:`, then read the real code at those paths (not repo docs). Map each AC → test and its **layer** (unit / integration / e2e: a boundary change — HTTP/DB I1–I7 or Data/Search/MCP/CLI D1–D5 — gets an integration/boundary spec). Ask blocking questions now. Unless `SDLC_E2E=off`, `sdlc e2e plan` shows which e2e apply; if `SDLC_CHECKPOINTS` is set, check `sdlc checkpoints --stage INTAKE --brief <paths>` so the user knows upfront if a manual external tool step will apply later. LIGHT: end INTAKE with `bash ai-sdlc/bin/sdlc progress set BUILD "<goal; AC -> test map; files>"`. FULL: also impact analysis + task folder. **New table or relation, or a column whose type, nullability or uniqueness changes: follow `references/db-design.md` before writing the migration, at LIGHT too** — the user's ok on the design (one they already gave in the request counts), then the design saved as `ai-sdlc/tasks/<branch without prefix>/db-design.md`, then the migration. Bug (existing behavior broken): reproduce first, RED = the regression test. FULL or a bug: `sdlc audit offer <paths>` — offer ⇒ ask the user once whether to audit that area first; report ⇒ read its findings in those files. | `references/intake.md` · `references/test-layers.md` · bug: `references/bug.md` · FULL: `references/change-impact.md`, `references/task-folder.md` · database structure: `references/db-design.md` · FULL or bug: `references/audit-offer.md` |
| 3 | BUILD | RED → GREEN → EDGE. LIGHT: do it yourself (record dead ends with `sdlc progress fail "<approach — why>"`, then `sdlc progress step VERIFY` when ready). FULL: one `ai-sdlc:dev` agent per subtask/surface, give it a context pack. | `references/tdd-loop.md` |
| 4 | VERIFY | **Once, after your last edit:** `sdlc gate --full --e2e --quiet` (omit `--e2e` when `SDLC_E2E=off`; FULL: add `--all-tests`, or keep scoped during inner fix rounds on slow multi-thousand-test suites and run `--all-tests` once before final hand-off) — G5 picks the scope itself: the app's whole suite while it fits `SDLC_SUITE_BUDGET` (the gate measures it), else the tests related to the change unless something calls for the whole suite; then e2e runs automatically when applicable (with `SDLC_E2E_START=agent` it starts the servers itself); read G0 first. Red ⇒ fix and re-run before step 6. When the diff adds or changes streaming / large-file I-O parsing or ingestion (`python-data-io`), also verify `O(1)` memory with `sdlc perf run <mod> <scen> --ladder ...` (or `@pytest.mark.limit_memory`). If the gate prints a `CHECKPOINTS` note for `VERIFY`, run `bash ai-sdlc/bin/sdlc checkpoints --stage VERIFY` and give the user the exact hand-off (what external tool/env to activate, steps to run, and what to report back). A green result is remembered for identical code, so the gatekeeper and later calls do not repeat it. | `references/verify.md` |
| 5 | RECORD | LIGHT/FULL. The task added or changed product behavior, or the user stated a rule or answered a business question ⇒ draft lines in `ai-sdlc/specs/`, each with its source; no spec covers the paths yet ⇒ create one (`sdlc specs new`). Skip **only** for a refactor, a fix restoring behavior a spec or test already states, styling/copy, dependency/config or tests-only changes — and say which: "nothing to record: refactor". | `references/record-specs.md` |
| 6 | REVIEW | LIGHT/FULL, once the gate is green (WARN lines are fine): `sdlc review tier`. **`self`** (small, low-risk diff — a mechanical rule: ≤ 40 source lines in ≤ 2 files, no risky path, no confirmed spec, no FULL task; after the gatekeeper's PASS the same rule measures only what changed since) ⇒ read your diff (after a PASS: `sdlc diff --since-review`) against `sdlc checklist self-review`, then `sdlc review self "<what you checked>"` (logged). **`gatekeeper`** ⇒ spawn a new `ai-sdlc:gatekeeper` (`gatekeeper` subagent) in an independent context — foreground on Claude Code (`run_in_background: false`); on Antigravity call `invoke_subagent` and end the turn to wait for reactive wakeup — and wait for its reply (it runs `sdlc review mark`, and on Claude Code a hook also records its verdict). A re-review is a new spawn too, given the earlier BLOCK items — never SendMessage / `send_message` to an earlier gatekeeper and never poll `sdlc review status` in a loop: SendMessage returns at once, so its verdict arrives later than your next step. Unsure on any checklist line ⇒ gatekeeper anyway. **BLOCK** ⇒ one fix round (you or `ai-sdlc:fixer`) for every must-fix *and* should-fix item, then repeat 4-6 (the re-review covers the delta; after a BLOCK the tier always says gatekeeper). `sdlc review status` shows the round: at `SDLC_REVIEW_MAX_ROUNDS` (3) BLOCKs stop — status card, `NEEDS_HUMAN review-limit`, the open items and the options. **PASS with should-fix items** ⇒ no round for them alone (a round re-runs the gate and a review); list them as left for later. | `checklists/self-review.md` |
| 7 | HAND-OFF | `sdlc ready` must say yes (a green gate and a review on exactly this code; it reads state, runs nothing — the pre-push hook and `bb create-pr` ask it too). If `sdlc ready` lists external checkpoints (`checks:`), run `bash ai-sdlc/bin/sdlc checkpoints` and include a clear 3-part guide for the user in the status card: **(1) what external tool/environment to activate now, (2) exact steps to run from the runbook, and (3) what to do/report once done** (during `/ai-sdlc:night`, never wait — `night` records it in `report.md` under `Needs you`). LIGHT: `sdlc progress done`. Commit on the feature branch. PR only if `SDLC_PR=bitbucket` or the user asks. Finish with the status card. Bot review comments ⇒ `ai-sdlc:fixer`. | `references/pr-bitbucket.md` · `references/review-fix.md` |

Agents that judge or write (`ai-sdlc:dev`, `ai-sdlc:gatekeeper`, `ai-sdlc:fixer`) set no model: they run on `CLAUDE_CODE_SUBAGENT_MODEL` when the user set it, else the session model (`/model`).
Never pass a `model` when you spawn them — a cheaper model writing tests or judging a diff costs more in BLOCK rounds than it saves.
`ai-sdlc:scout` (read-only; Haiku on Claude Code, `Model: "flash"` on Antigravity) does mechanical reading: PR comments, long logs, "does the repo already have X". Use it so raw output stays out of your context —
when the text is long and not already in your context: a spawn starts cold, so a short output or a file you already read is cheaper to handle yourself.

## Several projects in one folder (e.g. an Android and an iOS repo side by side)

The session opened above them (SessionStart lists the projects and their branches). Investigating or comparing both from here is fine; every **change** belongs to one project:
run git and its tools from inside it (`cd <project> && bash ai-sdlc/bin/sdlc …`), name the project folder in every agent prompt (the gatekeeper writes it under its VERDICT),
and finish one project's pipeline — branch, gate, review, hand-off, its own PR — before starting the next. A change both sides need = one run per project with the same ACs; say so in the status cards.

## Night run (the prompt says "Night run, task <ID>"; `SDLC_NIGHT=1`)

The user approved this task's section of `ai-sdlc/night/plan.md` before going to sleep; nobody answers until the morning. It replaces
"ask the user" everywhere above: the approved plan is the FULL plan gate · a choice the plan leaves open ⇒ take the option you would
recommend and `sdlc log agent "<chose X over Y>" "<why>"` · what is the user's to decide (a hook denies it as their call, a business rule the
plan does not settle) ⇒ leave that part out, `sdlc log ask "<what they must decide>" "<what you did instead>"`, finish the rest. No push,
PR or merge (the hooks deny them); commit when `sdlc ready` says yes. The runner judges the task from `sdlc ready` itself.

## Status card (every time you stop or finish — the user reads this, not the log)

```
<✅ DONE | ⏸ NEEDS YOU | ⛔ BLOCKED>  <branch>
Tests:       <whole suite | related tests> — <why, from the G5 line> · <passed / failing>
Review:      <gatekeeper | self> <PASS | BLOCK> · round <n>/3 · <n> must-fix · <n> should-fix (<n> fixed) · <n> note
E2E:         <PASS | KNOWNRED | WAIVED | NOSPEC | NA | …>   (omit when SDLC_E2E=off)
Decisions:   <this branch's `sdlc log` lines, or none>
Open:        <label> file:line — problem        (must-fix and should-fix left; omit when empty)
Not checked: <what nobody verified, and the risk>   (omit when empty)
External:    <triggered SDLC_CHECKPOINTS: what to activate, steps to run, what to do next>  (omit when none)
Needs you:   <the one question, with the options>   (only when stopped for the user)
SDLC_RESULT: DONE <branch> <commit> | NEEDS_HUMAN <reason> <why> | BLOCKED step=<n> <why>
```
`Not checked:` names what this task could not verify and what may break because of it — e.g. `iOS build (no simulator here) — the new
permission prompt may not show` · `Windows VM NTFS/PowerShell (developed on macOS) — WinError 32 or path rules rely on Windows CI` · `downstream repo contract tests (sibling repo not run locally)` · `the load the project expects (none found in the repo) — assumed one user`. Take it from your own work, the
dev and fixer reports, and the load a gatekeeper finding says it assumed. It does not repeat the Tests and E2E lines: a skipped suite or a waived e2e is already there.
Labels are the gatekeeper's (`[wrong-behavior]` `[security]` `[data-loss]` `[broken-contract]` `[weak-test]` `[should-fix]` `[note]`) — never a severity of your own.
`NEEDS_HUMAN` reasons: `review-limit` · `decision` (a business rule, a must-fix won't-fix, accepting a should-fix) · `e2e-not-ready` · `gate-red` (debt only the user can accept) · `confirm` (rules/specs).
Write the card in the user's reply language; keep the labels as they are.

## Context pack (what you hand a subagent — so it does not re-read everything)

Task/subtask file path · the approved `db-design.md` when there is one · ACs, each with its test layer · the project.md sections that apply (by heading) · the rule and spec files `sdlc rules` / `sdlc specs` listed (paths, not contents) · data-state of the area ·
the test tag when `SDLC_TRACE_TAG` is on (SessionStart says so) · relevant checklist names (`sdlc checklists-for-diff`) · what NOT to touch.

## Don't repeat work (time and tokens)
- While building, run **only the test file(s) you wrote or changed**. Lint runs by itself after every edit (hook, for `{files}` linters); typecheck and test suites run in the gate, **once**, after your last edit.
  `gate --fast` is the optional cheap check (env, secrets, lint of the branch diff). Never re-run suites "to be sure".
  Edit source files with Edit/Write when you can: the lint hook sees those at once; a file a shell command writes (python, `sed -i`) is linted after that command.
  Fix rounds work the same way: the tests of what you changed while fixing, then one gate after the last fix — the gate decides whole suite vs related.
- A green gate is remembered for identical code (`cached`); touching a file without changing it costs nothing. After a fix, only the changed code is measured.
- Type errors and failing tests that already fail on the base branch are WARN lines naming their owner — not this change's work, not a red gate.
- Each piece of code is reviewed once: a small, low-risk diff by you (`sdlc review tier` → `self`), the rest by the gatekeeper; after BLOCK → fix, its re-review covers only the delta (`sdlc diff --since-review`). Pass it the earlier BLOCK items.
  After the gatekeeper's PASS a small follow-up (a tweak the user asked for, a bot's nit) is yours to review: the tier measures only the change since that PASS.
- e2e that already passed on the current code is not run again. e2e tests the user recorded as red on the base branch (`KNOWNRED`) are not investigated again on
  each branch. RED is proven by the gate (`G5 … fail on <base>`): no need to paste failing output when that line is there. Long output (PR threads, logs) goes through `ai-sdlc:scout`.

## Who decides (never tell the user to type a command)

| Who | What | How |
|---|---|---|
| **User, in chat** | an ambiguous business rule · a PENDING decision · an implied architecture choice · the FULL plan · won't-fix of a must-fix finding · going on after the review limit · an audit first, and which findings join the task (only when `sdlc audit offer` says offer or report) | ask in one message (AskUserQuestion / `ask_question` when there are options); `sdlc log user "<what>" "<their answer>"` when it shapes the task |
| **User, one click** | a new dependency · `sdlc e2e waive "<why>"` · `sdlc e2e known-red "<why>"` (failing e2e tests that fail on the base branch too: recorded once, a WARN on every branch until they pass) · `sdlc rules/specs confirm` · `gate … --reset-baseline` · `sdlc testdb refresh` · discarding work or data (`git reset --hard`, `clean -f`, `prisma migrate reset`, DROP) | say in one line what and why, then run it: on Claude Code / Gemini CLI the hook shows a yes/no prompt (on Antigravity ask via `ask_question` first, then run it); the `sdlc` ones log themselves |
| **You, then tell** | reviewing a small, low-risk diff yourself (`sdlc review self`, logged) · the level when unsure · code vs docs (code wins) · new code follows a confirmed rule that old code breaks (old code ⇒ follow-up) · `--all-tests` when the related run may miss something · starting the e2e servers (`sdlc e2e up`) · should-fix/note findings left for later after a PASS | decide, say it in one line, `sdlc log agent "<what>" "<why>"` (e2e up logs itself) |
| **Nobody** | reading or editing `.env*` · `--no-verify`, `SKIP_SDLC_GATE`, `core.hooksPath` · pushing or merging protected branches · editing `ai-sdlc/.state/` or `baseline.env` by hand | the hooks deny these; use the `sdlc` command that does the job |

## Invariants

- Do exactly what was asked. Ambiguous business rule, unknown MOCK/REAL state, or a PENDING decision ⇒ stop and ask.
- Code beats docs. Repo docs may be stale; verify in code before relying on them.
- Never weaken a test, a guardrail or a baseline to get green. Never bypass hooks/gates yourself.
- Out-of-scope findings become a follow-up note, not silent extra work.
- A gate that is not green is never reported as green: name the red lines and say whether they are pre-existing (identical on the base branch). Existing debt is accepted only with the user's yes (`gate --reset-baseline` asks them).
- Finish with the status card; its last line is `SDLC_RESULT: DONE <branch> <commit> | NEEDS_HUMAN <reason> <why> | BLOCKED step=<n> <why>`.
