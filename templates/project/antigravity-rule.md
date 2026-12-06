# __PROJECT_NAME__ — AI-SDLC local rules (not committed)

## Workflow (parity with Claude Code)
- Every code change (feature, bug fix, refactor) MUST follow `__SDLC_CORE__/skills/run/SKILL.md`.
- Decisions & guardrails: `ai-sdlc/project.md`. Architecture & golden files: `ai-sdlc/rules/`. Behavior specs: `ai-sdlc/specs/`.
- **SRS analysis, planning, or business Q&A:** when `ai-sdlc/specs/` has filled module specs, read `ai-sdlc/specs/index.md` and the matching module specs **first** to map existing rules, gaps/conflicts, and `paths:`, then inspect the real code at those paths to finalize technical details.
- **Before editing any source file (INTAKE):** create a feature branch off the base branch if on a protected branch, then run:
  `bash ai-sdlc/bin/sdlc preflight <paths you will touch>`
- **Resuming unfinished work (`resume` / cross-platform handoff from Claude Code or Gemini CLI):** run `bash ai-sdlc/bin/sdlc progress`, `bash ai-sdlc/bin/sdlc status`, and `git status` to pick up the active branch, INTAKE plan, `Tried and failed` notes, and current step without repeating completed work.
- **Secrets & workflow state:** never read or edit `.env*` (examples excepted); never edit `ai-sdlc/.state/` or `ai-sdlc/baseline.env` by hand — use `bash ai-sdlc/bin/sdlc …`.
- **User approvals:** before running `sdlc e2e waive`, `sdlc e2e known-red`, `sdlc rules/specs confirm`, `sdlc gate --reset-baseline`, `sdlc baseline init --accept`, `sdlc testdb refresh/reset`, `sdlc night approve`, adding dependencies, or discarding work/data, ask the user first (`ask_question`) and wait for their yes (or approve the hook prompt).
- **Subagents & Reviews:** run `bash ai-sdlc/bin/sdlc review tier`. If `gatekeeper`, `dev`, `fixer`, `scout`, or `surveyor` is not preloaded in your subagents list, register it via `define_subagent` using `__SDLC_CORE__/agents/<name>.md` (`EnableWriteTools: true`) and call `invoke_subagent` (`Model: "flash"` for `scout`). Never `send_message` to an old gatekeeper and never poll `review status`.
- **Before commit / hand-off:** `bash ai-sdlc/bin/sdlc ready` MUST output `ready:   yes` (a green `gate --full` and a recorded review on this exact code).
