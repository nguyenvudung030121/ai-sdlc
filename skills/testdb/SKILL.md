---
name: testdb
description: Give end-to-end tests their own database — create it from the app's Prisma setup (migrated, seeded), point the e2e step at it, and tell the user how to start the server on it. For a project that ran e2e on the local dev DB until now; init follows the same steps for a new project.
disable-model-invocation: true
argument-hint: "[app]"
---

# AI-SDLC testdb — e2e on its own database

`bash ai-sdlc/bin/sdlc testdb` does the work. It reads the app's env file itself and prints URLs masked. Never read or print `.env*` files yourself,
never write SQL or run prisma against a database by hand, never start a server.

1. **PLAN** — `bash ai-sdlc/bin/sdlc testdb plan` and show its lines. An app it cannot handle ("set it up by hand") ⇒ follow *By hand* below and stop.
   Already "set up" ⇒ go to step 5.
2. **ASK** — one AskUserQuestion, in the user's language: create the test database `<name>` on `<host>` for `<app>`? It is created and migrated from the
   project's migrations and seeded if there is a seed script; the dev database is not touched. Options: create it (recommended) · another name · keep using the dev DB.
   Keep ⇒ stop; nothing changes. (Init asks this question itself and then continues at step 3.)
3. **CREATE** — `bash ai-sdlc/bin/sdlc testdb create <app> [name]`. It refuses a non-local host or a name equal to the dev DB — report that, don't work around it.
   It fails (database server down, a migration error) ⇒ show its lines, say what the user must fix, stop with NEEDS_HUMAN. "no seed script" ⇒ tell the user
   the e2e setup must create the data it needs.
4. **RECORD** — a decision row in `ai-sdlc/project.md` (`SD-n | <date> | e2e runs on the test database <name> (<app>/.env.e2e); servers for e2e start with sdlc testdb run`)
   and the start command in `ai-sdlc/rules/<app>/testing.md`.
5. **TELL** the user the commands they will use (the gate checks the first one before every e2e run):
   - e2e: stop the dev server, then `bash ai-sdlc/bin/sdlc testdb run <app> -- <start command>` — same port as dev, test database
   - back to development: stop it and start the server as usual
   - test data piled up: `! bash ai-sdlc/bin/sdlc testdb refresh <app>` — wipes, migrates and seeds the test database (only the user runs it)
6. **CHECK** — once the user says the server is up: `bash ai-sdlc/bin/sdlc e2e check`.

## By hand (no Prisma, or the URL is not a plain value in an env file)
Show the commands; the user runs them (`! <command>`):
1. Create a database next to the dev one (same server), apply the migrations with the project's tool, seed it.
2. Put the database variable for it in `<app dir>/.env.e2e` (kept out of git: `.git/info/exclude`).
3. Start the server with that file loaded: `bash ai-sdlc/bin/sdlc testdb run <app> -- <start command>` loads `<app dir>/.env.e2e` for any stack.
4. In `ai-sdlc/sdlc.config.sh`: `SDLC_E2E_DB="dedicated"`, `SDLC_TESTDB_APPS="<app>"`, `SDLC_E2E_NOTE="<how to start it>"`.

Finish with `SDLC_RESULT: DONE testdb <name> | NEEDS_HUMAN <why>`.
