---
name: status
description: Show where the current branch stands in the AI-SDLC workflow — task, last gate, review, e2e, rules/specs — and the one next step. Read-only.
disable-model-invocation: true
---

# AI-SDLC status

1. Run `bash ai-sdlc/bin/sdlc status` and show its output as is.
2. Add **one** line: the next step of the `ai-sdlc:run` pipeline, from the first item that applies:
   on a protected branch with work to do ⇒ create the feature branch · code changed since the last gate (or never gated) ⇒ `sdlc gate --full --e2e --quiet` ·
   source changed with no review of this exact code ⇒ `sdlc review tier` (self-review for a small, low-risk diff, else the gatekeeper) · last review BLOCK ⇒ fix, then a delta review (at the review limit: the user decides) ·
   e2e `NOTREADY` ⇒ `sdlc e2e up` when apps have start commands, else name what the user must start · e2e `MISSING`/`STALE` ⇒ the gate with `--e2e` · draft rules/specs written this task ⇒ offer `sdlc rules|specs confirm` (a yes/no prompt for the user) ·
   `ready: yes` ⇒ commit / hand-off.

Do not run the gate, tests, e2e or agents here, and do not edit files — this only reports.
