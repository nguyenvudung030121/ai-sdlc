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

mkdir -p "$T/bin" && cat > "$T/bin/npx" <<'EOF2'
#!/usr/bin/env bash
printf '%s | %s\n' "$*" "${DATABASE_URL:-}" >> "$NPX_LOG"
case "$*" in *"migrate deploy"*) echo "All migrations have been successfully applied." ;; *"db seed"*) echo "seeded" ;; esac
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

git checkout -qb feat/x && echo "y" >> web/a.ts
out="$(bash "$CORE/bin/sdlc" e2e check 2>&1)"; ec=$?
check "e2e is not ready until the backend runs on the test DB" 3 'backend: not running on the test DB' "$ec" "$out"
bash "$CORE/gate/testdb.sh" run backend -- bash -c 'printf "%s" "$DATABASE_URL" > "'"$T"'/seen"; sleep 30' >/dev/null 2>&1 &
sleep 1
check "run gives the command the test DB" 0 'localhost:5432/shop_e2e' 0 "$(cat "$T/seen" 2>/dev/null)"
out="$(bash "$CORE/bin/sdlc" e2e check 2>&1)"; ec=$?
check "e2e is ready while the backend runs on the test DB" 0 'ready \(web\)' "$ec" "$out"
kill "$(cut -d'|' -f1 ai-sdlc/.state/testdb-run.backend)" 2>/dev/null; sleep 1
out="$(bash "$CORE/gate/testdb.sh" check 2>&1)"; ec=$?
check "check fails once that server stopped" 3 'not running on the test DB' "$ec" "$out"

printf "DATABASE_URL='postgresql://app:x@localhost:5432/other'\n" > backend/.env.e2e
out="$(bash "$CORE/gate/testdb.sh" refresh backend 2>&1)"; ec=$?
check "refresh refuses an env file that points at another database" 1 'refused: backend/.env.e2e points at another database' "$ec" "$out"

printf 'datasource db {\n  provider = "sqlite"\n  url      = env("DATABASE_URL")\n}\n' > backend/prisma/schema.prisma
printf 'DATABASE_URL="file:./dev.db"\n' > backend/.env
out="$(bash "$CORE/gate/testdb.sh" plan 2>&1)"; ec=$?
check "sqlite: the test DB is a sibling file" 0 'test DB:  file:./dev_e2e.db' "$ec" "$out"

exit $rc
