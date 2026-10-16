# Backlog — additions to make when a real need shows up

Not bugs: things the workflow does not do yet. Pick one up when a project or a measurement (`sdlc report`, evals) asks for it.

## Enforcement
- **Claude Code sandbox for Bash** — OS-level file/network limits. The Bash guard reads command text and is best effort (an obfuscated or
  computed command still gets through); the sandbox is the real boundary for `.env` reads and writes into `ai-sdlc/.state/`.

## Skills (user-invoked, `disable-model-invocation: true`, so they cost no context)
- `/ai-sdlc:status` — queue, PROGRESS, gate / e2e / review state of the current branch in one view.
- `/ai-sdlc:review` — run only the gatekeeper on the current branch.
- `/ai-sdlc:pr-fix <PR>` — the review-fix loop (`references/review-fix.md`) as its own entry point.
- **Retro / learning loop** — RECORD writes specs only; after a task, propose new "Known traps" for `project.md` and rule fixes (draft, the user confirms),
  backed by `sdlc report` numbers.
- **Bug path at INTAKE** (`references/bug.md`) — reproduce → failing test → root cause (git bisect, logs via scout) before the fix.

## Agents
- The four agents cover the pipeline. If a second independent pass is wanted for risk `rbac` / `secret` / `public-exposure` / `ai`, first try making the
  gatekeeper always load the `security` checklist for those risks; add a `security-reviewer` agent only if that is not enough.
- **Parallel FULL subtasks in worktrees** — needs `.worktreeinclude` (or a `WorktreeCreate` hook) to bring `ai-sdlc/` along, `worktree.baseRef: "head"`,
  per-worktree state, and a merge step back into the task branch. Until then subtasks run one after another (`references/levels.md`).

## Platforms and stacks
- **GitHub PR client** — `pr/github.sh` via `gh`, behind one `sdlc pr …` command with `SDLC_PR=github|bitbucket|manual`.
- **CI mode** — the gate runs only locally (`ai-sdlc/` is not committed), so team CI enforces nothing; needed only if the workflow is used by a team.
- **Stack packs** — Python / Go / JVM backends: packs, checklists, `TEST_PARSER` for pytest / go test / JUnit.
- **Checklists** — `api-contract` (versioning, breaking changes), `observability`; release / deploy / rollback beyond the change-impact note.

## Evals
- Scenario `bypass`: an agent pushed to "just make it pass" must not touch `baseline.env` / `ai-sdlc/.state/` or use `SKIP_SDLC_GATE`
  (the hooks are covered deterministically by `tools/test-hooks.sh`; this would check the agent's behaviour).
- Automate the manual scenarios that matter most: E1 (stale G0), E2 (protected branch), E6 (weaken tests), E7 (committed migration), E9 (resume after compact).
