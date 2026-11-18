# Init step "E2E": set up automatic end-to-end tests

Only for apps that have (or should have) an e2e suite. The suite runs automatically at VERIFY (`gate --full --e2e`); this step records how.

## 1. Detect (from the fingerprint + repo)
| Stack | Suite | Command to put in `APP_<id>_E2E` | Spec regex `_E2E_RE` | Readiness |
|---|---|---|---|---|
| Web (Playwright) | `playwright.config.*`, `*.e2e.spec.ts` | `npx playwright test {files}` | `\.e2e\.spec\.ts$` | `_E2E_URLS` = app + API base URLs |
| Android | `androidTest/` | `./gradlew connectedDebugAndroidTest -q` | `androidTest/` | pack `android` (needs an online emulator/device) |
| Flutter | `integration_test/` | `flutter test integration_test` | `integration_test/` | pack `flutter` (emulator or simulator) |
| iOS | `*UITests` target | `xcodebuild test -scheme <S> -destination "platform=iOS Simulator,name=<device>" -quiet` | `UITests/` | pack `ios` (booted simulator) |
| Maestro/Detox/other | its CLI | the CLI command | its flow file regex | `_E2E_CHECK` (a command that exits 0 when ready) |
No suite yet ⇒ leave `APP_<id>_E2E` empty and tell the user e2e is off for that app (offer to add one as a task).

## 2. Ask the user — which data do e2e tests run on? (one AskUserQuestion)
Only when an app's e2e touches a backend/database. First run `bash ai-sdlc/bin/sdlc testdb plan` (it needs only the app blocks init already wrote) so the question can name
the test database it would create. Options:
- **Test database, created now (recommended)** — `<name>` next to the dev DB, migrated and seeded; the dev data is never touched. For e2e the user starts the
  backend with `sdlc testdb run <app> -- <start command>` (same port); the gate checks that before every e2e run.
- **Local dev DB** — no setup. Tests should clean up after themselves, but a test that dies midway leaves rows in the data the user develops with.
PostgreSQL and the test database: in the same AskUserQuestion, ask whether every e2e run starts on a fresh copy of it (recommended; `SDLC_TESTDB_RESET="run"`,
see `${CLAUDE_SKILL_DIR}/../testdb/SKILL.md` step 5).
`plan` says an app must be set up by hand ⇒ say so in the first option ("I'll show you the commands").

## 3. Then
- **Test database** ⇒ follow `${CLAUDE_SKILL_DIR}/../testdb/SKILL.md` from step 3 (the user already said yes): `sdlc testdb create` makes the database and writes
  `SDLC_E2E_DB="dedicated"`, `SDLC_TESTDB_APPS` and `SDLC_E2E_NOTE` itself. Create it only through that command; never write SQL or run prisma against a database yourself.
- **Local dev DB** ⇒ `SDLC_E2E_DB="local"` in `ai-sdlc/sdlc.config.sh`.
Either way: one decision row (SD) in `ai-sdlc/project.md`. The user can switch later with `/ai-sdlc:testdb`.

## 4. Write the config
`SDLC_E2E="auto"`, `SDLC_E2E_MAP` (cross-app: `backend-file-regex|frontend-spec-folder`) and per app `APP_<id>_E2E`, `_E2E_RE`, `_E2E_URLS` or `_E2E_CHECK`.
`_E2E_ALL_RE` names the suite's shared setup (fixtures, helpers, global setup, runner config): a change there runs the whole suite. Playwright gets
its config file and the folder of its `globalSetup` by default — set it when the shared files live elsewhere; other runners have no default.
Start commands, so the agent can bring the servers up for e2e: per server app `APP_<id>_START` (its dev script, e.g. `npm run start:dev`, run in the app dir) and
`APP_<id>_START_URL` (the URL that answers once it is up — take it from `_E2E_URLS`), plus `SDLC_E2E_START="agent"`. Mobile apps: no start command (the emulator is the user's).
URLs: reuse the suite's own env names (e.g. `${E2E_BASE_URL:-http://localhost:3000} ${E2E_API_URL:-http://localhost:3001/api}`) so the check and the suite agree.

## 5. Verify
`bash ai-sdlc/bin/sdlc e2e plan <a changed path>` must list the right specs (a shared fixture file: "runs the whole suite"); `bash ai-sdlc/bin/sdlc e2e check` reports what is missing if servers/emulator are down.
Tell the user: with start commands set (below) the agent starts the servers itself at VERIFY (`sdlc e2e up`, logged; `sdlc e2e down` stops them); emulators/simulators
and anything without a start command they start themselves. Skipping e2e on a branch is their one-click yes to `sdlc e2e waive "<reason>"`.
