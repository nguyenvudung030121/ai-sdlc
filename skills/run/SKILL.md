---
name: run
description: Run the AI-SDLC workflow for any code change in a repo that has ai-sdlc/sdlc.config.sh — feature, bug fix, refactor, audit, or "resume" an unfinished task. Picks the paperwork level, enforces test-first and the ratchet gate, hands off to an independent gatekeeper. Use whenever the user asks to implement, fix or change code there, even if they never name the workflow.
argument-hint: "<what to do> | <TASK-ID> | resume"
---

# AI-SDLC router

Load only the reference for the step you are on (`references/…` paths are under `${CLAUDE_SKILL_DIR}/`). Project specifics live in the project, not here:
`ai-sdlc/project.md` (decisions, guardrails, traps — read at INTAKE) · `ai-sdlc/rules/` (how the code is built — `sdlc rules` lists what applies) · `ai-sdlc/specs/` (what the product does, per module, recorded lazily — `sdlc specs <paths>`) · `ai-sdlc/sdlc.config.sh` (commands, flags) ·
`ai-sdlc/data-state.md` (only if `SDLC_DATA_STATE=on`). Tool shim: `bash ai-sdlc/bin/sdlc <gate|rules|specs|e2e|checklist|review|status|bb|doctor>`.

## Pipeline

| # | Step | Do | Load |
|---|---|---|---|
| 0 | CLASSIFY | Pick MICRO / LIGHT / FULL. **Touching any source file is at least LIGHT** (MICRO = no source file touched). Unsure ⇒ pick the one that fits best, say which and why in one line, `sdlc log agent` it. Before MICRO run `bash ai-sdlc/bin/sdlc e2e plan <paths>`: if an e2e spec covers them it is at least LIGHT. | `references/levels.md` |
| 1 | BRANCH | `git checkout <base> && git pull && git checkout -b <prefix><slug>` before editing (hooks block edits on protected branches). | — |
| 2 | INTAKE | **First run** `bash ai-sdlc/bin/sdlc rules <paths you will touch>` and `… specs <same paths>` and read what they list (code edits are blocked until the rules were read). Read the real code, not docs. Map each AC → test. Ask blocking questions now. `sdlc e2e plan` shows which e2e apply. FULL: also impact analysis + task folder. Bug (existing behavior broken): reproduce first, RED = the regression test. | `references/intake.md` · bug: `references/bug.md` · FULL: `references/change-impact.md`, `references/task-folder.md` |
| 3 | BUILD | RED → GREEN → EDGE. LIGHT: do it yourself. FULL: one `ai-sdlc:dev` agent per subtask/surface, give it a context pack. | `references/tdd-loop.md` |
| 4 | VERIFY | **Once, after your last edit:** `sdlc gate --full --e2e --quiet` (FULL: add `--all-tests`) — G5 runs the tests related to the change, then e2e runs automatically when applicable (with `SDLC_E2E_START=agent` it starts the servers itself); read G0 first. Red ⇒ fix and re-run before step 6. A green result is remembered for identical code, so the gatekeeper and later calls do not repeat it. | `references/verify.md` |
| 5 | RECORD | LIGHT/FULL. The task added or changed product behavior, or the user stated a rule or answered a business question ⇒ draft lines in `ai-sdlc/specs/`, each with its source; no spec covers the paths yet ⇒ create one (`sdlc specs new`). Skip **only** for a refactor, a fix restoring behavior a spec or test already states, styling/copy, dependency/config or tests-only changes — and say which: "nothing to record: refactor". | `references/record-specs.md` |
| 6 | REVIEW | LIGHT/FULL, once the gate is green (WARN lines are fine): `sdlc review tier`. **`self`** (small, low-risk diff — a mechanical rule: ≤ 40 source lines in ≤ 2 files, no risky path, no confirmed spec, no FULL task) ⇒ read your diff against `sdlc checklist self-review`, then `sdlc review self "<what you checked>"` (logged). **`gatekeeper`** ⇒ spawn the `ai-sdlc:gatekeeper` agent (independent context) and wait for it — not in the background; a hook records its verdict. Unsure on any checklist line ⇒ gatekeeper anyway. BLOCK ⇒ fix (or `ai-sdlc:fixer`) and repeat 4-6. | `checklists/self-review.md` |
| 7 | HAND-OFF | Commit on the feature branch. PR only if `SDLC_PR=bitbucket` or the user asks. List this branch's decisions (`sdlc log`) in the report. Bot review comments ⇒ `ai-sdlc:fixer`. | `references/pr-bitbucket.md` · `references/review-fix.md` |

Agents that judge or write (`ai-sdlc:dev`, `ai-sdlc:gatekeeper`, `ai-sdlc:fixer`) inherit the session model — the user controls it with `/model` or `CLAUDE_CODE_SUBAGENT_MODEL`.
`ai-sdlc:scout` (read-only, Haiku) does mechanical reading: PR comments, long logs, "does the repo already have X". Use it so raw output stays out of your context.

## Context pack (what you hand a subagent — so it does not re-read everything)

Task/subtask file path · ACs · the project.md sections that apply (by heading) · the rule and spec files `sdlc rules` / `sdlc specs` listed (paths, not contents) · data-state of the area · test tag ·
relevant checklist names (`sdlc checklists-for-diff`) · what NOT to touch.

## Don't repeat work (time and tokens)
- While building, run **only the test file(s) you wrote or changed**. Lint runs by itself after every edit (hook, for `{files}` linters); typecheck and test suites run in the gate, **once**, after your last edit.
  `gate --fast` is the optional cheap check (env, trace tags, secrets, lint of the branch diff). Never re-run suites "to be sure".
- A green gate is remembered for identical code (`cached`); touching a file without changing it costs nothing. After a fix, only the changed code is measured.
- Type errors and failing tests that already fail on the base branch are WARN lines naming their owner — not this change's work, not a red gate.
- Each piece of code is reviewed once: a small, low-risk diff by you (`sdlc review tier` → `self`), the rest by the gatekeeper; after BLOCK → fix, its re-review covers only the delta (`sdlc diff --since-review`). Pass it the earlier BLOCK items.
- e2e that already passed on the current code is not run again. Long output (PR threads, logs) goes through `ai-sdlc:scout`.

## Who decides (never tell the user to type a command)

| Who | What | How |
|---|---|---|
| **User, in chat** | an ambiguous business rule · a PENDING decision · an implied architecture choice · the FULL plan · won't-fix of a CRITICAL/HIGH finding | ask in one message (AskUserQuestion when there are options); `sdlc log user "<what>" "<their answer>"` when it shapes the task |
| **User, one click** | a new dependency · `sdlc e2e waive "<why>"` · `sdlc rules/specs confirm` · `gate … --reset-baseline` · `sdlc testdb refresh` · discarding work or data (`git reset --hard`, `clean -f`, `prisma migrate reset`, DROP) | say in one line what and why, then run it: the hook shows the user a yes/no prompt; the `sdlc` ones log themselves |
| **You, then tell** | reviewing a small, low-risk diff yourself (`sdlc review self`, logged) · the level when unsure · code vs docs (code wins) · new code follows a confirmed rule that old code breaks (old code ⇒ follow-up) · `--all-tests` when the related run may miss something · starting the e2e servers (`sdlc e2e up`) · LOW/optional findings left for later | decide, say it in one line, `sdlc log agent "<what>" "<why>"` (e2e up logs itself) |
| **Nobody** | reading or editing `.env*` · `--no-verify`, `SKIP_SDLC_GATE`, `core.hooksPath` · pushing or merging protected branches · editing `ai-sdlc/.state/` or `baseline.env` by hand | the hooks deny these; use the `sdlc` command that does the job |

## Invariants

- Do exactly what was asked. Ambiguous business rule, unknown MOCK/REAL state, or a PENDING decision ⇒ stop and ask.
- Code beats docs. Repo docs may be stale; verify in code before relying on them.
- Never weaken a test, a guardrail or a baseline to get green. Never bypass hooks/gates yourself.
- Out-of-scope findings become a follow-up note, not silent extra work.
- A gate that is not green is never reported as green: name the red lines and say whether they are pre-existing (identical on the base branch). Existing debt is accepted only with the user's yes (`gate --reset-baseline` asks them).
- Finish with one line: `SDLC_RESULT: DONE <branch> <commit> | NEEDS_HUMAN <why> | BLOCKED step=<n> <why>`.
