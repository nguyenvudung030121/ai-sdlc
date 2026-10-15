---
name: run
description: Run the AI-SDLC workflow for any code change in a repo that has ai-sdlc/sdlc.config.sh — feature, bug fix, refactor, audit, or "resume" an unfinished task. Picks the paperwork level, enforces test-first and the ratchet gate, hands off to an independent gatekeeper. Use whenever the user asks to implement, fix or change code there, even if they never name the workflow.
argument-hint: "<what to do> | <TASK-ID> | resume"
---

# AI-SDLC router

Load only the reference for the step you are on (`references/…` paths are under `${CLAUDE_SKILL_DIR}/`). Project specifics live in the project, not here:
`ai-sdlc/project.md` (decisions, guardrails, traps — read at INTAKE) · `ai-sdlc/rules/` (how the code is built — `sdlc rules` lists what applies) · `ai-sdlc/specs/` (what the product does, per module, recorded lazily — `sdlc specs <paths>`) · `ai-sdlc/sdlc.config.sh` (commands, flags) ·
`ai-sdlc/data-state.md` (only if `SDLC_DATA_STATE=on`). Tool shim: `bash ai-sdlc/bin/sdlc <gate|checklist|bb|doctor>`.

## Pipeline

| # | Step | Do | Load |
|---|---|---|---|
| 0 | CLASSIFY | Pick MICRO / LIGHT / FULL. Unsure ⇒ ask one question. Before MICRO run `bash ai-sdlc/bin/sdlc e2e plan <paths>`: if an e2e spec covers them it is at least LIGHT. | `references/levels.md` |
| 1 | BRANCH | `git checkout <base> && git pull && git checkout -b <prefix><slug>` before editing (hooks block edits on protected branches). | — |
| 2 | INTAKE | **First run** `bash ai-sdlc/bin/sdlc rules <paths you will touch>` and `… specs <same paths>` and read what they list (code edits are blocked until the rules were read). Read the real code, not docs. Map each AC → test. Ask blocking questions now. `sdlc e2e plan` shows which e2e apply. FULL: also impact analysis + task folder. | `references/intake.md` · FULL: `references/change-impact.md`, `references/task-folder.md` |
| 3 | BUILD | RED → GREEN → EDGE. LIGHT: do it yourself. FULL: one `ai-sdlc:dev` agent per subtask/surface, give it a context pack. | `references/tdd-loop.md` |
| 4 | VERIFY | `sdlc gate --full --e2e --quiet` — unit gates first, then e2e runs automatically when applicable; read G0 first. | `references/verify.md` |
| 5 | RECORD | LIGHT/FULL: save what you learned (user's answers, rules found in code, behavior this task changed) into `ai-sdlc/specs/` as draft, each line with its source. | `references/record-specs.md` |
| 6 | GATEKEEP | LIGHT/FULL: spawn the `ai-sdlc:gatekeeper` agent (independent context). BLOCK ⇒ fix (or `ai-sdlc:fixer`) and repeat 4-6. | — |
| 7 | HAND-OFF | Commit on the feature branch. PR only if `SDLC_PR=bitbucket` or the user asks. Bot review comments ⇒ `ai-sdlc:fixer`. | `references/pr-bitbucket.md` · `references/review-fix.md` |

Agents that judge or write (`ai-sdlc:dev`, `ai-sdlc:gatekeeper`, `ai-sdlc:fixer`) inherit the session model — the user controls it with `/model` or `CLAUDE_CODE_SUBAGENT_MODEL`.
`ai-sdlc:scout` (read-only, Haiku) does mechanical reading: PR comments, long logs, "does the repo already have X". Use it so raw output stays out of your context.

## Context pack (what you hand a subagent — so it does not re-read everything)

Task/subtask file path · ACs · the project.md sections that apply (by heading) · the rule and spec files `sdlc rules` / `sdlc specs` listed (paths, not contents) · data-state of the area · test tag ·
relevant checklist names (`sdlc checklists-for-diff`) · what NOT to touch.

## Invariants

- Do exactly what was asked. Ambiguous business rule, unknown MOCK/REAL state, or a PENDING decision ⇒ stop and ask.
- Code beats docs. Repo docs may be stale; verify in code before relying on them.
- Never weaken a test, a guardrail or a baseline to get green. Never bypass hooks/gates yourself.
- Out-of-scope findings become a follow-up note, not silent extra work.
- Finish with one line: `SDLC_RESULT: DONE <branch> <commit> | NEEDS_HUMAN <why> | BLOCKED step=<n> <why>`.
