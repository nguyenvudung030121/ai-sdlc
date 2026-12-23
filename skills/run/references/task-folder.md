# FULL level — task folder

```
ai-sdlc/tasks/<TASK-ID>-<shortname>/
  index.md      scope, source/data-state audit, impact, subtask table, human decisions
  PROGRESS.md   cursor + heartbeat + append-only event log (the resume point)
  S01-<surface>-<slug>.md, S02-…   one per surface
  db-design.md  only when the database structure changes (references/db-design.md)
```

- Templates: `../../../templates/task/` (under `$SDLC_CORE/templates/task/` or `${CLAUDE_SKILL_DIR}/../../templates/task/`: index.md, subtask.md, progress.md). Copy, then fill — every "REQUIRED" field must have a value; a business value you would have to guess ⇒ ask.
- TASK-ID: next free `T-NNNN` (look at `ai-sdlc/tasks/` and `ai-sdlc/queue.md`). Branch: `<prefix><TASK-ID>-<shortname>`.
- Add one row to `ai-sdlc/queue.md`.
- 1 task = 1 branch = 1 hand-off (PR). Subtasks share the branch.
- `resume`: read PROGRESS.md (its "Tried and failed" list too — don't repeat those), then **verify with git** (branch exists? commits? pushed? PR?) before continuing; steps must be idempotent.
- An approach that failed (wrong fix, dead end, misleading error) goes into "Tried and failed" with the exact reason, in the same step it failed.
- Run-states: TODO · IN_PROGRESS (+step) · BLOCKED (stops the chain) · NEEDS_HUMAN · LOCAL-DONE · DONE · STALE (no heartbeat > 30 min).
