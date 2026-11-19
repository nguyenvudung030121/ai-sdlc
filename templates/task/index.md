# Task <TASK-ID>-<shortname> — <short title>

## Meta
- Task: `<TASK-ID>-<shortname>` · branch `<prefix><TASK-ID>-<shortname>` (test tag `@<TASK-ID>-<shortname>` only when SDLC_TRACE_TAG is on)
- Source of request: <who / where / date>
- Risk: `<rbac | secret | public-exposure | ai | data-migration | none>`

## 1. Scope
- In: <what>
- Out: <what this task does NOT touch>
- Open business assumptions: <list — never guess silently>

## 2. Audit + impact (evidence: `file:line`)
| Surface | Component | Source-state | Data-state | Evidence | Action |
|---|---|---|---|---|---|
| backend | <module/endpoint> | NEW/UPDATE/FIX/… | REAL/MOCK/… | <…> | S01 / SKIP |

Impact (see change-impact): code consumers · data/migration · interfaces & old clients · tests · release/rollback.

Already correct (SKIP): `<file:line>` — why.

## 3. Subtasks (one per surface; all share the branch)
| Subtask | Surface | Source-state | Data-state | Risk | Depends | Run-state |
|---|---|---|---|---|---|---|
| S01-backend-<slug> | backend | NEW | REAL | none | — | TODO |

## 4. Order
<S01 → S02 …; subtasks run one after another on the task branch>

## 5. Done when
- [ ] Every subtask DONE · nothing in the request left uncovered · no extra components
- [ ] Data-state map updated if an UNKNOWN area was audited

## 6. Human decisions needed
- <…>
