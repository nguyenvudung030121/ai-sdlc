# Project rules — __PROJECT_NAME__

> Read at INTAKE. Decisions here are settled: apply them, don't re-ask. PENDING items: stop and ask.
> Append-only for decisions: a change = a new SD row that supersedes the old one.

## Context
- Apps: <app — stack — port/run command>
- Phase: <e.g. MVP, mock→real migration, production>
- People: <PO / reviewers / bots>

## Decisions (SD)
| SD | Date | Decision |
|---|---|---|
| SD-1 | <date> | Integration branch = `<base>`; feature branches `<prefix><slug>`. |

## PENDING (stop and ask when touched)
| SD | Question |
|---|---|

## Guardrails (project-specific — the gatekeeper enforces these)
- <security / data / AI invariants that are real in this code base, with file paths>

## Known traps (measured, not guessed)
- <environment quirks, misleading scripts, flaky areas — each with the measurement that proved it>

## Conventions
- Tests: <runner, location, naming> · tag rule: see sdlc levels
- Text/i18n: <rule> · Comments: <rule> · Structure: <rule>
