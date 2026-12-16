#!/usr/bin/env bash
# Deterministic checks for gate/testdb.sh on a throw-away repo: a fake npx records what prisma would be asked to do (no database needed).
set -uo pipefail
CORE="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$T"' EXIT
rc=0
check() { # <name> <expected exit> <grep pattern> <actual exit> <output>
  if [ "$4" = "$2" ] && printf '%s\n' "$5" | grep -qE -- "$3"; then echo "PASS  $1"
  else echo "FAIL  $1 (exit $4, want $2; want /$3/)"; printf '%s\n' "$5" | sed 's/^/      /'; rc=1; fi
}
not_in() { if printf '%s\n' "$3" | grep -qF -- "$2"; then echo "FAIL  $1"; rc=1; else echo "PASS  $1"; fi; }
same() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1"; diff <(printf '%s\n' "$3") <(printf '%s\n' "$2") | sed 's/^/      /'; rc=1; fi; }   # <name> <actual> <expected>
starts() { bash "$CORE/bin/sdlc" log 2>&1 | grep -c 'started the servers for e2e'; }

mkdir -p "$T/bin" && cat > "$T/bin/npx" <<'EOF2'
#!/usr/bin/env bash
printf '%s | %s | direct=%s\n' "$*" "${DATABASE_URL:-}" "${DIRECT_URL:-}" >> "$NPX_LOG"
db="${DATABASE_URL##*/}"; db="${db%%\?*}"   # migrate deploy creates the database it targets — in the fake postgres of the reset checks
case "$*" in *"migrate deploy"*) [ -n "${PGDIR:-}" ] && [ ! -f "$PGDIR/$db" ] && echo 0 > "$PGDIR/$db"; echo "All migrations have been successfully applied." ;; *"db seed"*) echo "seeded" ;;
  *"migrate status"*) [ -f "${PENDING:-/nonexistent}" ] && { printf 'Following migration have not yet been applied:\n2_add\n'; exit 1; }; echo "Database schema is up to date!" ;; esac
EOF2
chmod +x "$T/bin/npx"; export PATH="$T/bin:$PATH" NPX_LOG="$T/npx.log"

R="$T/p"; mkdir -p "$R/backend/prisma/migrations/1_init" "$R/ai-sdlc" && cd "$R" && git init -q -b dev . && git config user.email t@t && git config user.name t
cat > ai-sdlc/sdlc.config.sh <<'EOF2'
SDLC_APPS="backend web"
SDLC_BASE_BRANCH=dev
SDLC_E2E="auto"
SDLC_E2E_DB="local"
APP_backend_DIR=backend
APP_backend_PACKS="node prisma"
APP_web_DIR=web
APP_web_E2E='true'
APP_web_E2E_AFFECTS='.'
EOF2
printf 'datasource db {\n  provider = "postgresql"\n  url      = env("DATABASE_URL")\n}\n' > backend/prisma/schema.prisma
echo "-- init" > backend/prisma/migrations/1_init/migration.sql
printf '{ "name": "b", "scripts": { "start:dev": "nest start --watch" }, "prisma": { "seed": "ts-node seed.ts" } }\n' > backend/package.json
printf 'DATABASE_URL="postgresql://app:s3cr%%40t@localhost:5432/shop?schema=public"\n' > backend/.env
printf 'ai-sdlc/\nbackend/.env\n' > .gitignore
mkdir -p web && echo "x" > web/a.ts && git add -A && git commit -qm base

out="$(bash "$CORE/gate/testdb.sh" plan 2>&1)"; ec=$?
check "plan names the dev and test DB" 0 'test DB:  postgresql://\*\*\*@localhost:5432/shop_e2e — not created' "$ec" "$out"
not_in "plan never prints the password" 's3cr' "$out"

out="$(APP_backend_TESTDB_NAME=shop bash "$CORE/gate/testdb.sh" create backend 2>&1)"; ec=$?
check "create refuses a test DB named like the dev DB" 1 'refused: the test DB would be the dev DB' "$ec" "$out"
printf 'DATABASE_URL="postgresql://app:s3cr%%40t@db.prod.example.com:5432/shop"\n' > backend/.env
out="$(bash "$CORE/gate/testdb.sh" create backend 2>&1)"; ec=$?
check "create refuses a non-local host" 1 "refused: the database host 'db.prod.example.com' is not local" "$ec" "$out"
[ -f backend/.env.e2e ] || [ -s "$NPX_LOG" ] && { echo "FAIL  a refused create touched something"; rc=1; } || echo "PASS  a refused create runs nothing"
printf 'DATABASE_URL="postgresql://app:s3cr%%40t@localhost:5432/shop?schema=public"\n' > backend/.env

out="$(bash "$CORE/gate/testdb.sh" create backend 2>&1)"; ec=$?
check "create migrates and seeds the test DB" 0 'seeded \(prisma db seed\)' "$ec" "$out"
not_in "create never prints the password" 's3cr' "$out"
check "prisma migrate deploy ran against the test URL" 0 'migrate deploy --schema prisma/schema.prisma \| postgresql://app:s3cr%40t@localhost:5432/shop_e2e\?schema=public' 0 "$(cat "$NPX_LOG")"
check "the test env file is private" 0 '^-rw-------' 0 "$(ls -l backend/.env.e2e)"
check "the test env file is kept out of git" 0 'backend/.env.e2e' 0 "$(git check-ignore -v backend/.env.e2e)"
check "create points e2e at the test DB" 0 '^SDLC_TESTDB_APPS="backend"$' 0 "$(cat ai-sdlc/sdlc.config.sh)"
check "create sets SDLC_E2E_DB=dedicated (replacing local)" 0 '^SDLC_E2E_DB="dedicated"$' 0 "$(grep SDLC_E2E_DB ai-sdlc/sdlc.config.sh)"
check "the e2e note says how to start the server" 0 'testdb run backend -- npm run start:dev' 0 "$(grep SDLC_E2E_NOTE ai-sdlc/sdlc.config.sh)"

# --int: the integration-test DB — its own name and env file, and no e2e settings (its tests run in-process, no server).
out="$(bash "$CORE/gate/testdb.sh" plan --int 2>&1)"; ec=$?
check "plan --int names the integration DB and its create command" 0 'shop_int — not created yet ⇒ bash ai-sdlc/bin/sdlc testdb create backend --int$' "$ec" "$out"
cp ai-sdlc/sdlc.config.sh "$T/cfg-before-int"; : > "$NPX_LOG"
out="$(bash "$CORE/gate/testdb.sh" create backend --int 2>&1)"; ec=$?
check "create --int makes <dev db>_int" 0 'integration test DB postgresql://\*\*\*@localhost:5432/shop_int' "$ec" "$out"
not_in "create --int never prints the password" 's3cr' "$out"
check "create --int migrates the integration DB" 0 'migrate deploy .*\| postgresql://app:s3cr%40t@localhost:5432/shop_int\?schema=public' 0 "$(cat "$NPX_LOG")"
check "create --int writes .env.int" 0 "^DATABASE_URL='postgresql://app:s3cr%40t@localhost:5432/shop_int\?schema=public'$" 0 "$(cat backend/.env.int)"
check "the integration env file is private" 0 '^-rw-------' 0 "$(ls -l backend/.env.int)"
check "the integration env file is kept out of git" 0 'backend/.env.int' 0 "$(git check-ignore -v backend/.env.int)"
check "create --int sets APP_<id>_INT_DB" 0 '^APP_backend_INT_DB="testdb"$' 0 "$(cat ai-sdlc/sdlc.config.sh)"
if [ "$(grep -v '^APP_backend_INT_DB=' ai-sdlc/sdlc.config.sh)" = "$(cat "$T/cfg-before-int")" ]; then echo "PASS  create --int leaves the e2e settings alone"
else echo "FAIL  create --int changed other settings"; diff "$T/cfg-before-int" ai-sdlc/sdlc.config.sh | sed 's/^/      /'; rc=1; fi
check "the e2e env file still points at the e2e DB" 0 'shop_e2e' 0 "$(cat backend/.env.e2e)"
echo "APP_backend_INT='npx jest --config test/jest-int.json {tests}'" >> ai-sdlc/sdlc.config.sh
out="$(bash "$CORE/gate/testdb.sh" plan 2>&1)"; ec=$?
check "plan lists the integration DB of an app with integration tests" 0 'integration test DB: postgresql://\*\*\*@localhost:5432/shop_int — set up \(backend/.env.int\)' "$ec" "$out"
mkdir -p "$T/elsewhere"
out="$(bash "$CORE/gate/testdb.sh" run backend --int --dir "$T/elsewhere" -- bash -c 'printf "%s|%s" "$DATABASE_URL" "$(pwd -P)"' 2>&1)"; ec=$?
check "run --int gives the command the integration DB" 0 'localhost:5432/shop_int' "$ec" "$out"
check "run --dir runs the command in that folder" 0 "\|$(cd "$T/elsewhere" && pwd -P)\$" "$ec" "$out"
[ -f ai-sdlc/.state/testdb-run.backend ] && { echo "FAIL  run --int was recorded as an e2e server"; rc=1; } || echo "PASS  run --int is not recorded as an e2e server"
: > "$NPX_LOG"
out="$(bash "$CORE/gate/testdb.sh" migrate backend --int 2>&1)"; ec=$?
check "migrate --int with nothing pending applies nothing" 0 'integration test DB — up to date, nothing applied' "$ec" "$out"
if grep -q 'migrate deploy' "$NPX_LOG"; then echo "FAIL  migrate deployed with nothing pending"; rc=1; else echo "PASS  migrate only reads the state when nothing is pending"; fi
touch "$T/pending"; export PENDING="$T/pending"
out="$(bash "$CORE/gate/testdb.sh" migrate backend --int 2>&1)"; ec=$?
check "migrate --int applies pending migrations" 0 'integration test DB — pending migrations applied' "$ec" "$out"
check "migrate --int deploys to the integration DB only" 0 'migrate deploy .*\| postgresql://app:s3cr%40t@localhost:5432/shop_int' 0 "$(cat "$NPX_LOG")"
not_in "migrate never resets" 'migrate reset' "$(cat "$NPX_LOG")"
out="$(bash "$CORE/gate/testdb.sh" migrate backend 2>&1)"; ec=$?
check "migrate without --int is the e2e DB" 0 '^backend: test DB — pending migrations applied' "$ec" "$out"
unset PENDING
cp backend/.env.int "$T/env-int"; printf "DATABASE_URL='postgresql://app:x@localhost:5432/other'\n" > backend/.env.int
out="$(bash "$CORE/gate/testdb.sh" migrate backend --int 2>&1)"; ec=$?
check "migrate refuses an env file that points at another database" 1 'refused: backend/.env.int points at another database' "$ec" "$out"
check "the refusal says how to fix a stale env file" 1 'backend/.env.int was written for another URL than the one DATABASE_URL in backend/.env gives now ⇒ bash ai-sdlc/bin/sdlc testdb create backend --int rewrites it \(keeps the data; then testdb refresh backend --int if a clean DB is wanted\)' "$ec" "$out"
cp "$T/env-int" backend/.env.int
out="$(APP_backend_INT_TESTDB_NAME=shop_x bash "$CORE/gate/testdb.sh" migrate backend --int 2>&1)"; ec=$?
check "migrate refuses when the configured name and the env file disagree" 1 'refused: backend/.env.int points at another database' "$ec" "$out"
mv backend/.env.int "$T/env-int"
out="$(bash "$CORE/gate/testdb.sh" migrate backend --int 2>&1)"; ec=$?
check "migrate without an integration DB says how to create it" 3 'testdb create backend --int' "$ec" "$out"
mv "$T/env-int" backend/.env.int

# G11 with INT_DB=testdb: the suite runs on the integration DB in the working tree, and failing specs again in the merge-base worktree (in a copy of this repo).
cp -R "$R" "$T/p2" && cd "$T/p2" || exit 1
mkdir -p backend/src && export INT_LOG="$T/int.log" && : > "$INT_LOG"
cat > backend/fakeint.sh <<'EOF2'
printf 'db=%s pwd=%s\n' "$DATABASE_URL" "$(pwd -P)" >> "$INT_LOG"
if [ -f failing-int.txt ]; then printf 'FAIL src/a.int-spec.ts\n  ● a › outsider is refused\n\nTest Suites: 1 failed, 1 total\nTests:       1 failed, 1 passed, 2 total\n'; exit 1; fi
printf 'PASS src/a.int-spec.ts\nTest Suites: 1 passed, 1 total\nTests:       2 passed, 2 total\n'
EOF2
echo "// @x" > backend/src/a.int-spec.ts; echo "known bug" > backend/failing-int.txt
printf "APP_backend_INT='bash fakeint.sh {tests}'\nAPP_backend_INT_RE='\\\\.int-spec\\\\.ts\$'\nAPP_backend_TEST_PARSER=jest\nSDLC_E2E=off\n" >> ai-sdlc/sdlc.config.sh
# G0 green (installed packages, a fresh Prisma client): since 0.22 a red G0 stops the gate before G11
mkdir -p backend/node_modules/.prisma/client && touch backend/node_modules/.prisma/client/index.d.ts && printf 'node_modules/\n' >> .gitignore
git add -A && git commit -qm "integration suite" && git checkout -qb feat/int-db && echo "export const b = 1" > backend/src/b.ts
out="$(bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
check "G11 runs the suite on the integration DB in the working tree" 0 "^db=postgresql://app:s3cr%40t@localhost:5432/shop_int\?schema=public pwd=$(cd backend && pwd -P)\$" 0 "$(cat "$INT_LOG")"
check "G11 runs a failing spec again in the merge-base worktree, on the integration DB" 0 '^db=postgresql://.*/shop_int.* pwd=.*/base/backend$' 0 "$(cat "$INT_LOG")"
check "G11 a failure the base has too is a WARN" 0 'G11 \(backend\): 1 failing integration test\(s\), none added' "$ec" "$out"
not_in "G11 never prints the password" 's3cr' "$out"
git rm -q backend/failing-int.txt
out="$(bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
check "G11 a green suite on the integration DB" 0 'G11 \(backend\): integration tests pass \(2 passed\)' 0 "$out"
mv backend/.env.int "$T/env-int2"
out="$(bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
check "G11 without the integration DB FAILs with the create command" 1 'G11 \(backend\): integration test DB not ready — .*testdb create backend --int' "$ec" "$out"
cd "$R"

git checkout -qb feat/x && echo "y" >> web/a.ts
out="$(bash "$CORE/bin/sdlc" e2e check 2>&1)"; ec=$?
check "e2e is not ready until the backend runs on the test DB" 3 'backend: not running on the test DB' "$ec" "$out"
# A one-off command on the test DB (a script, a query) is no server: it is never recorded as one.
out="$(bash "$CORE/gate/testdb.sh" run backend -- bash -c 'printf "%s" "$DATABASE_URL"' 2>&1)"; ec=$?
check "run gives the command the test DB" 0 'localhost:5432/shop_e2e' "$ec" "$out"
[ -f ai-sdlc/.state/testdb-run.backend ] && { echo "FAIL  a one-off run was recorded as the e2e server"; rc=1; } || echo "PASS  a one-off run is not recorded as the e2e server"
out="$(bash "$CORE/gate/testdb.sh" check --ready backend 2>&1)"; ec=$?
check "check: a one-off run that ended is no server on the test DB" 3 'backend: not running on the test DB .*\(another start command: run backend --server -- <it>\)' "$ec" "$out"
# The documented manual flow: the app's start command (here a stand-in npm) is recorded as the server.
mkdir -p "$T/npmbin" && cat > "$T/npmbin/npm" <<'EOF2'
#!/usr/bin/env bash
printf '%s|%s' "$*" "$DATABASE_URL" > "$SEEN"; exec sleep 30
EOF2
chmod +x "$T/npmbin/npm"
SEEN="$T/seen" PATH="$T/npmbin:$PATH" bash "$CORE/gate/testdb.sh" run backend -- npm run start:dev >/dev/null 2>&1 & npid=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ -s "$T/seen" ] && break; sleep 0.5; done
check "run gives the start command the test DB" 0 '^run start:dev\|.*localhost:5432/shop_e2e' 0 "$(cat "$T/seen" 2>/dev/null)"
out="$(bash "$CORE/gate/testdb.sh" check backend 2>&1)"; ec=$?
check "run records the app's start command as the server on the test DB" 0 '^backend: running on the test DB \(pid [0-9]+\)$' "$ec" "$out"
spid="$(cut -d'|' -f1 ai-sdlc/.state/testdb-run.backend)"
out="$(bash "$CORE/gate/testdb.sh" run backend -- node -e 'process.exit(0)' 2>&1)"; ec=$?
check "a one-off run while the server runs leaves its record alone" 0 "^$spid\\|" 0 "$(cat ai-sdlc/.state/testdb-run.backend)"
out="$(bash "$CORE/gate/testdb.sh" check --ready backend 2>&1)"; ec=$?
check "check --ready: the server still runs after a one-off run ended" 0 "^backend: running on the test DB \\(pid $spid\\)\$" "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" e2e check 2>&1)"; ec=$?
check "e2e is ready while the backend runs on the test DB" 0 'ready \(web\)' "$ec" "$out"
kill "$spid" 2>/dev/null; wait "$npid" 2>/dev/null
out="$(bash "$CORE/gate/testdb.sh" check 2>&1)"; ec=$?
check "check fails once that server stopped" 3 'not running on the test DB' "$ec" "$out"
# Another start command: --server records it.
bash "$CORE/gate/testdb.sh" run backend --server -- bash -c 'exec sleep 30' >/dev/null 2>&1 & npid=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do bash "$CORE/gate/testdb.sh" check --ready backend >/dev/null 2>&1 && break; sleep 0.5; done
out="$(bash "$CORE/gate/testdb.sh" check --ready backend 2>&1)"; ec=$?
check "run --server records any command as the server" 0 '^backend: running on the test DB \(pid [0-9]+\)$' "$ec" "$out"
kill "$(cut -d'|' -f1 ai-sdlc/.state/testdb-run.backend)" 2>/dev/null; wait "$npid" 2>/dev/null

# e2e up/down: the agent starts the dev servers itself (SDLC_E2E_START=agent); a test-DB app goes through `testdb run`.
check "create records the start command" 0 '^APP_backend_START="npm run start:dev"$' 0 "$(cat ai-sdlc/sdlc.config.sh)"
check "create lets the agent start servers for e2e" 0 '^SDLC_E2E_START="agent"$' 0 "$(cat ai-sdlc/sdlc.config.sh)"
PB=18732; PW=18731
# Stand-in dev server. Not `python3 -m http.server`: its HTTPServer looks up the host name between bind and listen, which hung on macOS CI
# for servers started by `e2e up` (bound, never accepting); real dev servers (nest, vite, next) do no such lookup.
cat > "$T/srv.py" <<'PY'
import http.server, socketserver, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b"ok")
    def log_message(self, *a):
        pass
socketserver.TCPServer.allow_reuse_address = True
socketserver.TCPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
cat >> ai-sdlc/sdlc.config.sh <<EOF2
APP_backend_START='python3 $T/srv.py $PB'
APP_backend_START_URL='http://127.0.0.1:$PB'
APP_web_START='python3 $T/srv.py $PW'
APP_web_START_URL='http://127.0.0.1:$PW'
APP_web_E2E_URLS='http://127.0.0.1:$PW http://127.0.0.1:$PB'
SDLC_E2E_START_TIMEOUT=20
EOF2
trap 'bash "$CORE/bin/sdlc" e2e down >/dev/null 2>&1; kill $(jobs -p) 2>/dev/null; rm -rf "$T"' EXIT
out="$(bash "$CORE/bin/sdlc" e2e up 2>&1)"; ec=$?
check "e2e up starts the backend on the test DB" 0 'backend: starting \(.*, test DB\)' "$ec" "$out"
if [ "$ec" != 0 ]; then   # diagnostics for CI: what runs, and what a plain probe sees
  ps -o pid,pgid,stat,command -p "$(cut -d'|' -f1 ai-sdlc/.state/e2e-up.web 2>/dev/null)" 2>&1 | sed 's/^/      ps: /'
  curl -sv -m 5 -o /dev/null "http://127.0.0.1:$PW" 2>&1 | tail -6 | sed 's/^/      curl: /'
fi
check "e2e up waits until the servers answer" 0 'web: up \(http://127.0.0.1:18731\)' "$ec" "$out"
out="$(bash "$CORE/gate/testdb.sh" check backend 2>&1)"; ec=$?
check "the backend started by e2e up runs on the test DB" 0 '^backend: running on the test DB \(pid [0-9]+\)$' "$ec" "$out"
# A one-off command (seen in a project: a node script inspecting the test DB) while e2e up's server runs: G10 must still see that server.
bash "$CORE/gate/testdb.sh" run backend -- node -e 'process.exit(0)' >/dev/null 2>&1
out="$(bash "$CORE/bin/sdlc" e2e check 2>&1)"; ec=$?
check "e2e is still ready after a one-off run next to e2e up's server" 0 'ready \(web\)' "$ec" "$out"
not_in "e2e check names no backend problem after that one-off run" 'backend: not running' "$out"
# A record a one-off run left on a dead pid (core 0.19.0): e2e up's own record of its test-DB server still counts.
bash -c 'exit 0' & dpid=$!; wait "$dpid"
printf '%s|%s\n' "$dpid" "$(date +%s)" > ai-sdlc/.state/testdb-run.backend
out="$(bash "$CORE/gate/testdb.sh" check --ready backend 2>&1)"; ec=$?
check "check: a dead record, but e2e up's server runs on the test DB" 0 '^backend: running on the test DB \(pid [0-9]+, started by sdlc e2e up\)$' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" e2e check 2>&1)"; ec=$?
check "e2e is ready with a dead record next to e2e up's server" 0 'ready \(web\)' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" e2e up 2>&1)"; ec=$?
check "e2e up again starts nothing twice" 0 'web: running \(started by sdlc e2e up' "$ec" "$out"
check "the agent's start is in the decision log" 0 'agent .*started the servers for e2e: backend web' 0 "$(bash "$CORE/bin/sdlc" log 2>&1)"
# A server e2e up started serves the code it started with: once the app's code changed, up restarts it — not for its test files or docs,
# not for a server that reloads by itself (watch mode). A restart is not logged as a new start.
n0="$(starts)"
echo "export const s = 1" > backend/server.ts
out="$(bash "$CORE/bin/sdlc" e2e up 2>&1)"; ec=$?
check "e2e up restarts a server whose code changed since it started" 0 'backend: its code changed since sdlc e2e up started it \(pid [0-9]+\) — restarting it' "$ec" "$out"
check "e2e up waits for the restarted server" 0 'backend: up \(http://127.0.0.1:18732\)' "$ec" "$out"
check "e2e up leaves a server whose code is the same" 0 'web: running \(started by sdlc e2e up' "$ec" "$out"
check "the restarted backend runs on the test DB" 0 '^backend: running on the test DB \(pid [0-9]+' 0 "$(bash "$CORE/gate/testdb.sh" check --ready backend 2>&1)"
out="$(bash "$CORE/bin/sdlc" e2e up 2>&1)"; ec=$?
check "e2e up then leaves the restarted server alone" 0 'backend: running \(started by sdlc e2e up' "$ec" "$out"
printf "APP_backend_TEST_RE='\\\\.spec\\\\.ts\$'\n" >> ai-sdlc/sdlc.config.sh; echo "it('x')" > backend/server.spec.ts; echo "# notes" > backend/NOTES.md
out="$(bash "$CORE/bin/sdlc" e2e up 2>&1)"; ec=$?
check "a changed test file or doc restarts nothing" 0 'backend: running \(started by sdlc e2e up' "$ec" "$out"
rm -f backend/server.spec.ts backend/NOTES.md   # an untagged test file would turn G1 red in the gate runs below
cp ai-sdlc/sdlc.config.sh "$T/cfg-start"
printf "APP_backend_START='npm run start:dev'\n" >> ai-sdlc/sdlc.config.sh; echo "export const s = 2" > backend/server.ts
out="$(bash "$CORE/bin/sdlc" e2e up 2>&1)"; ec=$?
check "a server in watch mode (its npm script runs nest start --watch) is not restarted" 0 'backend: running \(started by sdlc e2e up' "$ec" "$out"
cat "$T/cfg-start" > ai-sdlc/sdlc.config.sh; echo "APP_web_START_RELOADS=yes" >> ai-sdlc/sdlc.config.sh; echo "y2" >> web/a.ts
out="$(bash "$CORE/bin/sdlc" e2e up 2>&1)"; ec=$?
check "APP_<id>_START_RELOADS=yes: never restarted" 0 'web: running \(started by sdlc e2e up' "$ec" "$out"
check "back to a start command without watch mode, its changed code restarts it" 0 'backend: its code changed since sdlc e2e up started it' "$ec" "$out"
printf '%s|%s\n' "$(cut -d'|' -f1 ai-sdlc/.state/e2e-up.backend)" "$(date +%s)" > ai-sdlc/.state/e2e-up.backend
out="$(bash "$CORE/bin/sdlc" e2e up 2>&1)"; ec=$?
check "a record from an older sdlc (no code in it) is restarted once" 0 'backend: started by an older sdlc that did not record its code \(pid [0-9]+\) — restarting it' "$ec" "$out"
echo "export const s = 3" > backend/server.ts
out="$(bash "$CORE/bin/sdlc" e2e run 2>&1)"; ec=$?
check "e2e run restarts a server that serves old code before the specs" 0 'backend: its code changed since sdlc e2e up started it' "$ec" "$out"
check "...then runs them" 0 'web: e2e PASS' "$ec" "$out"
check "restarts are not logged as new starts" 0 "^$n0\$" 0 "$(starts)"
out="$(bash "$CORE/bin/sdlc" e2e down 2>&1)"; ec=$?
check "e2e down stops what up started" 0 'backend: stopped.*' "$ec" "$out"
sleep 1; curl -s -m 2 "http://127.0.0.1:$PW" >/dev/null 2>&1 && { echo "FAIL  web still answers after e2e down"; rc=1; } || echo "PASS  nothing answers after e2e down"
out="$(bash "$CORE/gate/testdb.sh" check --ready backend 2>&1)"; ec=$?
check "check: a dead record and no server up is not running" 3 '^backend: not running on the test DB' "$ec" "$out"
# A live process in e2e up's record that was not started through `testdb run` (no test DB) does not count.
sleep 30 & lpid=$!
printf '%s|%s\n' "$lpid" "$(date +%s)" > ai-sdlc/.state/e2e-up.backend; echo "listening on 18732" > ai-sdlc/.state/e2e-up-backend.log
out="$(bash "$CORE/gate/testdb.sh" check --ready backend 2>&1)"; ec=$?
check "check: e2e up's server that is not on the test DB does not count" 3 '^backend: not running on the test DB' "$ec" "$out"
kill "$lpid" 2>/dev/null; wait "$lpid" 2>/dev/null; rm -f ai-sdlc/.state/e2e-up.backend ai-sdlc/.state/e2e-up-backend.log
# A dev server (not on the test DB) holding the backend port: up says so instead of starting a second one.
(cd backend && exec python3 "$T/srv.py" $PB >/dev/null 2>&1) & devpid=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do curl -s -m 2 -o /dev/null "http://127.0.0.1:$PB" && break; sleep 0.5; done   # python starts slowly on macOS
out="$(bash "$CORE/bin/sdlc" e2e up 2>&1)"; ec=$?
check "e2e up names a dev server that holds the test-DB app's port" 3 'does not run on the test DB — the dev backend server holds the port' "$ec" "$out"
kill $devpid 2>/dev/null; bash "$CORE/bin/sdlc" e2e down >/dev/null 2>&1; sleep 1
# A stale test env file: e2e up shows the whole refusal, with how to fix it — not only its last line.
cp backend/.env.e2e "$T/env-e2e"; printf "DATABASE_URL='postgresql://app:x@localhost:5432/other'\n" > backend/.env.e2e
out="$(bash "$CORE/bin/sdlc" e2e up 2>&1)"; ec=$?
check "e2e up shows why the test DB was not migrated" 0 'backend: test DB migrations not applied:' "$ec" "$out"
check "e2e up shows how to fix a stale test env file" 0 'backend/.env.e2e was written for another URL .* testdb create backend rewrites it' "$ec" "$out"
bash "$CORE/bin/sdlc" e2e down >/dev/null 2>&1; sleep 1; cp "$T/env-e2e" backend/.env.e2e

# Leak detection: the rows right after create/refresh vs now. A fake @prisma/client answers the count from a file and logs the URL it got.
# It also plays the postgres server for the admin statements of refresh/reset: $PGDIR holds one file per database (its content: open connections),
# the statements are logged to $PG_LOG with the database the client was given. The fake npx creates the database a migrate deploy targets.
mkdir -p backend/node_modules/@prisma/client
cat > backend/node_modules/@prisma/client/index.js <<'JS'
const fs = require("fs"), path = require("path");
const dbOf = (u) => String(u).split("?")[0].split("@").pop();   // host:port/db
const file = (n) => path.join(process.env.PGDIR, n);
const conns = (n) => Number(fs.readFileSync(file(n), "utf8").trim() || 0);
class PrismaClient {
  constructor(o) { const d = o && o.datasources; this.url = d ? Object.values(d)[0].url : process.env.DATABASE_URL }
  async $queryRawUnsafe(q, ...args) {
    if (q.includes("n_live_tup")) {
      fs.appendFileSync(process.env.ROWS_LOG, this.url + " | " + q + "\n");
      return [{ n: BigInt(fs.readFileSync(process.env.ROWS_FILE, "utf8").trim()) }];
    }
    fs.appendFileSync(process.env.PG_LOG, dbOf(this.url) + " | " + q + "\n");
    if (process.env.PG_DOWN) throw new Error("Can't reach database server at `localhost:5432`");
    if (q.includes("pg_database")) return args.filter((n) => fs.existsSync(file(n))).map((n) => ({ name: n, conns: conns(n) }));
    return [{ ok: 1 }];
  }
  async $executeRawUnsafe(q) {
    fs.appendFileSync(process.env.PG_LOG, dbOf(this.url) + " | " + q + "\n");
    const names = (q.match(/"[^"]+"/g) || []).map((s) => s.slice(1, -1));
    const busy = (n) => { if (fs.existsSync(file(n)) && conns(n) > 0) throw new Error('database "' + n + '" is being accessed by other users') };
    if (/^drop database/.test(q)) { busy(names[0]); if (fs.existsSync(file(names[0]))) fs.unlinkSync(file(names[0])); else if (!/if exists/.test(q)) throw new Error("no database " + names[0]) }
    else if (/^create database/.test(q)) { if (!fs.existsSync(file(names[1]))) throw new Error("no template " + names[1]); busy(names[1]); fs.writeFileSync(file(names[0]), "0") }
    else if (/^alter database/.test(q)) fs.renameSync(file(names[0]), file(names[1]));
    return 0;
  }
  async $disconnect() {}
}
module.exports = { PrismaClient };
JS
export ROWS_FILE="$T/rows" ROWS_LOG="$T/rows.log" PGDIR="$T/pg" PG_LOG="$T/pg.log"; echo 120 > "$ROWS_FILE"; : > "$ROWS_LOG"; : > "$PG_LOG"; mkdir -p "$PGDIR"
out="$(bash "$CORE/gate/testdb.sh" refresh backend 2>&1)"; ec=$?
check "refresh records the row count of the fresh test DB" 0 '120 rows now — sdlc testdb rows backend compares' "$ec" "$out"
check "the rows are counted on the test DB only" 0 '^postgresql://app:s3cr%40t@localhost:5432/shop_e2e\?schema=public \| select coalesce\(sum\(n_live_tup\), 0\)::bigint as n from pg_stat_user_tables$' 0 "$(cat "$ROWS_LOG")"
check "refresh (postgres) drops the test DB itself, from the server's maintenance DB" 0 '^localhost:5432/postgres \| drop database if exists "shop_e2e"$' 0 "$(cat "$PG_LOG")"
not_in "refresh (postgres) never runs prisma migrate reset — Prisma refuses it to agents" 'migrate reset' "$(cat "$NPX_LOG")"
not_in "the count never prints the password" 's3cr' "$out"
echo 400 > "$ROWS_FILE"
out="$(bash "$CORE/gate/testdb.sh" check 2>&1)"; ec=$?
not_in "check: a test DB within max(3x, +5000) of its start says nothing" 'has grown' "$out"
echo 5200 > "$ROWS_FILE"
out="$(bash "$CORE/gate/testdb.sh" check 2>&1)"; ec=$?
check "check WARNs when the test DB grew past max(3x, +5000)" 3 'backend: WARN the test DB has grown from 120 to 5200 rows — specs or perf seeds leave data behind; find them, then bash ai-sdlc/bin/sdlc testdb refresh backend$' "$ec" "$out"
out="$(bash "$CORE/gate/testdb.sh" rows backend 2>&1)"; ec=$?
check "rows: now and right after create/refresh" 0 'backend: test DB holds 5200 rows · 120 right after the last create/refresh' "$ec" "$out"
: > "$ROWS_LOG"; out="$(bash "$CORE/bin/sdlc" e2e check 2>&1)"; ec=$?
check "e2e's readiness probe does not count rows" 0 '^$' 0 "$(cat "$ROWS_LOG")"
# gate --e2e path: `e2e run` brings the servers up by itself, then runs the suite.
out="$(bash "$CORE/bin/sdlc" e2e run 2>&1)"; ec=$?
check "e2e run starts the servers itself when SDLC_E2E_START=agent" 0 'web: e2e PASS' "$ec" "$out"
check "e2e run ends with the test DB's growth" 0 'backend: WARN the test DB has grown from 120 to 5200 rows' "$ec" "$out"
rm -f ai-sdlc/.state/last-e2e
out="$(PRISMA_CLIENT_STAMP=backend/node_modules/@prisma/client/index.js bash "$CORE/bin/sdlc" gate --full --e2e --quiet --no-cache 2>&1)"; ec=$?
check "the gate repeats the test DB's growth after its e2e run" 0 'WARN \] G10 \(backend\): the test DB has grown from 120 to 5200 rows' "$ec" "$out"
bash "$CORE/bin/sdlc" e2e down >/dev/null 2>&1
rm -f "$ROWS_FILE"; out="$(bash "$CORE/gate/testdb.sh" check 2>&1)"; ec=$?
not_in "a count that fails says nothing" 'WARN' "$out"
echo 5200 > "$ROWS_FILE"
bash "$CORE/bin/sdlc" e2e down >/dev/null 2>&1
# A waived branch starts nothing (the waiver is the user's decision and is logged).
bash "$CORE/bin/sdlc" e2e waive "UI copy only" >/dev/null 2>&1
out="$(bash "$CORE/bin/sdlc" e2e run 2>&1)"; ec=$?
check "a waived branch starts no servers" 0 'waived by the user \(UI copy only\)' "$ec" "$out"
if printf '%s\n' "$out" | grep -q 'starting'; then echo "FAIL  servers started on a waived branch"; rc=1; fi
check "the waiver is in the decision log" 0 'user .*e2e waived — UI copy only' 0 "$(bash "$CORE/bin/sdlc" log 2>&1)"
bash "$CORE/bin/sdlc" log agent "picked LIGHT" "one app, no risk class" >/dev/null
check "sdlc log records the agent's own decisions" 0 'agent  picked LIGHT — one app, no risk class' 0 "$(bash "$CORE/bin/sdlc" log 2>&1)"
check "sdlc status shows the decisions" 0 'decided: [0-9]+ on this branch' 0 "$(bash "$CORE/bin/sdlc" status 2>&1)"
rm -f ai-sdlc/.state/e2e-waiver

# SDLC_TESTDB_RESET=run (postgres): each e2e run starts on a fresh copy of the template — built once (migrate + seed), then only migrated.
: > "$PG_LOG"; : > "$NPX_LOG"; echo 0 > "$PGDIR/shop_e2e"; rm -f "$PGDIR/shop_e2e_tpl"
echo 'SDLC_TESTDB_RESET="run"' >> ai-sdlc/sdlc.config.sh
out="$(bash "$CORE/gate/testdb.sh" plan 2>&1)"; ec=$?
check "plan: each e2e run resets the test DB from its template" 0 'reset before each e2e run: a fresh copy of the template postgresql://\*\*\*@localhost:5432/shop_e2e_tpl' "$ec" "$out"
out="$(bash "$CORE/gate/testdb.sh" reset backend 2>&1)"; ec=$?
check "reset builds the missing template once: migrate + seed" 0 'building the template postgresql://\*\*\*@localhost:5432/shop_e2e_tpl once' "$ec" "$out"
check "the template is migrated and seeded through its own URL" 0 'db seed --schema prisma/schema.prisma \| postgresql://app:s3cr%40t@localhost:5432/shop_e2e_tpl\?schema=public' 0 "$(cat "$NPX_LOG")"
check "reset: the test DB becomes a fresh copy of the template" 0 'test DB postgresql://\*\*\*@localhost:5432/shop_e2e reset — a fresh copy of the template shop_e2e_tpl' "$ec" "$out"
not_in "reset never prints the password" 's3cr' "$out"
same "the copy is made aside and swapped in, from the server's maintenance DB, then analyzed" "$(grep -v '| select' "$PG_LOG")" \
'localhost:5432/postgres | drop database if exists "shop_e2e_next"
localhost:5432/postgres | create database "shop_e2e_next" template "shop_e2e_tpl"
localhost:5432/postgres | drop database if exists "shop_e2e"
localhost:5432/postgres | alter database "shop_e2e_next" rename to "shop_e2e"
localhost:5432/shop_e2e | analyze'
check "reset records the fresh copy's rows for the leak check" 0 '5200 rows now' "$ec" "$out"
: > "$NPX_LOG"
out="$(bash "$CORE/gate/testdb.sh" reset backend 2>&1)"; ec=$?
check "reset with the template there: only its pending migrations, none here" 0 'backend: template shop_e2e_tpl — up to date, nothing applied' "$ec" "$out"
if grep -qE 'migrate deploy|db seed' "$NPX_LOG"; then echo "FAIL  a built template was migrated or seeded again"; rc=1; else echo "PASS  a built template is not built again"; fi
touch "$T/pending"; export PENDING="$T/pending"
out="$(bash "$CORE/gate/testdb.sh" reset backend 2>&1)"; ec=$?
check "reset applies migrations pulled since to the template" 0 'backend: template shop_e2e_tpl — pending migrations applied' "$ec" "$out"
check "...through the template's URL" 0 'migrate deploy .*\| postgresql://app:s3cr%40t@localhost:5432/shop_e2e_tpl\?schema=public' 0 "$(cat "$NPX_LOG")"
unset PENDING
echo 2 > "$PGDIR/shop_e2e"; : > "$PG_LOG"
out="$(bash "$CORE/gate/testdb.sh" reset backend 2>&1)"; ec=$?
check "reset refuses while something is connected to the test DB" 1 '2 connection\(s\) to shop_e2e — a server or a database client still uses it' "$ec" "$out"
not_in "...and drops nothing" 'drop database' "$(cat "$PG_LOG")"
echo 0 > "$PGDIR/shop_e2e"
out="$(APP_backend_TESTDB_TEMPLATE_NAME=shop bash "$CORE/gate/testdb.sh" reset backend 2>&1)"; ec=$?
check "reset refuses a template named like the dev DB" 1 "refused: 'shop' would be the test DB or the dev DB" "$ec" "$out"
out="$(bash "$CORE/gate/testdb.sh" reset backend --int 2>&1)"; ec=$?
check "reset is for the e2e test DB only" 2 'reset is for the e2e test DB' "$ec" "$out"
out="$(PG_DOWN=1 bash "$CORE/gate/testdb.sh" reset backend 2>&1)"; ec=$?
check "reset says when the database server cannot be reached" 1 "cannot reach the database server: Can't reach database server" "$ec" "$out"
# e2e run: the server e2e up started holds the test DB — it is stopped, the DB reset, the server started again (not logged as a new start).
bash "$CORE/bin/sdlc" e2e up >/dev/null 2>&1; n1="$(starts)"; : > "$NPX_LOG"
out="$(bash "$CORE/bin/sdlc" e2e run 2>&1)"; ec=$?
check "e2e run stops the server on the test DB to reset it" 0 'backend: stopped its server \(pid [0-9]+\) to reset the test DB' "$ec" "$out"
check "e2e run resets the test DB before the specs" 0 'backend: test DB postgresql://\*\*\*@localhost:5432/shop_e2e reset — a fresh copy' "$ec" "$out"
check "...starts the server on it again" 0 'backend: up \(http://127.0.0.1:18732\)' "$ec" "$out"
check "...then runs the specs" 0 'web: e2e PASS' "$ec" "$out"
if grep 'migrate status' "$NPX_LOG" | grep -qF 'shop_e2e?schema'; then echo "FAIL  e2e up migrated the test DB right after the reset"; rc=1; else echo "PASS  e2e up does not migrate a test DB that was just reset"; fi
check "a restart for the reset is not logged as a new start" 0 "^$n1\$" 0 "$(starts)"
echo "export const s = 4" > backend/server.ts; touch "$T/pending"; export PENDING="$T/pending"
out="$(bash "$CORE/bin/sdlc" e2e up 2>&1)"; ec=$?
check "with reset on, a restart for changed code (no reset) still migrates the test DB" 0 'backend: test DB — pending migrations applied' "$ec" "$out"
unset PENDING
echo 1 > "$PGDIR/shop_e2e"
out="$(bash "$CORE/bin/sdlc" e2e run 2>&1)"; ec=$?
check "a test DB that cannot be reset is a WARN with the reason" 0 'backend: WARN the test DB was not reset, e2e runs on it as it is — 1 connection\(s\) to shop_e2e' "$ec" "$out"
check "...and e2e still runs" 0 'web: e2e PASS' "$ec" "$out"
rm -f ai-sdlc/.state/last-e2e
out="$(PRISMA_CLIENT_STAMP=backend/node_modules/@prisma/client/index.js bash "$CORE/bin/sdlc" gate --full --e2e --quiet --no-cache 2>&1)"; ec=$?
check "the gate repeats it" 0 'WARN \] G10 \(backend\): the test DB was not reset, e2e runs on it as it is — 1 connection\(s\) to shop_e2e' "$ec" "$out"
bash "$CORE/bin/sdlc" e2e down >/dev/null 2>&1
# refresh (postgres) drops the template too: the next reset builds it again from the current migrations and seed
: > "$PG_LOG"
out="$(bash "$CORE/gate/testdb.sh" refresh backend 2>&1)"; ec=$?
check "refresh refuses while something is connected to the test DB" 1 '1 connection\(s\) to shop_e2e' "$ec" "$out"
not_in "...and drops nothing" 'drop database' "$(cat "$PG_LOG")"
echo 0 > "$PGDIR/shop_e2e"
out="$(bash "$CORE/gate/testdb.sh" refresh backend 2>&1)"; ec=$?
check "refresh drops the template: the next reset builds it again" 0 'dropped the template shop_e2e_tpl — the next reset builds it again' "$ec" "$out"
[ -f "$PGDIR/shop_e2e_tpl" ] && { echo "FAIL  the template survived refresh"; rc=1; } || echo "PASS  the template is gone after refresh"
grep -v '^SDLC_TESTDB_RESET=' ai-sdlc/sdlc.config.sh > "$T/cfg" && cat "$T/cfg" > ai-sdlc/sdlc.config.sh

printf "DATABASE_URL='postgresql://app:x@localhost:5432/other'\n" > backend/.env.e2e
out="$(bash "$CORE/gate/testdb.sh" refresh backend 2>&1)"; ec=$?
check "refresh refuses an env file that points at another database" 1 'refused: backend/.env.e2e points at another database' "$ec" "$out"
: > "$ROWS_LOG"; out="$(bash "$CORE/gate/testdb.sh" check 2>&1)"; ec=$?
not_in "check says nothing about rows of a DB the env file does not own" 'has grown' "$out"
check "rows are never counted through an env file that points at another database" 0 '^$' 0 "$(cat "$ROWS_LOG")"

printf 'datasource db {\n  provider = "sqlite"\n  url      = env("DATABASE_URL")\n}\n' > backend/prisma/schema.prisma
printf 'DATABASE_URL="file:./dev.db"\n' > backend/.env
out="$(bash "$CORE/gate/testdb.sh" plan 2>&1)"; ec=$?
check "sqlite: the test DB is a sibling file" 0 'test DB:  file:./dev_e2e.db' "$ec" "$out"
out="$(bash "$CORE/gate/testdb.sh" reset backend 2>&1)"; ec=$?
check "sqlite: reset needs a PostgreSQL template" 3 'reset copies a PostgreSQL template database — sqlite has none' "$ec" "$out"

# directUrl: the Prisma CLI (migrate, reset) connects through it, so the test DB must override it too — else migrate hits the dev DB.
printf 'datasource db {\n  provider  = "postgresql"\n  url       = env("DATABASE_URL")\n  directUrl = env("DIRECT_URL")\n}\n' > backend/prisma/schema.prisma
printf 'DATABASE_URL="postgresql://app:pw@localhost:6543/shop?pgbouncer=true"\nDIRECT_URL="postgresql://app:pw@localhost:5432/shop"\n' > backend/.env
rm -f backend/.env.e2e; : > "$NPX_LOG"
grep -v '^SDLC_E2E_NOTE=' ai-sdlc/sdlc.config.sh > "$T/cfg" && cat "$T/cfg" > ai-sdlc/sdlc.config.sh && echo 'SDLC_E2E_NOTE="own servers, see SD-x"' >> ai-sdlc/sdlc.config.sh
out="$(bash "$CORE/gate/testdb.sh" create backend 2>&1)"; ec=$?
check "directUrl: create migrates through the test direct URL" 0 'migrate deploy .*\| direct=postgresql://app:pw@localhost:5432/shop_e2e$' "$ec" "$(cat "$NPX_LOG")"
perm="$(stat -c %a backend/.env.e2e 2>/dev/null || stat -f %OLp backend/.env.e2e 2>/dev/null)"
check "create writes .env.e2e atomically with 600 permissions" 0 '^600$' 0 "$perm"
check "directUrl: the test env file sets both URLs" 0 "^DIRECT_URL='postgresql://app:pw@localhost:5432/shop_e2e'$" 0 "$(cat backend/.env.e2e)"
check "directUrl: the pooled URL keeps its own port and params" 0 "^DATABASE_URL='postgresql://app:pw@localhost:6543/shop_e2e\?pgbouncer=true'$" 0 "$(cat backend/.env.e2e)"
check "create keeps an e2e note the project wrote" 0 '^SDLC_E2E_NOTE="own servers, see SD-x"$' 0 "$(grep SDLC_E2E_NOTE ai-sdlc/sdlc.config.sh)"
: > "$NPX_LOG"; : > "$PG_LOG"; rm -f "$PGDIR/shop_e2e_tpl"
out="$(bash "$CORE/gate/testdb.sh" reset backend 2>&1)"; ec=$?
check "directUrl: reset builds the template through its own direct URL" 0 'migrate deploy .*\| direct=postgresql://app:pw@localhost:5432/shop_e2e_tpl$' "$ec" "$(cat "$NPX_LOG")"
check "directUrl: the admin statements go to the direct server, not the pool" 0 '^localhost:5432/postgres \| create database "shop_e2e_next" template "shop_e2e_tpl"$' 0 "$(cat "$PG_LOG")"
not_in "directUrl: nothing goes through the pool" 'localhost:6543' "$(cat "$PG_LOG")"
printf "DATABASE_URL='postgresql://app:pw@localhost:6543/shop_e2e?pgbouncer=true'\nDIRECT_URL='postgresql://app:pw@localhost:5432/shop'\n" > backend/.env.e2e; : > "$NPX_LOG"
out="$(bash "$CORE/gate/testdb.sh" refresh backend 2>&1)"; ec=$?
check "directUrl: refresh refuses an env file whose direct URL is another database" 1 'refused: backend/.env.e2e points at another database' "$ec" "$out"
[ -s "$NPX_LOG" ] && { echo "FAIL  a refused refresh ran prisma"; rc=1; } || echo "PASS  a refused refresh runs nothing"
printf 'DATABASE_URL="postgresql://app:pw@localhost:6543/pool"\nDIRECT_URL="postgresql://app:pw@localhost:5432/shop"\n' > backend/.env
out="$(APP_backend_TESTDB_NAME=shop bash "$CORE/gate/testdb.sh" create backend 2>&1)"; ec=$?
check "directUrl: create refuses a test DB named like the dev direct DB" 1 'refused: the test DB would be the dev DB' "$ec" "$out"

exit $rc
