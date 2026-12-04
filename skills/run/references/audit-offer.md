# INTAKE — offer an audit before a FULL task or a bug fix

The code a task builds on may already be wrong. An audit of that area first (`/ai-sdlc:audit`, read-only, a few minutes) shows it before the
plan is made — but only the user knows whether it is worth the time, and only when it can matter. So: FULL level or a bug fix only, after
`sdlc rules` / `sdlc specs` and before the AC → test mapping, run

`bash ai-sdlc/bin/sdlc audit offer <the paths you will touch>`

and follow its first word. The command decides mechanically; do not ask in any other case.

| Says | Means | Do |
|---|---|---|
| `skip — …` | off in the config · already answered on this branch · nobody to answer (night run, `claude -p`) | nothing; go on |
| `report <file> — …` | an audit younger than `SDLC_AUDIT_FRESH_DAYS` (30) already covers these paths | read **its findings in the files you will touch** (below) — no new audit |
| `offer <scope> — …` | none of the above | ask the user (below) |

## offer ⇒ one question
AskUserQuestion / `ask_question`, three options, the scope from the command (a wider or narrower folder only if the user says so):
1. **Audit `<scope>` first** — read-only, a few minutes; findings in the code this task touches can join the task.
2. **Skip this time** — not asked again on this branch.
3. **Don't offer it in this project** — writes `SDLC_AUDIT_OFFER=off` into `ai-sdlc/sdlc.config.sh`.

Log the answer before anything else — it is what keeps a resumed task from asking twice:
`bash ai-sdlc/bin/sdlc log user "audit offer: <audit|skip|off> <scope>" "<the user's words, if any>"`.
- **Skip** ⇒ go on with INTAKE. **Off** ⇒ append the line to the config, go on.
- **Audit** ⇒ read `../../audit/SKILL.md` (`$SDLC_CORE/skills/audit/SKILL.md` or `${CLAUDE_SKILL_DIR}/../audit/SKILL.md`) and do it for `<scope>` (its report goes to `ai-sdlc/audit/`); leave out its last
  step's advice on turning findings into work — come back here instead, to *Findings*.

## report ⇒ findings already there
Read the report named. Its findings in the files this task will touch go to *Findings* below; nothing there ⇒ say in one line that the
report was read and has nothing in this code. Log it: `sdlc log user "audit offer: report <file>" "<what was folded, or nothing>"` after
the user's answer (or right away when there is nothing to ask).
**Nobody to answer** (the command says `context only, fold nothing`): read them as context for the plan and fold nothing — folding changes
the task, and that is the user's call. A must-fix in the code the task changes ⇒ `sdlc log ask "audit finding <n> (<file:line>) in the code this
task changes: fold it in?" "left as it is"`.

## Findings
- **In the files this task touches** ⇒ list them (number · label · `file:line` · one line) and ask which to fold into this task
  (AskUserQuestion / `ask_question`, multiSelect; recommend every must-fix — the task builds on that code). Each folded finding is one more AC: its concrete case
  is the RED test, its smallest fix the start of GREEN. Folding may lift the level (`references/levels.md`: a second surface, a risk class) —
  say so. Log it: `sdlc log user "audit findings folded: <numbers>" "<report file>"`.
- **Elsewhere** ⇒ one line: "<n> findings outside this task stay in `<report>` — `/ai-sdlc:night` with 'audit findings …', or later tasks".
  Never fix them in this task (out of scope).
- **None** ⇒ go on.

## Night planning
While `/ai-sdlc:night` plans with the user, run the command once with **every task's paths** and ask once for the whole plan; findings in a
task's files are folded into that task's section with the user's yes. Log it as `sdlc log user "night plan audit: <audit|skip> <scope>"` — not
`audit offer:`, which would keep the next evening's planning on the same branch from asking. In the night itself nobody answers: the command
says `skip` or `report … context only`, as above.
