# Step 4 — VERIFY

```bash
bash ai-sdlc/bin/sdlc gate --fast --quiet                     # optional while building: env, secrets, lint of the branch diff (seconds)
bash ai-sdlc/bin/sdlc gate --full --e2e --quiet               # VERIFY, once after the last edit — LIGHT: G5 picks whole suite or related tests itself
bash ai-sdlc/bin/sdlc gate --full --e2e --all-tests --quiet   # VERIFY at FULL level: every touched app's whole suite
```

| Gate | Checks |
|---|---|
| G0 ENV | dependencies installed, generated code fresh (packs: node, prisma, flutter, android, ios). **Red ⇒ the gate stops there** (errors measured on a broken environment are not the code's). Fix the environment, re-run. |
| G1 TESTS | in the lines the branch adds to test files: a focused test (`.only`, `fit`, `fdescribe`) ⇒ FAIL (it silently drops every other test); a skip put on a declared test (`it.skip('…'`, `xit`, `skip: true`, `@Disabled`, `XCTSkip`) ⇒ WARN for the reviewer — a known bug stays as `test.failing` with its id. The trace tag only with `SDLC_TRACE_TAG=warn` / `fail` (off by default: git log already names the change behind a test) |
| G2 SECRET | no keys/tokens/.env in the diff (markdown included) |
| G3 LINT | no lint error added: each changed file vs its merge-base version (old errors WARN; a file new to the branch must be clean) |
| G4 TYPECHECK | error count ≤ baseline; above it, only errors not at the merge base fail (old ones WARN with their owner) |
| G5 TEST | no failing test added: tests that fail are run again on the merge base — failing there too ⇒ WARN naming the owner, otherwise FAIL. Scope, decided by the gate: the app's **whole suite** while it fits `SDLC_SUITE_BUDGET` (seconds, default 300 — the gate times every whole run; never timed ⇒ whole once), with `--all-tests`, when a `TEST_ALL_RE` file changes, a source file is deleted, or a confirmed spec covers the change; otherwise the **tests related to the change** (`APP_<id>_TEST_SCOPED`). The G5 line says which and why. Whole suites also keep the passed-test floor. **Proof** (`--full`, jest/vitest, flutter with `.dart_tool` in `BASE_LINKS`): the branch's new and changed unit-test files that add a test or an assertion run against the merge-base code — a file whose tests all pass there too ⇒ WARN (they cannot fail for this change: expected for a refactor or a test-only change — say so; for a fix or a feature the test misses the change). `APP_<id>_TEST_PROOF=off` skips it |
| G6 BRANCH | no code changes on protected branches |
| G7 DATA-STATE | touching an UNKNOWN area ⇒ warn to audit |
| G8 MIGRATION | schema change ships a new migration; committed migrations untouched; WARN: a new foreign key no index starts with ⇒ add the `@@index`, or say why not · a new table the approved `db-design.md` does not name ⇒ `references/db-design.md` |
| G9 RULES/SPECS | golden files and spec `paths:` still exist (warn) |
| G10 E2E | applicable e2e (web/mobile) passed on the current code; with `--e2e` it runs them after every other gate is green. Not applicable when, for that app, only unit-test files changed (the app under test is the base's); a change to shared e2e setup (`APP_<id>_E2E_ALL_RE`, Playwright: its config and globalSetup folder) runs the whole suite. Failing spec files run once more alone: one that then passes WARNs (`FLAKY`, never PASS), one that fails again FAILs |
| G11 INTEGRATION | apps with `APP_<id>_INT`: a boundary file (`INT_REQUIRED_RE`) changed without an integration spec ⇒ WARN, the reviewer decides (`--prepush`, `--full`). At `--full` the whole integration suite runs on the app's integration DB (pending migrations applied first, never wiped); failures are judged against the merge base like G5. DB missing ⇒ FAIL with the create command |
| G12 TEST SPEED | `--full`, after G5 is green for the app: the unit-test files the branch adds or changes run once more, one file at a time, with a duration report (by default vitest/jest JSON, Flutter's JSON event stream, Gradle's JUnit XML for the `TEST` task with one `--tests` per changed class; `src/androidTest` never; other runners: `APP_<id>_TEST_TIMED` + `APP_<id>_TEST_TIMED_FORMAT` jest-json / flutter-json / junit-xml). Average per test above `APP_<id>_TEST_SLOW_MS` (default 300 ms, `off` disables) ⇒ WARN; a file new on the branch above twice that ⇒ FAIL. Local serial numbers — CI is usually several times slower. Identical code ⇒ the remembered result |

- **Run it once, after the last edit.** The gate remembers a green run for the identical code, config and baseline (`cached`): the gatekeeper's call and any later call cost nothing,
  and touching a file without changing it is free. Changed code ⇒ measured again; a failed run is never remembered. `--no-cache` forces a fresh measurement (after changing dependencies).
  A pass with related tests does not stand in for `--all-tests`; a whole-suite pass serves both.
- **Red ⇒ fix and re-run before GATEKEEP.** A red run is not remembered, so a gatekeeper spawned on it measures everything again.
- `G5 (<app> · related tests — whole suite Ns > budget)` ran only the tests related to the changed files (a slow suite). If the change can reach code that does not import
  them (DI wiring, config, global test setup, shared fixtures), run `--all-tests` once, or say in the hand-off why it is not needed.
- The budget only decides what the gate picks by itself — it is **not a limit**. When this change needs the whole suite, run it with `--all-tests` however long it
  takes, and log why (`sdlc log agent "--all-tests" "<why>"`). A run longer than a few minutes: the Bash tool's maximum timeout (600000) or the background.
- Done means `bash ai-sdlc/bin/sdlc ready` says yes: a green `gate --full` and a review on exactly this code. It reads state and runs nothing.
- **e2e** (`sdlc e2e status|check|run`): runs automatically with `--e2e` and only when everything else is green (it writes to the e2e database).
  It can take minutes — use the Bash tool's maximum timeout (600000) or run it in the background and wait for it.
  States: `PASS` ok · `STALE` code changed after the last pass ⇒ re-run · `FAIL` read `/tmp/sdlc-e2e-<app>.log` (long ⇒ `ai-sdlc:scout` digest of the failing specs), fix, re-run ·
  `NOTREADY` servers/emulator/simulator down ⇒ with `SDLC_E2E_START=agent` the gate already ran `sdlc e2e up` (it starts each app's `APP_<id>_START`, test-DB apps on the
  test DB, and logs it); still NOTREADY, or no start command ⇒ tell the user what to start (or stop: a dev server holding a test-DB app's port) and offer the waiver ·
  `NOSPEC` nothing covers the change (warn) · `WAIVED` the user said yes to `sdlc e2e waive "<why>"` (the hook asks them; it is logged). Never waive without that yes ·
  `FLAKY` a spec failed in the full run and passed alone (warn): it shares data or depends on order — fix it if this change wrote it, else a follow-up naming it ·
  `KNOWNRED` every test that failed is one the user recorded as red on the base branch too (warn, names the reason and who last changed the spec).
  A FAIL in tests this change cannot have caused: check that they fail on the base code as well (the user knows, or the same failure on an untouched area), then
  offer `sdlc e2e known-red "<why>"` — the user's one click, kept for every branch until those tests pass again (any other failing test still fails) — instead of
  a waiver per branch. Keep `waive` for an environment problem on this branch.
  A FAIL on code that cannot have caused it (unit tests only, docs) usually means shared test data: `sdlc testdb rows <app>` shows whether the test DB grew.
- Servers started by `sdlc e2e up` keep running for the next VERIFY; say so in the hand-off (`sdlc e2e down` stops them). One whose app code changed since
  is restarted by `e2e run` (unless it reloads by itself). With `SDLC_TESTDB_RESET=run` every run starts on a fresh copy of the test DB; a WARN "the test DB was not
  reset" names what still holds it (a DB client, a server the user started) — tell the user.
- A gate/e2e/test log that is long (> ~100 lines): ask `ai-sdlc:scout` for a digest of the failing parts instead of reading it all yourself.
- Read every WARN and say why it is acceptable.
- Better than baseline ⇒ `--update-baseline` locks the improvement in (it can only tighten). Never edit baseline.env by hand. A key it lacks (G4 "no baseline"):
  `bash ai-sdlc/bin/sdlc baseline init`. Accepting old debt the gate cannot judge: offer `gate --full --all-tests --reset-baseline` (or `baseline init --accept`
  for a missing key) — the user approves it in the prompt.
- Exit 2 (blind gate) is red: nothing was measured — wrong base branch or empty diff.
- Before treating any error as a code bug, check whether G0 explains it.
