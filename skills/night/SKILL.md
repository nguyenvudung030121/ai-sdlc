---
name: night
description: Plan a night run with the user — the tasks, each with its plan and every decision settled now — get their approval, start it; the tasks then run unattended, one fresh session per task, and the user reads a report in the morning. Also status, stop and the morning review.
disable-model-invocation: true
argument-hint: "plan | start | status | stop | morning"
---

# Night run

The night has nobody to ask. Each task runs in its own fresh `claude -p` (or `gemini -p` when `SDLC_NIGHT_CLI=gemini`) on its own branch with the `ai-sdlc:run` workflow; a choice the plan
leaves open is the agent's (logged: `sdlc log agent`); what only the user may decide is left out and logged (`sdlc log ask`); the runner, not
the agent, decides what is done (`sdlc ready`). Nothing is pushed, no PR is opened, nothing is merged. So the work that matters is **before**
the night: a plan good enough that the agent never needs the user.

## plan (default)
1. `bash ai-sdlc/bin/sdlc night new` (an existing `ai-sdlc/night/plan.md` is kept: show it and ask whether to extend it or start over).
   Collect the tasks from the user, in the order they should run. "Audit findings 2, 5" ⇒ read those findings in the newest
   `ai-sdlc/audit/*.md` (or the file named): each is one task — Goal: what goes wrong, fixed · Acceptance: its concrete case as a failing
   test · Plan: starts from its smallest fix. INTAKE then treats it like any other task.
2. For each task do **INTAKE now** (`../run/references/intake.md`, `…/levels.md`; `${CLAUDE_SKILL_DIR}/../run/references/…`): `sdlc rules` and `sdlc specs` for the paths,
   read the real code, pick the level, map every acceptance criterion to a test and its layer, write the plan. Before the tasks' INTAKE,
   `sdlc audit offer` once with every task's paths (`../run/references/audit-offer.md`, *Night planning*): one question for the whole plan. FULL: the branch is
   `<prefix><TASK-ID>-<shortname>` (next free `T-NNNN`, `../run/references/task-folder.md`) so the night agent's task folder matches it.
3. **Ask now everything the night agent would have to ask**: every blocking INTAKE question, every ambiguous business rule, every choice
   with no clear best option. Ask them together (AskUserQuestion / `ask_question`, up to 4 per round) and write each answer under "Decided before the night".
4. Say which parts **cannot happen at night**, because the hooks deny them with nobody to click: a new dependency, a looser baseline,
   skipping e2e, wiping a database, confirming rules or specs. The user either does it now, or the task is planned without it (the agent
   will leave that part out and log it). e2e needs running servers: unless `SDLC_E2E_START=agent`, say what the user must start before sleeping.
   A task that adds a table or relation: design it now (`../run/references/db-design.md`) and put the design in its plan section — approving the plan approves it.
5. A task the night is wrong for (no recommended option for its main decision, a result judged by eye, a risky migration): say so and leave
   it out of the plan.
6. **Pick model, CLI, and memory cap per task** so overnight runs do not exhaust tokens or OOM the VM (applies across Claude Code, Gemini CLI, and Antigravity planning):
   - **Model routing (`- Model:` / `- CLI:`):**
     - Standard feature/mapper/parser/bulk/test work (>80% of tasks) → `sonnet` (Claude) or `gemini-2.5-flash` / default (Gemini).
     - Complex streaming/concurrency architecture, subtle cross-OS bugs, or multi-module refactors → `opus` (Claude) or `gemini-2.5-pro` (Gemini).
     - Large log/profiler digestion stays on `haiku` via `ai-sdlc:scout`.
   - **Limits (`- Budget:`, `- Turns:`, `- Minutes:`):** tighten limits for small tasks so a stuck loop cannot burn the night cap.
   - **Memory cap (`- Memory: <MiB>` or `SDLC_NIGHT_MAX_MEM_MB`):** set a hard RAM ceiling for data/I/O tasks (`sdlc memcap check` shows whether the host uses Linux cgroup v2 `systemd-run`, Windows Job Objects, or advisory mode on macOS). An OOM task exits `137`, is recorded as `stopped (oom-exceeded)`, keeps its WIP commit, and lets the night continue to the next task.
7. Write the sections (template: one `## <ID> <title>` per task with Branch, Level, optional CLI/Model/Budget/Turns/Minutes/Memory, Goal, Acceptance, Plan, Decided before the night,
   Not to touch), show the whole plan, and ask the user to approve it. On yes: `bash ai-sdlc/bin/sdlc night approve` (a yes/no prompt; logged).
   Any later edit needs a new approve.

## start
`bash ai-sdlc/bin/sdlc night start` — it checks the plan was approved as it is, the tree is clean and `claude` is there, then runs in the
background (it outlives this chat). Show its output, then remind the user in one line: Mac on power with the lid open, and a login that lasts
the night (`claude auth status`). Limits come from `SDLC_NIGHT_*` in `ai-sdlc/sdlc.config.sh` (README → Night run).

## status · stop
`bash ai-sdlc/bin/sdlc night status` (running? which task? results so far) · `bash ai-sdlc/bin/sdlc night stop` (no new task after the
current one; `--now` ends the current one too — its work is kept as a WIP commit).

## morning
1. Show `bash ai-sdlc/bin/sdlc night report` — "Needs you" first.
2. Go through "Needs you" with the user one item at a time: each `decide:` line is a question for them; a `not-ready` / `stopped` / `failed`
   task says why. Record each answer: `sdlc log user "<what>" "<answer>"` on that task's branch.
3. To change a task's work: `git checkout <its branch>`, then the `ai-sdlc:run` workflow as usual (the agent's own choices are in
   `sdlc log`; `claude --resume <session>` from the report reopens that night's conversation). A `done` task is verified and reviewed:
   the user pushes it and opens the PR — after checking by hand what its `Not checked:` line names, when it has one.
