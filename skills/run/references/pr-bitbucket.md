# Step 7 — hand-off / PR (Bitbucket)

Only when `bash ai-sdlc/bin/sdlc ready --head` says yes: gate `--full` green and a review on exactly the committed code (`bb create-pr` and the pre-push hook refuse otherwise).
If `SDLC_PR=manual` and the user did not ask for a PR: stop after commit (+ push if asked) and report.

1. Commit on the feature branch (`feat: <id> <summary>`), `git push -u origin <branch>`.
2. Write the description to a temp file (never inline in argv):

```markdown
## What
<1-3 sentences>
## Trace
Task/branch · test tag · subtasks included
## Data-state            (only if SDLC_DATA_STATE=on)
| Area | Before | After |   — say plainly what is still mock
## Tests
RED evidence · whole suite or related tests (the G5 line) + numbers · what could not be tested and why
## Review
gatekeeper/self · verdict · rounds · must-fix fixed · should-fix fixed or left · notes · decisions (`sdlc log`)
## Risk
<class> — which guardrails were touched and how they were kept
## Rollback
<how to undo>
```

3. `bash ai-sdlc/bin/sdlc bb check` then `bash ai-sdlc/bin/sdlc bb create-pr <branch> "<id>: <title>" <file> [dest]` (dest defaults to `SDLC_BASE_BRANCH`).
   No token ⇒ the user opens it in the web UI with the same description.
4. Record PR id/URL in PROGRESS.md (FULL).

Never target a protected release branch unless the project decisions say so. Merging is a human step unless `SDLC_PR=bitbucket`.
