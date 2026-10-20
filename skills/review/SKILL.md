---
name: review
description: Run only the independent gatekeeper review on the current branch and report its verdict — for code written outside the pipeline, or a check before hand-off. Does not fix anything.
disable-model-invocation: true
argument-hint: "[focus, or the earlier BLOCK items]"
---

# AI-SDLC review (gatekeeper only)

1. `bash ai-sdlc/bin/sdlc review status`. "unchanged since the last review" ⇒ report that verdict and stop — there is nothing new to review.
2. Spawn the `ai-sdlc:gatekeeper` agent once, in the foreground (its verdict is recorded by a hook when it finishes). Context pack: the branch, the task folder if there is one (`ai-sdlc/tasks/<branch without prefix>/`), the names from
   `bash ai-sdlc/bin/sdlc checklists-for-diff`, and `$ARGUMENTS` (a focus, or the earlier BLOCK items so the re-review covers only the delta).
   The gatekeeper runs the gate itself (a `cached` result is free) and records its verdict; do not run the gate or tests yourself.
3. Show its verdict block as returned, with its labels. On BLOCK, list the must-fix and should-fix items and stop — fixing (`ai-sdlc:fixer` or the `ai-sdlc:run` pipeline) happens only if the user asks.
