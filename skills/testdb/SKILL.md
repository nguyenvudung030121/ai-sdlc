---
name: testdb
description: Give end-to-end tests their own database — create it from the app's Prisma setup (migrated, seeded), point the e2e step at it, and tell the user how to start the server on it. For a project that ran e2e on the local dev DB until now; init follows the same steps for a new project.
disable-model-invocation: true
argument-hint: "[app]"
---

# AI-SDLC testdb — e2e on its own database

`bash ai-sdlc/bin/sdlc testdb` does the work. It reads the app's env file itself and prints URLs masked. Never read or print `.env*` files yourself,
never write SQL or run prisma against a database by hand.

1. **PLAN** — `bash ai-sdlc/bin/sdlc testdb plan` and show its lines. An app it cannot handle ("set it up by hand") ⇒ follow *By hand* below and stop.
   Already "set up" ⇒ go to step 5.
2. **ASK** — one AskUserQuestion, in the user's language: create the test database `<name>` on `<host>` for `<app>`? It is created and migrated from the
   project's migrations and seeded if there is a seed script; the dev database is not touched. Options: create it (recommended) · another name · keep using the dev DB.
   Keep ⇒ stop; nothing changes. (Init asks this question itself and then continues at step 3.) PostgreSQL: a second question in the same call —
   start every e2e run on a fresh copy of it? (recommended: what one run leaves cannot break the next; the server on it restarts each run, a few seconds).
3. **CREATE** — `bash ai-sdlc/bin/sdlc testdb create <app> [name]`; a fresh copy each run ⇒ also set `SDLC_TESTDB_RESET="run"` in `ai-sdlc/sdlc.config.sh`. It refuses a non-local host or a name equal to the dev DB — report that, don't work around it.
   It fails (database server down, a migration error) ⇒ show its lines, say what the user must fix, stop with NEEDS_HUMAN. "no seed script" ⇒ tell the user
   the e2e setup must create the data it needs.
4. **RECORD** — a decision row in `ai-sdlc/project.md` (`SD-n | <date> | e2e runs on the test database <name> (<app>/.env.e2e); the gate starts them for e2e with sdlc e2e up`)
   and the start command in `ai-sdlc/rules/<app>/testing.md`.
5. **TELL** the user how it runs from now on (`create` wrote `APP_<app>_START` and `SDLC_E2E_START=agent` unless they were set):
   - at VERIFY the gate starts `<app>` on the test DB by itself (`sdlc e2e up`, same port as dev) — only a dev server already holding that port must be stopped first
   - back to development: `sdlc e2e down`, then start the server as usual
   - `SDLC_TESTDB_RESET=run`: before each e2e run the gate stops that server, makes the test DB a fresh copy of its template `<name>_tpl` (`sdlc testdb reset`;
     built once by migrate + seed, then only migrated) and starts the server again. Something else still connected (a DB client, a server they started) ⇒ a WARN,
     e2e runs on the DB as it is. Specs still remove what they create: the specs of one run share the copy
   - a server `sdlc e2e up` started restarts by itself once the app's code changed (`APP_<app>_START_RELOADS=yes` for a watch-mode command it does not recognize)
   - test data piled up: `sdlc testdb refresh <app>` wipes, migrates and seeds the test DB again — you run it when they ask; they approve it in a prompt.
     PostgreSQL drops and creates it again (it also drops the template): stop the server on it first (`sdlc e2e down`).
     `create`/`refresh` record the DB's row count; `sdlc testdb rows <app>`, `testdb check` and the end of every e2e run WARN when it grew past
     max(3×, +5000) — a spec or a perf seed leaves data behind: find it before refreshing
6. **CHECK** — `bash ai-sdlc/bin/sdlc e2e up` then `bash ai-sdlc/bin/sdlc e2e check`; a port held by the dev server ⇒ ask the user to stop it and try again.
   "refused: … points at another database" (the dev URL changed since `create`) ⇒ `bash ai-sdlc/bin/sdlc testdb create <app>` rewrites the env file and keeps the data.

## By hand (no Prisma, or the URL is not a plain value in an env file)
Show the commands and run them once the user says yes in chat:
1. Create a database next to the dev one (same server), apply the migrations with the project's tool, seed it.
2. Put the database variable for it in `<app dir>/.env.e2e` (kept out of git: `.git/info/exclude`).
3. In `ai-sdlc/sdlc.config.sh`: `SDLC_E2E_DB="dedicated"`, `SDLC_TESTDB_APPS="<app>"`, `APP_<app>_START="<start command>"`, `APP_<app>_START_URL`,
   `SDLC_E2E_START="agent"`. `sdlc e2e up` then starts it through `sdlc testdb run`, which loads `<app dir>/.env.e2e` for any stack.

## Integration-test DB (`--int`)
Integration specs (G11) get their own database, apart from e2e: `bash ai-sdlc/bin/sdlc testdb create <app> --int` (`<dev db>_int`, `<app dir>/.env.int`,
`APP_<app>_INT_DB=testdb`; no e2e setting changes). No server: G11 runs the suite in-process on it, applying only pending migrations first
(`sdlc testdb migrate <app> --int`). By hand: `bash ai-sdlc/bin/sdlc testdb run <app> --int -- <test command>`. Record it as a decision row too.

Finish with `SDLC_RESULT: DONE testdb <name> | NEEDS_HUMAN <why>`.
