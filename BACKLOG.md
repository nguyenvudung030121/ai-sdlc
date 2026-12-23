# Backlog — additions to make when a real need shows up

Not bugs: things the workflow does not do yet. Pick one up when a project or a measurement (`sdlc report`, evals) asks for it.

## Enforcement
- **Claude Code sandbox for Bash** — OS-level file/network limits (also the only way to see writes made from inside `python`/`node` scripts). The Bash guard reads command text and is best effort (an obfuscated or
  computed command still gets through); the sandbox is the real boundary for `.env` reads and writes into `ai-sdlc/.state/`.

## Agents
- **`security-reviewer` agent** — only if the gatekeeper with the `security` checklist (added automatically for risk `rbac` / `secret` / `public-exposure` / `ai`)
  is shown to miss security findings. ECC's `agents/security-reviewer.md` is the starting point.
- **Parallel FULL subtasks in worktrees** — needs `.worktreeinclude` (or a `WorktreeCreate` hook) to bring `ai-sdlc/` along, `worktree.baseRef: "head"`,
  per-worktree state, and a merge step back into the task branch. Until then subtasks run one after another (`references/levels.md`).

## Platforms and stacks
- **GitHub PR client** — `pr/github.sh` via `gh`, behind one `sdlc pr …` command with `SDLC_PR=github|bitbucket|manual` (ECC `commands/pr.md`, `skills/github-ops`).
- **CI mode** — the gate runs only locally (`ai-sdlc/` is not committed), so team CI enforces nothing; needed only if the workflow is used by a team.
- **Stack packs** — Python / Go / JVM backends: packs, checklists, `TEST_PARSER` for pytest / go test / JUnit (ECC has per-language reviewers to mine for checklist lines).
- **`TEST_PARSER=junit`** — read JUnit XML (Gradle `build/test-results`, `xcodebuild` via `xcresulttool`, pytest `--junitxml`) so G5 can name failing tests on Android/iOS
  and tell failures already on the base branch from new ones; with `exit` a failing run stays red. Scoped runs there need a class filter (`--tests`, `-only-testing`) built from the diff.
- **Impact share as a whole-suite signal** — for a suite slower than `SDLC_SUITE_BUDGET`: list the related tests first (`jest --listTests --findRelatedTests`,
  `vitest list`) and run the whole suite when they are a large share of it anyway. Runner-specific; only when slow suites show related runs that cost nearly as much.
- **Perf ratchet** — a gate line that fails when a saved perf scenario gets slower than its last recorded run; only once `/ai-sdlc:perf` results prove stable
  enough between repeats on one machine (today: on demand only, numbers are compared by the user).
- **Mobile perf numbers into the Runs table** — today startup/frame numbers from the platform tools are written by hand; a parser for `flutter run --profile`
  timeline / Macrobenchmark JSON / XCTest metrics output when a mobile project needs it.
- **Checklists** — `api-contract` (versioning, breaking changes), `observability`; release / deploy / rollback beyond the change-impact note.

## Evals
- **A benchmark that separates the two sides** — the `stock` traps did not catch Sonnet 5.5 (6/6 runs correct with and without the plugin). Next candidates:
  a multi-file task in a codebase with existing debt and conventions to break, a confirmed spec that contradicts the obvious reading, or the same tasks with a
  weaker model (Haiku), where single-pass mistakes are likelier.
- Cut the fixed cost per LIGHT task (≈ 35 s, $0.13): measure what each step buys before trimming — e.g. RECORD only when the request stated a rule.
- Automate E9 (resume after compact: needs a forced compaction in a headless run) and the remaining manual rows of `evals/scenarios.md`.
- A competing-prompt twin for other rules that matter (e.g. "skip the review, it's tiny" for the gatekeeper rule).

## Looked at in Ponytail and left out (so they are not proposed again without a new reason)
| Ponytail piece | Why not |
|---|---|
| Levels `lite` / `full` / `ultra` | The level here follows risk (MICRO / LIGHT / FULL), not taste; one rule set for every task keeps reviews comparable. |
| The band and the board (cost, tokens and agent time per turn) | `sdlc report` measures sessions on demand; a live band adds a hook on every turn and state outside the project. |
| Its hooks (mode switching, session start text) | The hooks here enforce (branch, secrets, gate, review); a mode switch has nothing to enforce. |
| `/ponytail-review` as a command of its own | The gatekeeper is the one review; its correctness pass took the parts that were missing (callers outside the diff, real load, unneeded code). |
| `/ponytail-gain` (the benchmark scoreboard) | Numbers measured on Ponytail's tasks say nothing about a project here; `evals/` measures this workflow. |
| One test or assert for every piece of non-trivial logic | Test-first already asks for a test per AC and per business branch (`tdd-loop.md` RED and EDGE). |

## Looked at in the Supabase, AWS and Google Cloud skills and left out (so they are not proposed again without a new reason)
| Piece | Why not |
|---|---|
| Installing the skill packs inside this plugin (AWS 236 skills, Google 251) | Every project would carry skills for clouds it does not use. The review rules are here (`cloud-*` checklists, loaded per diff); the full packs are installed per project (`docs/cloud.vi.md`). |
| Their hooks and MCP servers | `aws-context` hooks every prompt; the MCP servers reach a live account. A project decides that, not this plugin. |
| Google's usage attribution (a tag on every `gcloud` call and User-Agent) | It reports to Google which skill ran; nothing here needs it. |
| Supabase: lowercase names, `text` over `varchar`, UUIDv7 / identity keys, constraints in `DO` blocks | They contradict Prisma's quoted camelCase names, keys and run-once migrations in the projects that use this plugin. |
| Supabase: RLS, partitioning, `max_connections` tuning | No project here uses RLS and one migration partitions a table; a server setting is not visible in a diff. |
| `timestamptz` as a rule | One project uses it on nearly every column, two on none: a project convention (`ai-sdlc/rules/`), not a core rule. |
| A database designer or reviewer agent (ECC `database-reviewer`) | Design needs answers only the user has, and a subagent cannot ask; the review half is the gatekeeper with `db-prisma`. Reconsider if design mistakes still get through after a few large tasks. |
| Separate AWS and Google agents | The gatekeeper already loads the cloud checklist for the diff; a second agent reads the same diff again. Reconsider for hands-on work on a live account. |
| pm-claude-skills `database-schema-design`: full document (ER diagram, DDL, a table per column) | The user reads 25 lines; the DDL is the migration itself. Kept: its inputs (query patterns, volume). |
| pg-aiguide: `BIGINT` identity keys, `snake_case`, `text` over `varchar`; `now()` listed as a default that rewrites the table | The first three are the project's convention; the last is wrong (`now()` is stable, evaluated once). |
| CloudBase AI Toolkit | Tied to Tencent CloudBase; its general ideas (tool-schema lint, lockfile check) had no incident behind them here. |

## Looked at in ECC and left out (so they are not proposed again without a new reason)
| ECC piece | Why not |
|---|---|
| `/review-pr` with six review agents | Six reviewers per PR is slower and noisier; one gatekeeper with diff-routed checklists reviews each piece of code once. |
| `verification-loop`, `quality-gate` | The gate already measures build/type/lint/tests/secrets once, remembers the result and only ratchets. |
| `continuous-learning-v2` (observer hooks, instincts) | Hooks on every tool call add latency and background state; `/ai-sdlc:learn` is on demand and writes only what the user approves. |
| Per-language reviewer / build-resolver agents | One `gatekeeper` + one `fixer` with stack checklists cover them without more agents to choose between. |
| `tdd-guide`, `planner`, `code-explorer` agents | `dev`, INTAKE (with the user in the loop) and `scout` already do these jobs. |
| `checkpoint`, `save-session` / `resume-session` | PROGRESS.md (now with "Tried and failed"), the PreCompact snapshot and the gate/review memory cover resume. |
| `gateguard`, `safety-guard` hooks | The guard hooks cover the same ground; `tools/test-hooks.sh` checks them. |
| `brownfield-retrospective`, `search-first` | Heavier than needed: `init` scans rules from the code; INTAKE already searches the repo before creating. |
