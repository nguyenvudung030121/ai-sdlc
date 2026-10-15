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
Only when an app's e2e touches a backend/database. Options:
- **Local dev DB** — fastest, no setup. Tests should clean up after themselves, but a test that dies midway leaves rows in the data the user develops with.
- **Dedicated test DB** — a separate database (and usually a second backend instance or env file pointing at it). Safer, needs a one-time setup.
Record the answer: `SDLC_E2E_DB="local"|"dedicated"` in `ai-sdlc/sdlc.config.sh` and one decision row (SD) in `ai-sdlc/project.md`.

## 3. If "dedicated"
Work out with the user (read the project's DB/env setup first; never print `.env` files):
1. DB name and where it lives (same server as dev is fine), and the env file/variable the backend reads (e.g. `DATABASE_URL`).
2. The commands to create it, apply migrations and seed the minimum data the suite needs (a project/user the setup script looks up).
3. How to start the servers against it (e.g. a `.env.e2e`, or `DATABASE_URL=… npm run start:dev`).
Write 2-3 as `SDLC_E2E_NOTE="…"` in the config (printed whenever the environment is not ready) and put the commands in `ai-sdlc/rules/<app>/testing.md`.
**Do not create the database or run migrations yourself**: show the exact commands and let the user run them (`! <command>`). Hooks block
destructive database commands on purpose.

## 4. Write the config
`SDLC_E2E="auto"`, `SDLC_E2E_DB`, `SDLC_E2E_NOTE`, `SDLC_E2E_MAP` (cross-app: `backend-file-regex|frontend-spec-folder`) and per app `APP_<id>_E2E`, `_E2E_RE`, `_E2E_URLS` or `_E2E_CHECK`.
URLs: reuse the suite's own env names (e.g. `${E2E_BASE_URL:-http://localhost:3000} ${E2E_API_URL:-http://localhost:3001/api}`) so the check and the suite agree.

## 5. Verify
`bash ai-sdlc/bin/sdlc e2e plan <a changed path>` must list the right specs; `bash ai-sdlc/bin/sdlc e2e check` reports what is missing if servers/emulator are down.
Tell the user: e2e needs the servers/emulator running when a task reaches VERIFY — agents never start them. Only the user can waive e2e for a branch (`! bash ai-sdlc/bin/sdlc e2e waive "<reason>"`).
