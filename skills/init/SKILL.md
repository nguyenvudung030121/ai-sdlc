---
name: init
description: Bootstrap the AI-SDLC workflow in a repository — detect the stack (Node/NestJS/Prisma/Next.js, Python, Flutter, Android, iOS), write the local project adapter (ai-sdlc/ config, rules, shim), keep it out of the team's git, measure the baseline. Use when the user wants to set up or re-configure the SDLC/agent workflow in a project.
argument-hint: "[re-init]"
disable-model-invocation: true
---

# AI-SDLC init

Everything this writes is **local**: never commit it, never edit the team's `.gitignore` — use `.git/info/exclude`.
Opened in a folder that is no git repo but holds several (e.g. `android/` and `ios/`, each with its own git): set up each repo the user picks, one at a time,
every step below run inside it (`cd <repo> && …`) — each gets its own `ai-sdlc/`. Then the session can stay in the folder: hooks judge each edit by the repo holding the file.

1. **Fingerprint:** `bash "${CLAUDE_SKILL_DIR:-<dir of this SKILL.md>}/scripts/detect.sh"`. Read the output; open files only to resolve doubts.
2. **Ask the user (one AskUserQuestion / `ask_question`, ≤4 questions)** what the repo cannot tell you:
   integration branch + protected branches · PR mode (`manual` / `bitbucket`) · track MOCK/REAL data-state? ·
   reply language. Skip a question whose answer is certain from the fingerprint.
3. **Write the adapter** from `../../templates/project/` (next to this skill's plugin root; `${CLAUDE_SKILL_DIR}/../../templates/project/` when set):
   - `ai-sdlc/sdlc.config.sh` — `SDLC_CORE` = a stable checkout of this repo: the user's local clone if they develop the core,
     else `~/.claude/plugins/marketplaces/ai-sdlc-custom` or `~/.gemini/config/plugins/ai-sdlc` (never the versioned `plugins/cache/...` path — it changes on update),
     one `APP_<id>_*` block per detected app (skip `scripts-only` and `docs-only` folders) with commands taken from the project's real scripts. **Never** put an
     auto-fixing lint script in `LINT` or `FORMAT` — call the linter directly on `{files}` (for Python: `uv run ruff check {files}` or `.venv/bin/ruff check {files}`, never `--fix` or `--unsafe-fixes`; if CI also runs `ruff format --check`, set `FORMAT='... ruff format --check {files}'` separately instead of chaining `&&` in `LINT`). Give every app with a jest, vitest, flutter or pytest suite a
     `TEST_SCOPED` (the tests related to the change; examples in the template) and a `TEST_ALL_RE` for its dependency and test-config files;
     `TEST` stays the whole suite. For Python apps, set `PACKS="python"`, `TYPECHECK='uv run ty check --python-platform all'` (or `basedpyright`/`mypy`), `TEST_PARSER='pytest'`, and `TEST_RE='(^|/)(test_[^/]+|[^/]+_test)\.py$'`. When `TEST` is an npm script, set `TEST_FILES='npm test -- {tests}'`. G12 times changed test files by itself
     for vitest, jest, pytest, Flutter and Gradle (`TEST_SLOW_MS`, default 300 ms per test; for Python repos with crypto/KDF, Arrow/DuckDB, or real file I/O unit tests, set `APP_<id>_TEST_SLOW_MS=1500` so real crypto/I-O tests stay green while `time.sleep()`/unbounded AI fixtures are still caught, or `off` only if CI owns timing). Another runner (iOS/XCTest…) only with a `TEST_TIMED` and its
     `TEST_TIMED_FORMAT` (jest-json, flutter-json, or junit-xml from any tool that writes JUnit XML, e.g. `xcbeautify --report junit`). Fill `SDLC_CHECKLIST_MAP` from the stack
     (e.g. `^backend/|backend-nestjs security silent-failure`, `prisma/|db-prisma`, `^frontend/.*\.tsx$|web-react-next i18n a11y`,
     `\.py$|silent-failure python-data-io`, `(opensearch|elastic|ecs|mapping|search|ingest).*\.py$|opensearch-ecs`,
     `\.dart$|mobile-flutter`, `\.kt$|mobile-android`, `\.swift$|mobile-ios`, AI feature paths `|ai-features`).
     `cloud-aws`, `cloud-gcp` and `cloud-k8s` need no line: they load by themselves when a changed file uses that cloud.
   - `ai-sdlc/project.md` (fill Context + Conventions from evidence; leave Decisions with SD-1 only; never invent guardrails —
     add a guardrail only with a file path proving it), `ai-sdlc/queue.md`, `ai-sdlc/data-state.md` if data-state is on.
   - `ai-sdlc/bin/sdlc` from `sdlc-shim` (chmod +x), `ai-sdlc/.gitignore` containing `.state/`.
   - `CLAUDE.local.md` from the template (≤ 40 lines: repo map + workflow pointer). If one exists, merge — keep the user's rules.
   - `.claude/settings.local.json`: merge the template's permissions (both `allow` and the `.env` `deny` rules); if `CLAUDE.md` auto-load is large (detect output),
     propose adding it to `claudeMdExcludes` and listing it in `SDLC_WATCH_FILES` — only with the user's OK.
   - **Gemini CLI / Antigravity local files:** run `bash ai-sdlc/bin/sdlc host-setup` — writes `.agent/rules/ai-sdlc.md`, `.agent/workflows/sdlc-*.md`, `.antigravityignore` and `.geminiignore`, and excludes them in `.git/info/exclude`.
4. **Keep it out of git:** for every path the detect output marks `NO` under ignored-by-git, append it to `.git/info/exclude`.
5. **History for the adapter:** `git init` inside `ai-sdlc/` (local only, no remote) and commit the initial state.
6. **Rules (architecture / conventions per app):** follow `references/rules-scan.md` (under this skill's folder, `${CLAUDE_SKILL_DIR}/references/rules-scan.md`) — scaffold
   `ai-sdlc/rules/` with `bash ai-sdlc/bin/sdlc rules scaffold`, scan the code, write drafts, ask the user about conflicts.
   Never mark anything `confirmed`.
   Also `bash ai-sdlc/bin/sdlc specs scaffold` (an empty specs index only — specs are recorded while working, or researched for the whole system when the user runs `/ai-sdlc:survey`).
   **E2E:** if any app has or needs an e2e suite, follow `references/e2e-setup.md` — including asking the user whether e2e runs on the local dev DB or on a test database that init creates now (`sdlc testdb`).
   **Integration:** for every server app with a database, follow `references/integration-setup.md` — a framework's sample spec is not an integration layer; no layer ⇒ an honest gap in `testing.md` and the user decides now or later.
7. **Baseline:** `bash ai-sdlc/bin/sdlc doctor`, then on a clean tree `bash ai-sdlc/bin/sdlc baseline init` — it runs each app's TYPECHECK and whole TEST suite
   with the gate's own counters, times the suites (`SDLC_SUITE_BUDGET`, default 300 s) and writes the keys `ai-sdlc/baseline.env` lacks. Never write that file
   yourself (the hooks deny it). Red G0 ⇒ it writes nothing: fix the environment first. Read the error lines it prints: a failure the environment causes
   (a git-ignored config file, SDK, simulator) is fixed, then run it again — never recorded. Errors or failing tests that are debt in the code are written only by
   `baseline init --accept`, the user's call (the hook asks): say which they are. Report the numbers and suite times it measured.
8. **Git hooks** (ask first — it changes the user's `git commit` and `git push`): `bash ai-sdlc/bin/sdlc install-git-hooks` — pre-commit runs `gate --fast`,
   pre-push runs `sdlc ready --push` (the pushed code must have a green `gate --full` and a review; a human can still push work in progress with `SKIP_SDLC_GATE=1`).
9. Report: files written, baseline numbers, rules status (`sdlc rules status`) and which drafts need the user's review, what to decide next. Remind: enable the plugin for this repo with
   `claude plugin install ai-sdlc@ai-sdlc-custom --scope local` if not done.
