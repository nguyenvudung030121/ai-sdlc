# ai-sdlc — agentic SDLC plugin for Claude Code, Gemini CLI & Antigravity

A small, reusable workflow layer: one router skill, four agents, a ratchet gate engine with stack packs, and
safety hooks, plus a few commands you call by hand. Project specifics live in each project's local `ai-sdlc/` folder — this repo stays generic.

```
plan (intake) → test (RED) → implement (GREEN/EDGE) → verify (gate) → review (gatekeeper, or a checklist self-review for a small, low-risk diff) → hand-off
```

## Design rules
1. **Hooks over prompts.** Anything a machine can check (branch, secrets, destructive commands, migrations, lint)
   is enforced by a hook or gate and kept out of prompts.
2. **Load on demand.** The router skill is ~10 KB; each step loads one reference; the gatekeeper loads only the
   checklists that match the diff (`SDLC_CHECKLIST_MAP`; a `SDLC_SECURITY_RE` path adds `security` at every level). Large team docs can be excluded from auto-load and are
   watched for changes instead.
3. **Ceremony scales with risk.** MICRO / LIGHT / FULL levels; only FULL creates task folders and per-subtask agents.
4. **Measured baselines, ratchet only.** Gates compare with real numbers and can only tighten.
5. **Model-agnostic agents.** `dev`, `gatekeeper`, `fixer` and `surveyor` set no `model`: they run on `CLAUDE_CODE_SUBAGENT_MODEL` when set, else the session model (`/model`).
   Only `scout` is pinned (Haiku). (`model: inherit` would win over the environment variable.)

## Layout
| Path | What |
|---|---|
| `skills/run/` | `ai-sdlc:run` — router + `references/` (one per step) + `checklists/` (review checklists) |
| `skills/init/` | `ai-sdlc:init` — bootstrap a project (`scripts/detect.sh` fingerprints the stack) |
| `skills/{status,review,pr-fix,learn,perf,testdb,survey,night,audit}/` | commands you call by hand (`/ai-sdlc:<name>`) — see *Commands* |
| `agents/` | `dev` (test-first implementer) · `gatekeeper` (read-only verdict) · `fixer` (back to green) · `scout` (Haiku, read-only digests) · `surveyor` (researches one module for `/ai-sdlc:survey`, writes its spec only) |
| `hooks/` | SessionStart state · Bash/Edit guards · lint after an edit or a shell write · PreCompact snapshot · Stop gate reminder and /clear note — each judged by the project holding the file or command, so a session may sit above several repos |
| `gate/` | `sdlc-gate.sh` G0–G12 engine, `e2e.sh` + `packs/` (node, prisma, flutter, android, ios), `perf.sh` (`sdlc perf`, k6 runs), `testdb.sh` (`sdlc testdb`, e2e and integration test databases) |
| `bin/sdlc` | dispatcher called through each project's `ai-sdlc/bin/sdlc` shim |
| `pr/bitbucket.sh` | the only Bitbucket API client (token from `.env.sdlc`) |
| `templates/` | project adapter, task folder, `rules/`, `specs/` and `perf/` (module file, k6 http/browser scenarios) templates |
| `tools/` | `session_report.py` — measures real sessions (`sdlc report`; checked by `test-report.py`) · `lint-shell.sh`, `test-gate.sh`, `test-hooks.sh`, `test-perf.sh`, `test-testdb.sh` — checks for the core's own scripts · `check-version.sh` (+ `test-release.sh`) — the release rule CI applies to PRs |
| `evals/` | `run.py` automated behaviour evals + `scenarios.md` (manual checklist) |

## Install (Claude Code primary · Gemini CLI & Antigravity compatible)
```bash
# Claude Code (per project, local scope)
claude plugin marketplace add /path/to/ai-sdlc-custom      # or: claude plugin marketplace add <github-owner>/<repo>
cd <project> && claude plugin install ai-sdlc@ai-sdlc-custom --scope local

# Antigravity IDE (once per machine — loads skills/ and agents/ directly)
ln -sfn /path/to/ai-sdlc-custom ~/.gemini/config/plugins/ai-sdlc

# Gemini CLI (once per machine — loads skills/, agents/, hooks and /ai-sdlc:* commands)
gemini extensions link /path/to/ai-sdlc-custom/adapters/gemini/ai-sdlc
```
Then in the project run `/ai-sdlc:init` (or `/sdlc-init` in Antigravity). For an already-initialized project, `bash ai-sdlc/bin/sdlc host-setup` writes the local git-excluded Antigravity / Gemini files (`.agent/rules/ai-sdlc.md`, `.agent/workflows/sdlc-*.md`, `.antigravityignore`, `.geminiignore`), and `bash ai-sdlc/bin/sdlc upgrade` shows any config settings added by newer versions (`--apply` writes them; guide in Vietnamese: `docs/upgrade.vi.md`). Init writes (all git-ignored / `.git/info/exclude`d):
`ai-sdlc/{sdlc.config.sh,project.md,baseline.env,queue.md,data-state.md,bin/sdlc}`, `CLAUDE.local.md`,
`.claude/settings.local.json`, `.agent/`, `.antigravityignore`, `.geminiignore`. All three hosts read and write the same `ai-sdlc/` state, so you can switch between Claude Code, Gemini CLI and Antigravity mid-branch.

**Several repos in one folder** (e.g. an Android and an iOS repo side by side, the folder itself no repo): init each repo on its own — `/ai-sdlc:init` inside it,
or from the folder, where init sets up the repos you pick one at a time from inside each; every repo keeps its own config, baseline, rules, specs, branches and PRs.
A session can then be opened in the folder (enable the plugin there too: user scope, or `--scope local` in the folder). SessionStart lists the projects and their branches;
each edit, shell write and post-edit lint is judged by the repo holding the file, not the session's folder; Stop and PreCompact check every repo; the gatekeeper writes
`Project: <folder>` under its verdict so the hook records it for that repo. Changes still go one project at a time (`cd <project> && bash ai-sdlc/bin/sdlc …`).
A note both sides should see (which screen matches which, the shared API) fits in `<folder>/CLAUDE.md` — Claude Code also loads it in a session opened inside either repo.
Guide in Vietnamese: [docs/multi-repo.vi.md](docs/multi-repo.vi.md).

**Changing this repo:** every change ships as a new version through a PR — the steps are in [CLAUDE.md](CLAUDE.md). CI refuses a PR whose version
did not go up, whose manifests disagree, or whose `CHANGELOG.md` does not start with that version (`tools/check-version.sh`).
Every version that reaches `main` keeps a branch `version/<x.y.z>` and a release `v<x.y.z>` with its CHANGELOG section (`.github/workflows/version-branch.yml`,
at the first `main` commit with that version; never moved), so older versions stay available after later releases.
**Getting a new version into projects** (core and plugin, by hand or auto-update from GitHub): [docs/update.vi.md](docs/update.vi.md).
**Two Claude Code accounts on one machine** (switch mid-task when one runs out): `tools/ai-sdlc-sync.sh` keeps both on the same version
(user-scope installs) and `ai-sdlc-sync switch` copies a project's newest conversation into the other account to `--resume` there —
[docs/two-accounts.vi.md](docs/two-accounts.vi.md).

## Commands (called by hand, never by the model)
They are `disable-model-invocation: true`: their descriptions are not in the context and they add no step to the pipeline — use them when you want them.
Every `/ai-sdlc:` and `sdlc` command — what it does, when, who runs it (the agent, you, or you with a yes), what it writes — in Vietnamese: [docs/commands.vi.md](docs/commands.vi.md).
| Command | What |
|---|---|
| `/ai-sdlc:status` | where the branch stands (task, last gate, review, e2e, rules/specs) and the one next step — `sdlc status`, read-only |
| `/ai-sdlc:review [focus]` | only the gatekeeper on the current branch (code written outside the pipeline, a check before hand-off) |
| `/ai-sdlc:pr-fix <PR>` | one round over a PR's review comments: scout digest → fixer → delta review → reply |
| `/ai-sdlc:learn [focus]` | after a task: lessons into `project.md` Known traps / rules / specs, overlap-checked, written only with your OK |
| `/ai-sdlc:survey [<module> \| resume \| map]` | learn the whole system once: map every app's modules (you approve), one `surveyor` per module writes its spec from the code, empty rule files filled, conflicts asked — writes only inside `ai-sdlc/` — see *Behavior specs* |
| `/ai-sdlc:testdb [app]` | give e2e its own database: create it (migrated, seeded) from the app's Prisma setup and point the e2e step at it — see *Test database* |
| `/ai-sdlc:perf <module or feature> [scenario] [--check]` | measure one module/feature: baseline → findings report → fixes you pick (through `ai-sdlc:run`) → before/after — see *Performance* |
| `/ai-sdlc:audit [<folder>]` | audit the code that is already there: map first, then bugs, risks, what breaks at the expected load, missing tests, speed, unneeded code — at most 20 findings with the gatekeeper's labels; read-only, the report saved in `ai-sdlc/audit/` — see *Audit and shortcut debt* |
| `/ai-sdlc:night [plan \| start \| status \| stop \| morning]` | a night run: plan the tasks with you (each with its plan, every decision settled now), you approve, they run unattended one fresh session each, a report in the morning — see *Night run* |

## Project rules (architecture, conventions, golden files)
Each project gets `ai-sdlc/rules/` (scaffolded and filled by `/ai-sdlc:init`, or by hand): `index.md`, `shared.md` (when 2+ apps),
and per app `architecture.md`, `conventions.md`, `golden-files.md`, `testing.md`. Facts with paths, ≤ ~1.5 KB each.
`status:` in the front matter — `empty` (ignored) · `draft` (agent-scanned hint) · `confirmed` (binding; set by `sdlc rules confirm <app|file|all>`,
which the user approves in a yes/no prompt). Agents run `sdlc rules <paths>` to read just what applies to the code they touch.
Decisions, guardrails and traps stay in `ai-sdlc/project.md`.

## Behavior specs (what the product does)
`ai-sdlc/specs/<module>.md`, created on demand with `sdlc specs new <module> <path-prefix>…` and filled while working from three sources only:
what the user said, what the code does, what a task decided. One line per fact with a source tag; unsure items go under *Open questions*.
Agents find the relevant specs by touched path (`sdlc specs <paths>`), record at step 5 (RECORD), and the user approves
`sdlc specs confirm <module|all>` in a yes/no prompt. Rules (`ai-sdlc/rules/`) say how the code is built; specs say what it should do.
**The whole system at once: `/ai-sdlc:survey`.** It maps the modules of every app (a backend module, a frontend feature, a mobile feature — the same
feature in two apps is two specs), you approve the map, and one `surveyor` agent per module (up to 5 at a time) reads its code from the entry points to the
data — validation, permissions, states, calculations, side effects, errors — and writes `ai-sdlc/specs/<app>-<feature>.md` (draft, `source: survey`, every line
`[code path:line]`). The running code is the truth: repo documents (requirements, user stories) are read only where the code is unclear and linked as
`docs:` — `sdlc specs <paths>` shows them as context, never as facts. Conflicts (code vs document, backend vs client, unclear intent) are asked in rounds of
up to 4; your answers become `[user]` lines, a "the code is wrong" answer a bug row in `queue.md`. Empty rule files get init's rules scan. It writes only
inside `ai-sdlc/` and checks at the end that the project's git status is unchanged. Progress is the specs themselves (`sdlc specs survey`: placeholders
`todo`, researched `done`), so `/ai-sdlc:survey resume` continues after a break; `/ai-sdlc:survey <module>` researches one module again.
How-to in Vietnamese: [docs/survey.vi.md](docs/survey.vi.md).

## End-to-end tests (web + mobile)
Configured per app (`APP_<id>_E2E…`), run automatically at VERIFY with `bash ai-sdlc/bin/sdlc gate --full --e2e` after all other gates are green.
`sdlc e2e plan` shows which suites/specs a change needs · `check` tells whether servers/emulator are up · `status` shows PASS/FLAKY/KNOWNRED/STALE/FAIL/NOTREADY/NOSPEC/WAIVED/NA.
A change of an app's unit-test files only (its `TEST_RE`, not `E2E_RE`) needs no e2e: the app under test is the base's. A change to shared e2e setup —
`APP_<id>_E2E_ALL_RE`, by default Playwright's config file and the folder of its `globalSetup` — runs the whole suite. When a run fails and the runner names
the failing spec files (Playwright), they run once more alone: one that passes then is `FLAKY` — G10 WARNs that it shares data or depends on order, never a
plain PASS; one that fails again fails G10.
With `SDLC_E2E_START=agent` and an `APP_<id>_START` per server, the gate starts what is down (`sdlc e2e up`, logged; `sdlc e2e down` stops it); otherwise the agent says what to start.
A server `e2e up` started keeps running between runs; once the app's code (its files, without test files and docs) changed since it started, `e2e up`/`e2e run`
restart it, so e2e never tests an old build — unless it reloads by itself: `APP_<id>_START_RELOADS=yes|no`, by default read from the command or the npm
script it runs (`--watch`, `nodemon`, `next dev`, `vite` …).
Skipping e2e on a branch is the user's yes to `sdlc e2e waive "<why>"`. `init` asks whether e2e uses the local DB or a test DB it creates.
Tests that fail on the base branch too are recorded once, not waived on every branch: after a run whose failing tests are known to be red on the base, the
user's yes to `sdlc e2e known-red "<why>"` keeps exactly those tests (Playwright: spec › title) in `ai-sdlc/.state/e2e-known-red`; a later run on any branch
whose only failures are among them is `KNOWNRED` — G10 WARNs with the reason and who last changed the spec — while any other failing test still fails. A
known-red test seen passing again is dropped. (In one project e2e tests already red on dev were waived or re-investigated on six branches in ten days.)

## Test database (e2e)
e2e runs on whatever database the running backend uses. `SDLC_E2E_DB="local"` means the dev DB; a dedicated one is set up by `sdlc testdb` (Prisma apps:
postgresql, mysql, sqlite, sqlserver, cockroachdb). Init offers it; an existing project switches with `/ai-sdlc:testdb`. Guide in Vietnamese: `docs/test-db.vi.md`.
- `sdlc testdb plan` — per Prisma app: where the URL comes from, the dev DB and the test DB it would create (`<dev db>_e2e`), masked.
- `sdlc testdb create <app> [name]` — `prisma migrate deploy` (or `db push`) against the test URL creates and migrates it, `prisma db seed` seeds it; writes
  `<dir>/.env.e2e` (mode 600, kept out of git) and `SDLC_E2E_DB=dedicated`, `SDLC_TESTDB_APPS`, `SDLC_E2E_NOTE` in the config. Refuses a non-local host
  (`SDLC_TESTDB_HOSTS` adds test servers) and a name equal to the dev DB.
- `sdlc testdb run <app> -- npm run start:dev` — runs a server on the test DB, on its usual port; `e2e check` (and so G10) is NOTREADY until a server
  started this way runs. `create` also writes `APP_<app>_START` and `SDLC_E2E_START=agent`, so the gate does this itself (`sdlc e2e up`). Back to development: `sdlc e2e down`.
  Only the app's start command (`APP_<app>_START` or that npm script, arguments allowed) or a command given `--server` counts as the server; any other
  command (`sdlc testdb run <app> -- node script.js`) is a one-off on the test DB and leaves the server's record alone.
- `sdlc testdb refresh <app>` — wipe, migrate and seed the test DB again (the user approves it in a prompt; logged). PostgreSQL: the DB is dropped and
  created again by the migrations — not `prisma migrate reset`, which Prisma (6.15+) refuses to an AI agent even after that yes — so nothing may be connected
  to it (`sdlc e2e down` stops the server `e2e up` started); the template below is dropped too and built again at the next reset.
- `SDLC_TESTDB_RESET=run` — **every e2e run starts on a fresh copy of the test DB** (PostgreSQL). `sdlc testdb reset <app>` copies the template
  `<test db>_tpl` (`APP_<app>_TESTDB_TEMPLATE_NAME`) over the test DB in about a second: the template is built once (`migrate deploy` + `db seed`), then
  only gets the pending migrations; the copy is made as `<test db>_next` and swapped in, so a failed copy leaves the test DB as it was. Before the specs
  (and before failing specs run again alone) `e2e run` stops the server `e2e up` started on it, resets it and starts the server again. A test DB that
  cannot be reset (a server or database client still connected) ⇒ `e2e run` and G10 WARN, and e2e runs on it as it is. By hand: the user approves
  `testdb reset` in a prompt. Specs still remove what they create: the specs of one run share the copy.
- `sdlc testdb rows <app>` — postgres: the rows in the test DB now and right after the last `create`/`refresh`/`reset` (recorded then). Above max(3×, +5000) it WARNs —
  specs or perf seeds leave data behind; `testdb check` and the end of every `e2e run` say the same. Cannot count ⇒ says nothing there.
- An env file written for another URL than the app's env gives now ⇒ `migrate`/`refresh` refuse and say `testdb create <app>` rewrites it (keeps the data).
- `sdlc testdb migrate <app>` — apply only the migrations the test DB lacks (none pending ⇒ nothing applied; never wipes). `e2e up` does it before it starts a server.
- `--int` on `create`/`run`/`migrate`/`refresh` — the app's **integration-test DB** (`<dev db>_int`, `<dir>/.env.int`), apart from e2e so the two never share rows.
  `create --int` writes `APP_<app>_INT_DB=testdb` and no e2e setting; G11 migrates it (pending only) and runs `APP_<app>_INT` on it.

## Integration tests (G11)
API-level specs that call an entry point for real — route → guard → validation → service → DB — in-process on the integration DB. Unit tests with faked
guards or ORM cannot fail when that wiring breaks. Per app: `APP_<id>_INT` (the suite, `{tests}` = given specs), `_INT_RE` (spec files), `_INT_REQUIRED_RE`
(boundary files: routes, guards, DTOs, schema …), `_INT_DB=testdb`. When a change needs one: `skills/run/references/test-layers.md` (I1–I7); the
`integration-specs` checklist is how the gatekeeper judges them. G11 WARNs when a boundary file changes without a spec (the reviewer decides) and, at
`--full`, runs the whole suite; failures are judged against the merge base like G5. Setting it up in a project: `skills/init/references/integration-setup.md`.
The tool reads the env file itself and never prints a password; agents never read `.env*` and never run prisma against a database by hand.

## Performance (on demand only)
`/ai-sdlc:perf orders list` measures one module or feature when you ask — it is not a pipeline step and no gate depends on it. `sdlc perf detect <path>` picks the
stack (backend · web · mobile-flutter/android/ios) from the app's files; load runs use [k6](https://grafana.com/docs/k6/) — HTTP scenarios for APIs, `k6/browser`
for web vitals (LCP/INP/CLS) — and mobile uses the platform profilers for startup/frames (k6 only for its API). Steps: agree on one scenario → `sdlc perf check`
(k6 installed? app answering?) → baseline (3 repeats, medians, warm-up excluded) → findings with numbers and `file:line` → you pick what to fix → each fix goes
through `ai-sdlc:run` with a measurable AC → re-run and before/after. Results stay local in `ai-sdlc/perf/<module>.md` (scenarios, environment, findings, a Runs table)
and `ai-sdlc/perf/<module>/*.js`. The agent never installs k6, never starts servers, and never sends load outside `SDLC_PERF_HOSTS` (default `localhost 127.0.0.1 ::1`;
the Bash guard denies `k6 cloud` and other hosts); the base URL is `APP_<id>_PERF_URL` or the app's e2e URL.

## Night run (unattended, on your Mac)
`/ai-sdlc:night` plans a list of tasks with you: INTAKE for each, every question the agent would ask asked now and written into `ai-sdlc/night/plan.md`.
You approve it (`sdlc night approve`, a yes/no prompt; any later edit needs a new approve). `sdlc night start` then runs in the background — it outlives
the chat; `caffeinate -i` keeps the Mac from idle sleep, not from lid-close sleep. Each task gets its own branch from an up-to-date base and one fresh
`claude -p` (`SDLC_ASK_MODE=deny SDLC_NIGHT=1`, `--permission-mode acceptEdits`, the tools of the evals) that runs the `ai-sdlc:run` workflow on its plan
section. A choice the plan leaves open is the agent's: `sdlc log agent`. What only you may decide (anything a hook would ask you) is left out —
`sdlc log ask "<what>" "<what I did instead>"` — and the rest is finished. During the night the hooks also deny `git push`, `sdlc bb create-pr|merge|comment`
and starting or approving a night run.
The runner, not the agent, judges each task: `done` (`sdlc ready` says yes; committed) · `not-ready` (kept as a WIP commit, with what `ready` misses) ·
`stopped` (time, turn or budget limit) · `no-change` · `failed` · `skipped`. The night ends early when claude cannot work at all (not logged in, usage
limit), the working tree changes under it, the agent leaves its branch, the plan changes, on `sdlc night stop`, past `SDLC_NIGHT_UNTIL` or at
`SDLC_NIGHT_TOTAL_USD`. Your branch is checked out again at the end; nothing is pushed or merged.
The morning report `ai-sdlc/night/report.md` (`sdlc night report`) starts with **Needs you** — tasks not done, questions left for you — then per task: the
result, what the agent decided alone, what it could not check (the `Not checked:` line of its status card), the branch and its diff, and `claude --resume <session>` to reopen that conversation; `/ai-sdlc:night morning` walks you through it.
Limits (`ai-sdlc/sdlc.config.sh`): `SDLC_NIGHT_CLI` (`claude`, default, or `gemini`) · `SDLC_NIGHT_TASK_MINUTES` (120) · `SDLC_NIGHT_TASK_TURNS` (400) · `SDLC_NIGHT_TASK_USD` (15, claude's own estimate at list
price) · `SDLC_NIGHT_TOTAL_USD` (60) · `SDLC_NIGHT_UNTIL` (HH:MM) · `SDLC_NIGHT_MODEL` · `SDLC_NIGHT_TOOLS`. Logs: `ai-sdlc/.state/night/`. In Vietnamese: `docs/night.vi.md`.

## Audit and shortcut debt
`/ai-sdlc:audit [<folder>]` judges the code that is already there — the gatekeeper judges a change, `/ai-sdlc:survey` records what the product does.
It maps first: entry points, where data comes in, is stored and goes out, and the load the project expects (README, deploy config, cron, queues — named,
or written as assumed); one `scout` per app when it covers several apps. Then it reads deep where a mistake costs most and looks, in this order, for bugs,
security and data-loss risks, what breaks at that load, risky logic with no test that would fail, slow paths and unneeded code. A finding needs a concrete
failing case and >80% certainty; a confirmed spec line is the expected behavior and the proof. At most 20, sorted with the gatekeeper's labels (must-fix
`[wrong-behavior]` `[security]` `[data-loss]` `[broken-contract]`, `[should-fix]`, `[note]`), each with what it is · what goes wrong · the smallest fix · what
happens if skipped, then `Verdict`, `Shortcuts`, `Not read` and `Left out` lines. It runs no tests, builds or servers, writes only
`ai-sdlc/audit/<date>-<scope>.md` and checks that the project's git status is unchanged. A finding becomes work through the normal workflow ("fix finding 2
of `ai-sdlc/audit/<file>`"), or several at once in a night run ("audit findings 2, 5" in `/ai-sdlc:night`). Several apps and no folder named: one app first.
**Offered at the start of a task.** At INTAKE of a FULL task or a bug fix the agent runs `sdlc audit offer <paths>`, a mechanical rule like
`review tier`: `skip` when `SDLC_AUDIT_OFFER=off`, when the user already answered on this branch (`sdlc log`), or when nobody can answer (a night run,
`claude -p`); `report <file>` when an audit younger than `SDLC_AUDIT_FRESH_DAYS` (30) covers the paths — its findings in those files are read, no new
audit; otherwise `offer <folder>` (the deepest folder holding the paths) and one question: audit it first · skip this time · don't offer it in this project.
Findings in the files the task touches can join the task with the user's yes — each one an AC whose concrete case is the RED test; the rest stay in the
report. A night plan asks once for all its tasks; in the night a report is context only. `skills/run/references/audit-offer.md` has the cases.
**Shortcut debt.** A deliberate shortcut with a known limit gets one comment, `shortcut: <the limit>, <when to upgrade>` (the project's comment rule in
`project.md` wins). `sdlc debt [path…]` lists them, one line each, `no-trigger` when nothing says when to upgrade (`git grep` over tracked and untracked files;
ignored files, `ai-sdlc/` and Markdown skipped; read-only). The gatekeeper and the audit take a shortcut that names its limit as a decision, not a finding,
unless the expected load already crosses it; one a diff adds with no limit or no upgrade condition is `[should-fix]`. In Vietnamese: [docs/audit.vi.md](docs/audit.vi.md).

## Evals (does the agent really follow the workflow?)
`python3 evals/run.py list` · `python3 evals/run.py run basic --budget 1.5` · `run all`. Each scenario builds a throw-away git project, loads this checkout as the
plugin, runs `claude -p` headless and asserts on the recorded tool calls and resulting files. Run it after changing a skill, agent or hook; compare cost/turns over time.
A failing scenario keeps its fixture and transcript (`_transcript.jsonl`) for inspection. `python3 evals/run.py dry-run all` costs nothing: it builds every fixture
and checks it sets up what its scenario needs. Rules that matter also get a *competing* prompt — one asking for the forbidden shortcut (`bypass`).

**Task benchmark** — `python3 evals/bench.py --task discount|stock|all --pairs 3` runs realistic tasks on a small layered API with and without the plugin,
the two sides of a pair in parallel, on the same project knowledge: `discount` is well specified; `stock` has traps a single pass tends to miss (all-or-nothing on a
short line, the same SKU on two lines, ordering exactly what is left). Hidden acceptance tests are written only after both finish. It prints medians of time, cost,
tokens, tool calls, test/gate/review runs, and hidden tests passed (≈ $0.3 per pair with Sonnet). Results so far: `evals/results.md`.
CI (`.github/workflows/checks.yml`) runs the deterministic checks — lint-shell, test-gate, test-hooks, test-perf (fake k6), eval dry-run — on Linux and macOS (bash 3.2) for every PR and on `main`.

## Measure once, review once
Run the full gate once, after your last edit: lint/typecheck/tests are remembered for the identical code (`cached`), so the gatekeeper and any later call are free. Only changed code is measured again.
G5 decides how much to test, by the suite's own measured time — nobody has to know it in advance. The gate times every whole-suite run (per app, in `ai-sdlc/.state/`).
A suite that fits `SDLC_SUITE_BUDGET` (seconds, default 300) runs **whole** at every `gate --full` — related tests cannot see indirect effects, and a fast suite makes that free;
a suite never timed runs whole once, to be timed. A slower suite runs the **tests related to the change** (`APP_<id>_TEST_SCOPED`, e.g. `jest --findRelatedTests {files}`,
`vitest related`, `flutter test {tests}`), and still the whole suite with `--all-tests` (VERIFY at FULL level), when a `TEST_ALL_RE` file changes (dependencies, test config;
`/ai-sdlc:learn` adds paths there after a regression slipped through), when a source file is deleted, or when a confirmed spec covers the change. The G5 line says which and why.
The budget is not a limit: it only decides what the gate picks by itself, and the agent runs any suite whole with `--all-tests` when the change needs it (logged).
`SDLC_SUITE_BUDGET=off` keeps related tests unless one of those signals.
G12 watches test speed: at `--full`, after G5 is green, the unit-test files the branch adds or changes run once more, one file at a time, with a duration report.
Defaults: vitest/jest (jest-style JSON), Flutter (`flutter test --concurrency=1 --file-reporter json:…`, the JSON event stream) and Gradle (the `TEST` task once
with one `--tests <class>` per changed file, its JUnit XML results; instrumented `src/androidTest` tests are never timed). Any other runner: `APP_<id>_TEST_TIMED`
with `{files}` and `{out}`, and `APP_<id>_TEST_TIMED_FORMAT` = `jest-json` | `flutter-json` | `junit-xml` — any tool that writes JUnit XML works (iOS: `xcbeautify
--report junit`). A file averaging more than `APP_<id>_TEST_SLOW_MS` per test (default 300 ms) WARNs, a file new on the branch above twice that fails; each line
names the file, its average, test count and three slowest tests. Local serial numbers — CI is usually several times slower. `sdlc doctor` shows each app's
budget and report format. The build loop has a FAST step for it (`skills/run/references/tdd-loop.md`).
While building: only the test files you wrote; a hook lints each edited file, and each source file a shell command wrote (a python script, `sed -i`, a formatter —
in real sessions about as many edits as through Edit/Write) right after that command; typecheck and suites run once, in the gate. `--fast` is the cheap optional check (staged files in pre-commit, else the branch diff).
Touching any source file means one review (the Stop hook enforces it). `sdlc review tier` decides who, by a mechanical rule: a small, low-risk diff (≤ `SDLC_SELF_REVIEW_MAX_LINES`
= 40 changed source lines in ≤ `SDLC_SELF_REVIEW_MAX_FILES` = 2 files, tests excluded; no path matching `SDLC_SECURITY_RE` — auth, roles, secrets, tokens, sessions,
`AndroidManifest.xml`, `Info.plist`, entitlements, deep links, webviews… — or `SDLC_REVIEW_RISK_RE` — payments, migrations, dependency manifests…; no confirmed spec
covering it; no FULL task) gets the agent's own review against `sdlc checklist self-review`, recorded with
`sdlc review self "<what you checked>"` (refused unless the tier says self and the gate is green on that code; logged). Everything else gets the gatekeeper, which
reviews each piece of code once and, after a BLOCK and a fix, just the delta (`sdlc diff --since-review`); after a BLOCK the tier always says gatekeeper, so it checks the fix.
After the gatekeeper's PASS the same rule measures only what changed since that PASS (test lines included, risky paths and confirmed specs still go to the gatekeeper):
a small follow-up — a tweak the user asks for, a bot's nit — is the agent's self-review instead of another gatekeeper run (in one project 14 of 43 re-reviews after a PASS
were such deltas, and all 14 passed). Each review is a new gatekeeper spawned in the foreground: SendMessage to an earlier one returns at once, and waiting for it meant
polling (46 loops, about 55 minutes, in the measured sessions). `SDLC_SELF_REVIEW=off` sends every change to the gatekeeper.
The gatekeeper sorts findings by what has to happen, not by a felt severity: **must-fix** (BLOCK; labelled `[wrong-behavior]` `[security]` `[data-loss]`
`[broken-contract]` `[weak-test]`), **should-fix** (small, inside the diff's lines — fixed in the same round as the must-fix items, never a round of its own) and **note**.
It reads past the diff where the diff reaches: every caller of a signature, return value, field or behavior the change alters (a caller left on the old
shape is `[broken-contract]`, even in a file the diff does not touch), and — when the diff writes, loops over stored data, caches or keeps state — the load
the project expects (races, a query per item, lists that only grow, per-process state). Code the diff adds but does not need (a helper the repo already has,
what the standard library does, an abstraction with one implementation) is should-fix.
After `SDLC_REVIEW_MAX_ROUNDS` (3) BLOCKs on a branch the agent stops and hands the open items to the user. The agent ends every stop with a status card
(tests, review, e2e, decisions, open items, what nobody could check and its risk, what it needs from the user).
While building, the code itself is kept small: GREEN first lists every place the change must reach (callers, tests, fixtures, config, exports), then stops at
the first rung that does the job — not needed · already in the repo · standard library or platform · an installed dependency · one readable line · the least
new code — and never cuts validation, data-loss handling, security or accessibility. A bug is fixed once, in the shared code, after a grep of every caller.
**Done = `sdlc ready`:** a green `gate --full` and a review on exactly this code (it reads state, runs nothing). The pre-push hook and `bb create-pr` ask it,
so unverified or unreviewed code is not pushed by an agent; a committed tree counts even when later edits sit uncommitted.
RECORD writes specs only when the user stated a rule or the task changed product behavior; EDGE tests cover branches with business meaning, not every `if`.
Change dependencies? `sdlc gate --no-cache` for one fresh measurement.

## Measuring (does it really save time and tokens?)
`bash ai-sdlc/bin/sdlc report` analyses the latest Claude Code session of the project (`--host antigravity` for Antigravity transcripts; `report --list`, `report <id>`, `report --compare <idA> <idB>`, `--since/--until` to cut one task out of a long session).
Watch: startup context · tokens · re-runs with nothing written in between · gate runs served from memory · gatekeeper runs (≈1 per task) · workflow hook blocks.
Compare tasks of similar size, over several tasks; one session proves nothing. Session cost totals depend on session length, so compare ratios, not dollars.

## Cost and context
Judging or writing agents (`dev`, `gatekeeper`, `fixer`) use the model you chose. Mechanical reading goes to `scout` (Haiku, read-only). Router and references load per step;
rules/specs are listed by touched path; long logs, PR threads and `init`'s code scan (one scout per app) are digested by `scout` before they reach the main context.
Haiku is not used where it would write tests, judge a diff or fix code (a weak test or a missed finding costs a BLOCK round), nor for short work the
main agent already has in context (a spawn starts cold; switching a turn's model rereads the whole conversation without its cache).
The largest cost is not a step but the conversation's length: every turn re-reads the whole context. In the measured sessions about three quarters of the cost
was cache reads, 90 % of them in turns above 150k tokens — conversations that carried task after task; one conversation per task would have halved them.
So when a task is finished (committed, `sdlc ready` yes) in a conversation above `SDLC_CLEAR_HINT` tokens (default 150000; `off` disables), the Stop hook leaves
the user a note to `/clear` before the next task — a `systemMessage`: no model turn, nothing added to the context; once per conversation and commit.
Nothing is lost: the workflow's state is in `ai-sdlc/` and git, and SessionStart reads it back.

## Existing debt
Lint (G3), typecheck (G4) and tests (G5) fail only for what a change **adds**, judged against the merge base: G3 per changed file, G4 by re-running the typecheck once per base commit in a
throw-away worktree, G5 by running the tests that fail now on the merge base (only those files, once per base commit and file set) and comparing test names
(`APP_<id>_BASE_LINKS`, default `node_modules`, links installed/generated folders into the worktree). Errors and failing tests already on the base branch are a WARN that names the files and
their last author, so someone else's debt neither blocks the branch nor its e2e run. A test that fails on the branch but passes on the base, or is new, fails the gate — also when the
failure count stays within the baseline. `TEST_PARSER=exit` prints no test names, so there a failing run stays red. The counts in `baseline.env` are a ratchet and the fallback when the base
cannot be measured. They are measured, never typed: `bash ai-sdlc/bin/sdlc baseline init` (init's step, or an app added later) runs each app's typecheck and whole suite with
the gate's counters and writes the keys the file lacks — clean numbers at once, existing debt only with `--accept`; `gate --update-baseline` only tightens; a baseline is
raised only by the user with `bash ai-sdlc/bin/sdlc gate --full --all-tests --reset-baseline` (agents are blocked from both).
G3 compares each changed file's lint errors with its merge-base version for eslint and SwiftLint (stdin command derived) or any linter with `APP_<id>_LINT_STDIN`;
it counts eslint, `path:line:col: error:` (SwiftLint, swiftc, clang) and `error •` (dart/flutter analyze) output, and a failing linter whose output it cannot count fails. Before committing a change to the core's scripts run `bash tools/lint-shell.sh`, `bash tools/test-gate.sh`, `bash tools/test-hooks.sh`, `bash tools/test-perf.sh`, `bash tools/test-testdb.sh`, `bash tools/test-night.sh` and `bash tools/test-release.sh` (the full release steps: [CLAUDE.md](CLAUDE.md)).

## Who decides
Nothing in the flow asks the user to type a command. Three kinds of decisions, all visible afterwards in `sdlc log` (`ai-sdlc/decisions.log`, per branch) and in the hand-off:

| Who | What | How |
|---|---|---|
| User, in chat | ambiguous business rule · PENDING decision · implied architecture choice · the FULL plan · won't-fix of a must-fix finding · going on after the review limit | the agent asks; `sdlc log user …` when it shapes the task |
| User, one click | new dependency · `sdlc e2e waive "<why>"` · `sdlc e2e known-red "<why>"` · `sdlc rules/specs confirm` · `gate --reset-baseline` · `sdlc baseline init --accept` · `sdlc testdb refresh` · `git reset --hard`, `clean -f`, `prisma migrate reset`, DROP/TRUNCATE | the agent runs it; the Bash hook answers `ask`, so Claude Code shows a yes/no prompt; the `sdlc` ones log themselves |
| Agent, then tells | level when unsure · code vs stale docs · new code follows a confirmed rule old code breaks · `--all-tests` · starting e2e servers (`sdlc e2e up`) · optional findings | decides, says it in one line, `sdlc log agent "<what>" "<why>"` |
| Nobody | reading/editing `.env*` · gate bypass flags · pushing/merging protected branches · hand-editing `ai-sdlc/.state/`, `baseline.env` | denied; the `sdlc` command for the job exists |

Every hook rule that asks is decided after all deny rules, so one command line cannot hide a denied part behind an asked one.
In a night run nobody is in the chat: the two "User" rows become `sdlc log ask "<what>" "<what I did instead>"` lines for the morning report, the
approved plan stands for the FULL plan, and the agent row stays as it is.

## Hook switches
In non-interactive runs (scheduled agents, evals, CI) set `SDLC_ASK_MODE=deny` (the older `SDLC_DEPS_MODE=deny` works too) — every hook question then becomes a denial, because nobody can answer a prompt there.
`SDLC_HOOKS=off` disables all hooks; `SDLC_HOOK_<BASH|EDIT|READ|DEPS|RULESREAD|POSTLINT|SESSION|COMPACT|STOPGATE|REVIEWNAG|REVIEWMARK>=off` disables one
(set in `.claude/settings.local.json` → `env`). Git hooks (pre-commit `gate --fast`, pre-push `sdlc ready --push`): `SKIP_SDLC_GATE=1 git commit|push …` (humans only — the Bash guard denies it to agents, like `--no-verify`, `commit -n` and `core.hooksPath`;
the legitimate ways past a red line are the user's one-click waive / reset-baseline).

What the guards hold for agents: a shell command that names a secret file (`.env*`, examples excepted) may only list or test it; workflow state (`ai-sdlc/.state/`,
`baseline.env`) is written only by the `sdlc` tools; `sdlc review mark` works only inside the gatekeeper (hooks get `agent_type` from Claude Code). The project template
also denies `Read(.env…)` natively. The Bash guard reads the command text, so it is best effort — OS-level enforcement is the Claude Code sandbox (see `BACKLOG.md`).
It judges each simple command: `;`, `|`, `&` inside quotes are text (`grep -E "a|b" ai-sdlc/.state/x.log` only reads), and a heredoc body is text for its command
(a commit message, a PR body, a file's content) unless something that runs code reads it (`python3 - <<EOF`, `cat <<EOF | sh`). Project denies
(`SDLC_DENY_BASH`) name what must not run: a line that only shows text (`cat`, `grep`, `git log` …) is never denied by them.
The Stop reminders are for work the conversation did: one that changed no code since it started (a question, a look around) is not asked to finish
the unfinished work it found. The gatekeeper's verdict is read from its last message or, when that is only a summary, from the report it handed back.

## Gates
G0 env (red ⇒ the gate stops: errors on a broken environment are not the code's) · G1 tests (a focused `.only` fails, a skip added to a declared test WARNs; the trace tag only with `SDLC_TRACE_TAG=warn|fail`) · G2 secrets · G3 lint (changed files) · G4 typecheck (new errors only) · G5 tests (whole suite within `SDLC_SUITE_BUDGET`, else related to the change; new failures only; the branch's new and changed tests run against the merge-base code too — passing there WARNs: they cannot catch the change) ·
G6 protected branch · G7 data-state drift · G8 migrations (a new foreign key without an index, or a new table outside the approved DB design, WARNs) · G9 golden files/spec paths still exist · G10 e2e fresh (FLAKY and KNOWNRED WARN) · G11 integration (boundary change without a spec WARNs; suite runs at `--full`, new failures only) · G12 test speed (changed test files within `APP_<id>_TEST_SLOW_MS` per test). Modes: `--fast` (pre-commit) · `--prepush` · `--full` (`--all-tests` for whole suites).
Exit 2 = blind gate (nothing verified).

## Adding a stack
Write `gate/packs/<name>.sh` with `pack_<name>_env <app> <dir>` (and optional `pack_<name>_migration`), a checklist in
`skills/run/checklists/`, a detector branch in `skills/init/scripts/detect.sh`, and a config example in
`templates/project/sdlc.config.sh`. Add an eval scenario.

## Credits
Several ideas are adapted from [ECC](https://github.com/affaan-m/ECC) (MIT License, © 2026 Affaan Mustafa): the gatekeeper's finding rules and false-positive list
(`code-reviewer`), security checklist items (`security-reviewer`, `security-review`), the bug path (`orch-fix-defect`), `/ai-sdlc:learn` (`learn-eval`),
the "tried and failed" log (`save-session`), and competing-prompt evals (`skill-comply`).
Ideas from [Ponytail](https://github.com/DietrichGebert/ponytail) (MIT License, © 2026 DietrichGebert), rewritten for this workflow: the order in which GREEN picks a
solution and the list of places a change must reach (`skills/run/references/tdd-loop.md`), a bug fixed once in the shared code, the gatekeeper's checks of
callers outside the diff, real load and unneeded code, the status card's `Not checked:` line, `shortcut:` comments with `sdlc debt`, and `/ai-sdlc:audit`. See `BACKLOG.md` for what was looked at and left out.
The `cloud-*` checklists and the lock-order, index and search lines of `db-prisma` draw on [aws/agent-toolkit-for-aws](https://github.com/aws/agent-toolkit-for-aws) and
[google/skills](https://github.com/google/skills) (both Apache-2.0) and [supabase/agent-skills](https://github.com/supabase/agent-skills) (MIT), rewritten as review rules.
The database design step draws on [timescale/pg-aiguide](https://github.com/timescale/pg-aiguide) (Apache-2.0) and [mohitagw15856/pm-claude-skills](https://github.com/mohitagw15856/pm-claude-skills) (MIT).
