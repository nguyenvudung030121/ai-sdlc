#!/usr/bin/env bash
# Test databases for e2e and integration tests (Prisma apps). The only code that reads the app's env file: it prints URLs masked, never a password.
#   testdb.sh plan                       per Prisma app: provider, where the URL comes from, dev DB (masked), the test DB(s) it would create
#   testdb.sh create <app> [name]        create + migrate (+ seed) the test DB, write <dir>/.env.e2e, point e2e at it (sdlc.config.sh)
#   testdb.sh run <app> [--dir <d>] [--server] [--] <cmd...>   run a command in the app dir (or <d>) with the test DB (e.g. the dev server for e2e).
#                                        Only a server is recorded for `check`: the app's start command (APP_<id>_START, or the npm script `create`
#                                        names; arguments after it allowed) or any command with --server (`e2e up` passes it). Any other command is
#                                        a one-off (a script, a query) and leaves the server's record alone
#   testdb.sh migrate <app>              apply the migrations the test DB lacks (none pending ⇒ nothing is applied); never wipes
#   testdb.sh check [--ready] [app...]   exit 0 when each app's server was started with `testdb run` (by hand or by `sdlc e2e up`) and is still
#                                        running; also WARNs when the test DB has grown far past its size after create/refresh/reset (see rows) —
#                                        --ready: only the server check
#   testdb.sh rows <app>                 rows in the test DB now and right after the last create/refresh/reset (postgres; recorded in ai-sdlc/.state/);
#                                        WARN above max(3×, +5000) of that — specs or perf seeds leave data behind. Cannot count ⇒ says so, never fails
#   testdb.sh refresh <app>              the user's call (the Bash hook asks them): wipe the test DB, migrate and seed again — logged. Postgres: the DB is
#                                        dropped and created again (refused while anything is connected to it), and the template is dropped, so the next
#                                        reset builds it again from the migrations and the seed
#   testdb.sh reset <app>                Postgres: the e2e test DB becomes a fresh copy of the template <test db>_tpl — `e2e run` calls it before the specs
#                                        when SDLC_TESTDB_RESET=run (by hand the Bash hook asks). The template is built once (migrate + seed), then only
#                                        migrated (pending). Refused while anything is connected to the test DB (stop its server first: e2e run stops the
#                                        one `e2e up` started)
#   --int (create/run/migrate/refresh/rows)  the app's integration-test DB instead: <dev db>_int in <dir>/.env.int — apart from e2e, so the two never share rows
# Config: SDLC_TESTDB_APPS (apps whose server must run on the test DB for e2e) · SDLC_TESTDB_HOSTS (extra hosts allowed besides localhost) ·
#   SDLC_TESTDB_RESET (run: e2e resets the test DB before each run) · APP_<id>_DB_ENV_FILE (env file holding the dev URL, default <dir>/.env) ·
#   APP_<id>_TESTDB_NAME (default <dev db>_e2e) · APP_<id>_TESTDB_TEMPLATE_NAME (default <test db>_tpl) · APP_<id>_INT_TESTDB_NAME (default <dev db>_int) ·
#   PRISMA_SCHEMA.
# Never touches a database on a non-local host, never one named like the dev DB, never drops anything except through `refresh` and `reset`.
# Exit: 0 ok · 1 failed · 2 usage/config · 3 not ready / not supported
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not inside a git repo"; exit 2; }
cd "$ROOT" || exit 2
CONFIG="${SDLC_CONFIG:-ai-sdlc/sdlc.config.sh}"
[ -f "$CONFIG" ] || { echo "missing $CONFIG — run /ai-sdlc:init first"; exit 2; }
# shellcheck source=/dev/null
. "$CONFIG"
STATE="ai-sdlc/.state"
ENV_NAME=".env.e2e"
CORE="$(cd "$(dirname "$0")/.." && pwd)"
. "$CORE/gate/decisions.sh"   # shellcheck source=/dev/null

ev() { eval "printf '%s' \"\${APP_$1_$2:-}\""; }
adir() { local d; d="$(ev "$1" DIR)"; printf '%s' "${d:-$1}"; }
has_prisma() { case " $(ev "$1" PACKS) " in *" prisma "*) [ -f "$(schema_of "$1")" ] ;; *) return 1 ;; esac; }
schema_of() { printf '%s' "${PRISMA_SCHEMA:-$(adir "$1")/prisma/schema.prisma}"; }
in_dir() { local d; d="$(adir "$1")"; if [ "$d" = . ]; then printf '%s' "$2"; else printf '%s' "${2#"$d"/}"; fi; }   # repo path → path inside the app dir
provider_of() { awk '/^[[:space:]]*datasource[[:space:]]/{f=1} f && /provider[[:space:]]*=/{gsub(/.*=[[:space:]]*"|".*/, ""); print; exit}' "$1"; }
urlvar_of() { awk '/^[[:space:]]*datasource[[:space:]]/{f=1} f && /^[[:space:]]*url[[:space:]]*=/{ if ($0 ~ /env\(/) { gsub(/.*env\([[:space:]]*"|".*/, ""); print } exit }' "$1"; }
# The Prisma CLI (migrate, reset, db push) connects through directUrl when the datasource has one — a test DB must override it too.
directvar_of() { awk '/^[[:space:]]*datasource[[:space:]]/{f=1} f && /^[[:space:]]*}/{exit} f && /^[[:space:]]*directUrl[[:space:]]*=/{ if ($0 ~ /env\(/) { gsub(/.*env\([[:space:]]*"|".*/, ""); print } exit }' "$1"; }
env_file_of() { # <app> → the env file that defines the dev URL (first that has it)
  local app="$1" var="$2" d f; d="$(adir "$app")"
  f="$(ev "$app" DB_ENV_FILE)"; [ -n "$f" ] && { printf '%s' "$f"; return; }
  for f in "$d/.env" "$(dirname "$(schema_of "$app")")/.env" ".env"; do
    [ -f "$f" ] && grep -qE "^(export[[:space:]]+)?$var=" "$f" && { printf '%s' "${f#./}"; return; }
  done
}
read_var() { # <file> <var> → value (quotes stripped)
  grep -E "^(export[[:space:]]+)?$2=" "$1" | tail -1 | sed -E "s/^(export[[:space:]]+)?$2=//; s/[[:space:]]+#.*$//; s/^\"(.*)\"$/\\1/; s/^'(.*)'$/\\1/"
}
# URL helpers in python (urllib handles user:pass@host, %-encoding, ?params). The URL comes in through the environment, not argv.
url() { # <mode> [arg] with $U set → mask | db | host | with-db <name>
  U="$U" python3 -I -c '
import os, sys, urllib.parse as u
mode = sys.argv[1]; s = os.environ["U"]
if s.startswith("file:"):                       # sqlite: file:./dev.db
    path = s[5:].split("?")[0]
    if mode == "mask": print(s)
    elif mode == "db": print(os.path.splitext(os.path.basename(path))[0])
    elif mode == "host": print("localhost")
    elif mode == "with-db":
        d = os.path.dirname(path); print("file:" + (d + "/" if d else "") + sys.argv[2] + ".db")
    sys.exit(0)
p = u.urlsplit(s)
db = p.path.lstrip("/")
host = p.hostname or ""
if not host: host = dict(u.parse_qsl(p.query)).get("host", "localhost")   # unix socket
if mode == "db": print(db)
elif mode == "host": print(host)
elif mode == "mask":
    hp = (p.hostname or "") + (":%d" % p.port if p.port else "")
    print("%s://%s%s/%s" % (p.scheme, "***@" if p.username else "", hp, db))
elif mode == "with-db":
    print(u.urlunsplit((p.scheme, p.netloc, "/" + sys.argv[2], p.query, p.fragment)))
' "$@"
}
local_host() { case " localhost 127.0.0.1 ::1 host.docker.internal ${SDLC_TESTDB_HOSTS:-} " in *" $1 "*) return 0 ;; esac; return 1; }
set_config() { # <KEY> <value> — replaces the line KEY=… in sdlc.config.sh or appends it
  local k="$1" v="$2" tmp
  tmp="$(mktemp)" || return 1
  if grep -qE "^$k=" "$CONFIG"; then awk -v k="$k" -v line="$k=\"$v\"" 'index($0, k "=") == 1 { print line; next } { print }' "$CONFIG" > "$tmp"
  else { cat "$CONFIG"; printf '%s="%s"\n' "$k" "$v"; } > "$tmp"; fi
  cat "$tmp" > "$CONFIG"; rm -f "$tmp"
}
start_cmd() { # <app> → the npm script that starts its dev server
  local d s; d="$(adir "$1")"
  for s in start:dev dev start; do
    [ -f "$d/package.json" ] && node -e 'process.exit(require(process.argv[1]).scripts?.[process.argv[2]] ? 0 : 1)' "$ROOT/$d/package.json" "$s" 2>/dev/null \
      && { printf 'npm run %s' "$s"; return; }
  done
  printf '<the command that starts %s>' "$1"
}
is_start_cmd() { # <app> <command line> → 0 when it is the app's start command (APP_<id>_START or start_cmd), arguments after it allowed
  local s
  for s in "$(ev "$1" START)" "$(start_cmd "$1")"; do
    s="$(printf '%s' "$s" | tr -s ' ' | sed 's/^ //; s/ $//')"
    case "$s" in ''|"<"*) continue ;; esac
    case "$2" in "$s"|"$s "*) return 0 ;; esac
  done
  return 1
}
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null && ! ps -o stat= -p "$1" 2>/dev/null | grep -q '^Z'; }   # a killed, not yet reaped process is not alive
up_server() { # <app> → the pid `sdlc e2e up` started on the test DB (record e2e-up.<app>, its log opens with run's line below), when alive
  local pid; pid="$(cut -d'|' -f1 "$STATE/e2e-up.$1" 2>/dev/null)"
  alive "$pid" && grep -qF "[sdlc testdb] $1 runs on the test DB (" "$STATE/e2e-up-$1.log" 2>/dev/null && printf '%s' "$pid"
}
resolve() { # <app> → sets SCHEMA PROVIDER VAR ENVF DEV_URL TEST_NAME TEST_URL TEST_ENV DVAR DEV_DIRECT TEST_DIRECT, or prints why not and returns 3
  local app="$1"
  has_prisma "$app" || { echo "$app: no Prisma schema (pack prisma, $(schema_of "$app")) — set up its test database by hand (README › Test database)"; return 3; }
  SCHEMA="$(schema_of "$app")"; PROVIDER="$(provider_of "$SCHEMA")"; VAR="$(urlvar_of "$SCHEMA")"
  case "$PROVIDER" in postgresql|postgres|mysql|sqlite|sqlserver|cockroachdb) ;; *) echo "$app: provider '$PROVIDER' is not supported here — set it up by hand"; return 3 ;; esac
  [ -n "$VAR" ] || { echo "$app: the datasource url in $SCHEMA is not env(\"…\") — set it up by hand"; return 3; }
  ENVF="$(env_file_of "$app" "$VAR")"
  [ -n "$ENVF" ] || { echo "$app: no env file defines $VAR (looked in $(adir "$app")/.env, next to the schema, and .env; or set APP_${app}_DB_ENV_FILE)"; return 3; }
  DEV_URL="$(read_var "$ENVF" "$VAR")"
  case "$DEV_URL" in *'${'*|'') echo "$app: $VAR in $ENVF is empty or built from other variables — set it up by hand"; return 3 ;; esac
  TEST_NAME="$(ev "$app" "$NAME_KEY")"; [ -z "$TEST_NAME" ] && TEST_NAME="$(U="$DEV_URL" url db)_$PURPOSE"
  TEST_URL="$(U="$DEV_URL" url with-db "$TEST_NAME")"
  TEST_ENV="$(adir "$app")/$ENV_NAME"; TEST_ENV="${TEST_ENV#./}"
  DVAR="$(directvar_of "$SCHEMA")"; DEV_DIRECT=""; TEST_DIRECT=""
  if [ -n "$DVAR" ]; then
    local f; f="$(env_file_of "$app" "$DVAR")"; [ -n "$f" ] && DEV_DIRECT="$(read_var "$f" "$DVAR")"
    case "$DEV_DIRECT" in *'${'*) echo "$app: $DVAR in $f is built from other variables — set it up by hand"; return 3 ;; esac
    # Never left unset: Prisma would then load the dev value from the app's env file and migrate the dev DB.
    if [ -n "$DEV_DIRECT" ]; then TEST_DIRECT="$(U="$DEV_DIRECT" url with-db "$TEST_NAME")"; else TEST_DIRECT="$TEST_URL"; fi
  fi
}
prisma_at() { # <app> <url> <direct url> <args...> — runs prisma in the app dir with the datasource variable set to <url> (and directUrl's to <direct url>)
  local app="$1" u="$2" du="$3"; shift 3
  (cd "$(adir "$app")" && env "$VAR=$u" ${DVAR:+"$DVAR=$du"} npx --no-install prisma "$@" --schema "$(in_dir "$app" "$SCHEMA")")
}
prisma_in() { local app="$1" u="$2"; shift 2; prisma_at "$app" "$u" "$TEST_DIRECT" "$@"; }   # <app> <url> <args...> — directUrl at the test DB
mask_out() { awk -v a="$DEV_URL" -v b="$TEST_URL" -v c="$DEV_DIRECT" -v d="$TEST_DIRECT" -v e="${TPL_URL:-}" -v f="${TPL_DIRECT:-}" '
  function m(s, r) { if (s == "") return; while ((i = index($0, s)) > 0) $0 = substr($0, 1, i - 1) r substr($0, i + length(s)) }
  { m(e, "<template url>"); m(f, "<template direct url>"); m(b, "<test url>"); m(d, "<test direct url>"); m(a, "<dev url>"); m(c, "<dev direct url>"); print }'; }   # longest first: a dev URL can be the start of the test one
safe_target() { # refuses a test DB that is not local, or named like the dev DB
  local h; h="$(U="$TEST_URL" url host)"
  local_host "$h" || { echo "refused: the database host '$h' is not local (allowed: localhost 127.0.0.1 ::1 host.docker.internal ${SDLC_TESTDB_HOSTS:-}) — add it to SDLC_TESTDB_HOSTS only if it is a test server"; return 1; }
  printf '%s' "$TEST_NAME" | grep -qE '^[A-Za-z0-9_]+$' || { echo "refused: test DB name '$TEST_NAME' — use letters, digits and _"; return 1; }
  [ "$TEST_NAME" != "$(U="$DEV_URL" url db)" ] || { echo "refused: the test DB would be the dev DB ($TEST_NAME)"; return 1; }
  [ -n "$DEV_DIRECT" ] || return 0
  h="$(U="$TEST_DIRECT" url host)"
  local_host "$h" || { echo "refused: the $DVAR host '$h' is not local (allowed: localhost 127.0.0.1 ::1 host.docker.internal ${SDLC_TESTDB_HOSTS:-})"; return 1; }
  [ "$TEST_NAME" != "$(U="$DEV_DIRECT" url db)" ] || { echo "refused: the test DB would be the dev DB ($TEST_NAME, through $DVAR)"; return 1; }
}
migrations_dir() { printf '%s' "${PRISMA_MIGRATIONS:-$(dirname "$SCHEMA")/migrations}"; }
has_migrations() { [ -d "$(migrations_dir)" ] && ls "$(migrations_dir)" | grep -q .; }
migrate_seed() { # <app> [<url> <direct url> <label>] → migrate (creates the DB when missing) and seed; default: the test DB
  local app="$1" u="${2:-$TEST_URL}" du="${3:-$TEST_DIRECT}" what="${4:-the test DB}" d out
  d="$(adir "$app")"
  if has_migrations; then out="$(prisma_at "$app" "$u" "$du" migrate deploy 2>&1)"
  else out="$(prisma_at "$app" "$u" "$du" db push --skip-generate 2>&1)"; fi
  [ $? = 0 ] || { echo "migrating $what failed:"; printf '%s\n' "$out" | mask_out | tail -15 | sed 's/^/  /'; return 1; }
  printf '%s\n' "$out" | mask_out | grep -E 'applied|in sync|created|No pending' | tail -2 | sed 's/^/  /'
  if [ -f "$d/package.json" ] && node -e 'const p=require(process.argv[1]); process.exit(p.prisma && p.prisma.seed ? 0 : 1)' "$ROOT/$d/package.json" 2>/dev/null; then
    if out="$(prisma_at "$app" "$u" "$du" db seed 2>&1)"; then echo "  seeded (prisma db seed)"
    else echo "  WARN seed failed — the DB is migrated, its seed data may be missing:"; printf '%s\n' "$out" | mask_out | tail -8 | sed 's/^/    /'; fi
  else echo "  no seed script (package.json \"prisma\": { \"seed\": … }) — e2e setup must create the data it needs"; fi
}
migrate_pending() { # <app> <url> <direct url> <label> → apply only the migrations that DB lacks (never wipes); prints what happened
  local app="$1" u="$2" du="$3" what="$4" out src
  has_migrations || { echo "$app: no migrations folder — nothing to apply (a schema without migrations: testdb refresh$FLAG)"; return 0; }
  out="$(prisma_at "$app" "$u" "$du" migrate status 2>&1)"; src=$?
  if printf '%s\n' "$out" | grep -qi 'not yet been applied'; then
    out="$(prisma_at "$app" "$u" "$du" migrate deploy 2>&1)" || { echo "$app: applying the pending migrations to the $what failed:"; printf '%s\n' "$out" | mask_out | tail -10 | sed 's/^/  /'; return 1; }
    echo "$app: $what — pending migrations applied ($(printf '%s\n' "$out" | mask_out | grep -iE 'applied' | tail -1 | sed 's/^[[:space:]]*//'))"
  elif [ "$src" = 0 ]; then echo "$app: $what — up to date, nothing applied"
  else echo "$app: cannot read the migration state of the $what:"; printf '%s\n' "$out" | mask_out | tail -8 | sed 's/^/  /'; return 1; fi
}

env_points_here() { # <app> → 0 when $TEST_ENV holds exactly this test DB's URL(s); else prints the refusal and how to fix it
  local rec fix
  fix="  $TEST_ENV was written for another URL than the one $VAR in $ENVF gives now ⇒ bash ai-sdlc/bin/sdlc testdb create $1$FLAG rewrites it (keeps the data; then testdb refresh $1$FLAG if a clean DB is wanted)"
  rec="$(read_var "$TEST_ENV" "$VAR")"
  [ "$rec" = "$TEST_URL" ] || { echo "refused: $TEST_ENV points at another database than $(U="$TEST_URL" url mask)"; echo "$fix"; return 1; }
  [ -n "$DVAR" ] || return 0
  rec="$(read_var "$TEST_ENV" "$DVAR")"
  [ "$rec" = "$TEST_DIRECT" ] || { echo "refused: $TEST_ENV points at another database than $(U="$TEST_DIRECT" url mask) through $DVAR"; echo "$fix"; return 1; }
}

# ── reset (SDLC_TESTDB_RESET=run): every e2e run starts on the test DB as create left it. Postgres copies a template database — <test db>_tpl,
# migrated and seeded once — in about a second; the copy is made under <test db>_next and swapped in, so a failed copy leaves the test DB as it was. ──
is_pg() { case "$PROVIDER" in postgresql|postgres) return 0 ;; esac; return 1; }
tpl_resolve() { # <app> (after resolve) → sets TPL_NAME TPL_URL TPL_DIRECT NEXT_NAME, or prints the refusal
  local n dev; dev="$(U="$DEV_URL" url db)"
  TPL_NAME="$(ev "$1" TESTDB_TEMPLATE_NAME)"; [ -n "$TPL_NAME" ] || TPL_NAME="${TEST_NAME}_tpl"
  NEXT_NAME="${TEST_NAME}_next"
  TPL_URL="$(U="$TEST_URL" url with-db "$TPL_NAME")"; TPL_DIRECT=""
  [ -n "$DVAR" ] && TPL_DIRECT="$(U="$TEST_DIRECT" url with-db "$TPL_NAME")"
  printf '%s' "$TPL_NAME" | grep -qE '^[A-Za-z0-9_]{1,63}$' || { echo "refused: template name '$TPL_NAME' — use letters, digits and _ (63 at most)"; return 1; }
  [ "${#NEXT_NAME}" -le 63 ] || { echo "refused: '$NEXT_NAME' (the copy made next to the test DB) is longer than 63 characters — set APP_${1}_TESTDB_NAME shorter"; return 1; }
  [ "$TPL_NAME" != "$NEXT_NAME" ] || { echo "refused: the template cannot be named $NEXT_NAME (the name of the copy)"; return 1; }
  for n in "$TPL_NAME" "$NEXT_NAME"; do
    case "$n" in "$TEST_NAME"|"$dev") echo "refused: '$n' would be the test DB or the dev DB"; return 1 ;; esac
    [ -z "$DEV_DIRECT" ] || [ "$n" != "$(U="$DEV_DIRECT" url db)" ] || { echo "refused: '$n' would be the dev DB (through $DVAR)"; return 1; }
  done
}
# CREATE/DROP DATABASE cannot run on the database they act on: through the app's @prisma/client on the server's maintenance DB (postgres, else template1).
# Ops: has (exit 0 the template exists, 4 not) · drop-template (0 dropped, 4 there was none) · drop-test (0 dropped or none; 5 something is connected
# to it) · clone (the test DB becomes a copy of the template; 4 no template, 5 something is connected to the test DB).
# Not `prisma migrate reset`: Prisma (6.15+) refuses it when an AI agent runs it, even after the user said yes in the hook's prompt.
PG_ADMIN_JS='
const { PrismaClient } = require("@prisma/client");
const [op, test, tpl, next] = process.argv.slice(1);
const id = (n) => "\"" + n + "\"";
const last = (e) => String((e && e.message) || e).split("\n").map((l) => l.trim()).filter(Boolean).pop();
const say = (s) => process.stdout.write(s + "\n");
(async () => {
  let p = null, err = null;
  for (const url of String(process.env.SDLC_ADMIN_URLS || "").split("\n").filter(Boolean)) {
    const c = new PrismaClient({ datasources: { [process.env.SDLC_DS]: { url } } });
    try { await c.$queryRawUnsafe("select 1"); p = c; break } catch (e) { err = e; await c.$disconnect().catch(() => {}) }
  }
  if (!p) { say("cannot reach the database server: " + last(err)); return 1 }
  const dbs = {};
  const rows = await p.$queryRawUnsafe("select d.datname as name, (select count(*) from pg_stat_activity a where a.datname = d.datname)::int as conns from pg_database d where d.datname in ($1, $2, $3)", test, tpl, next);
  for (const r of rows) dbs[r.name] = Number(r.conns);
  const run = (sql) => p.$executeRawUnsafe(sql);
  const held = () => { say(dbs[test] + " connection(s) to " + test + " — a server or a database client still uses it; stop it (a server sdlc e2e up started: sdlc e2e down), then try again"); return 5 };
  if (op === "has") return tpl in dbs ? 0 : 4;
  if (op === "drop-template") { if (!(tpl in dbs)) return 4; await run("drop database " + id(tpl)); return 0 }
  if (dbs[test] > 0) return held();
  if (op === "drop-test") { await run("drop database if exists " + id(test)); return 0 }
  if (!(tpl in dbs)) { say("no template " + tpl); return 4 }
  await run("drop database if exists " + id(next));
  for (let i = 0; ; i++) {   // a migrate or seed that just ended may still be leaving the template
    try { await run("create database " + id(next) + " template " + id(tpl)); break }
    catch (e) { if (!/being accessed by other users/.test(String(e && e.message)) || i >= 20) throw e; await new Promise((r) => setTimeout(r, 250)) }
  }
  try { await run("drop database if exists " + id(test)) } catch (e) { await run("drop database if exists " + id(next)).catch(() => {}); throw e }
  await run("alter database " + id(next) + " rename to " + id(test));
  await p.$disconnect();
  // a copy starts without statistics: without ANALYZE its row count (testdb rows) reads 0
  const t = new PrismaClient({ datasources: { [process.env.SDLC_DS]: { url: process.env.SDLC_TEST_URL } } });
  await t.$executeRawUnsafe("analyze").catch(() => {});
  await t.$disconnect().catch(() => {});
  return 0;
})().then((code) => process.exit(code), (e) => { say(last(e)); process.exit(1) });
'
pg_admin() { # <app> <op> (after resolve + tpl_resolve) → PG_ADMIN_JS's output, masked; its exit code
  local app="$1" b ds; b="${TEST_DIRECT:-$TEST_URL}"
  ds="$(awk '/^[[:space:]]*datasource[[:space:]]/{print $2; exit}' "$SCHEMA")"
  (cd "$(adir "$app")" && SDLC_DS="${ds:-db}" SDLC_TEST_URL="$b" SDLC_ADMIN_URLS="$(U="$b" url with-db postgres)
$(U="$b" url with-db template1)" node -e "$PG_ADMIN_JS" "$2" "$TEST_NAME" "$TPL_NAME" "$NEXT_NAME" 2>&1) | mask_out
}
tpl_reset() { # <app> (after resolve + tpl_resolve) → the test DB becomes a fresh copy of the template; the template is built when missing, else only migrated
  local app="$1" out rc
  out="$(pg_admin "$app" has)"; rc=$?
  case "$rc" in
    0) migrate_pending "$app" "$TPL_URL" "$TPL_DIRECT" "template $TPL_NAME" || return 1 ;;   # migrations pulled since it was built
    4) echo "$app: building the template $(U="$TPL_URL" url mask) once — migrate + seed (testdb refresh builds it again)"
       migrate_seed "$app" "$TPL_URL" "$TPL_DIRECT" "the template" || return 1 ;;
    *) printf '%s\n' "$out"; return 1 ;;
  esac
  out="$(pg_admin "$app" clone)" || { printf '%s\n' "$out"; return 1; }
  echo "$app: test DB $(U="$TEST_URL" url mask) reset — a fresh copy of the template $TPL_NAME"
}

# ── leak detection: rows right after create/refresh/reset vs now (postgres). Specs and perf seeds that leave data behind slow every later run. ──
rows_file() { printf '%s/testdb-rows.%s%s' "$STATE" "$1" "$([ "$PURPOSE" = int ] && printf '.int')"; }
count_rows() { # <app> (after resolve) → live rows in the test DB; 1 = cannot count (not postgres, env file elsewhere, no Prisma client, no answer)
  local app="$1" n
  case "$PROVIDER" in postgresql|postgres) ;; *) return 1 ;; esac
  [ -f "$TEST_ENV" ] || return 1
  env_points_here "$app" >/dev/null 2>&1 && safe_target >/dev/null 2>&1 || return 1
  # Through the test env file as `testdb run` loads it, then checked again: the URL must be exactly this test DB's.
  n="$( set -a; . "./$TEST_ENV"; set +a   # shellcheck source=/dev/null
        [ "$(eval "printf '%s' \"\${$VAR:-}\"")" = "$TEST_URL" ] || exit 1
        cd "$(adir "$app")" && node -e '
const t = setTimeout(() => process.exit(3), 20000); t.unref();
let C; try { C = require("@prisma/client").PrismaClient } catch (e) { process.exit(2) }
const p = new C();
p.$queryRawUnsafe("select coalesce(sum(n_live_tup), 0)::bigint as n from pg_stat_user_tables")
  .then((r) => { process.stdout.write(String(Object.values(r[0])[0])); return p.$disconnect() })
  .then(() => process.exit(0), () => process.exit(1));' 2>/dev/null )" || return 1
  case "$n" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s' "$n"
}
record_rows() { # <app> → remembers the row count right after create/refresh/reset (silent when it cannot count)
  local n; n="$(count_rows "$1")" || return 0
  mkdir -p "$STATE" && printf '%s %s\n' "$n" "$(date +%s)" > "$(rows_file "$1")"
  echo "  $n rows now — sdlc testdb rows $1$FLAG compares later counts with it"
}
leak_line() { # <app> (after resolve) → "<now> <then> <limit>"; 1 = nothing to compare
  local f b now lim; f="$(rows_file "$1")"; [ -f "$f" ] || return 1
  b="$(awk '{print $1; exit}' "$f")"; case "$b" in ''|*[!0-9]*) return 1 ;; esac
  now="$(count_rows "$1")" || return 1
  lim=$((b * 3)); [ $((b + 5000)) -gt "$lim" ] && lim=$((b + 5000))
  printf '%s %s %s' "$now" "$b" "$lim"
}
leak_warn() { # <app> → the WARN line when the test DB grew past max(3×, +5000) of its size after create/refresh/reset; nothing otherwise
  local now b lim
  resolve "$1" >/dev/null 2>&1 || return 0
  read -r now b lim <<< "$(leak_line "$1")" || return 0
  [ -n "$now" ] && [ "$now" -gt "$lim" ] && echo "$1: WARN the $LABEL has grown from $b to $now rows — specs or perf seeds leave data behind; find them, then bash ai-sdlc/bin/sdlc testdb refresh $1$FLAG"
  return 0
}

sub="${1:-plan}"; shift || true
# --int anywhere before `--` picks the integration-test DB; after `--` it belongs to the command being run.
PURPOSE=e2e; ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in --int) PURPOSE=int ;; --) ARGS+=("$@"); break ;; *) ARGS+=("$1") ;; esac
  shift
done
set -- ${ARGS[@]+"${ARGS[@]}"}
NAME_KEY=TESTDB_NAME; LABEL="test DB"; FLAG=""
[ "$PURPOSE" = int ] && { ENV_NAME=".env.int"; NAME_KEY=INT_TESTDB_NAME; LABEL="integration test DB"; FLAG=" --int"; }
case "$sub" in
  plan)
    n=0
    for app in ${SDLC_APPS:-}; do
      has_prisma "$app" || continue; n=$((n+1))
      if ! resolve "$app"; then continue; fi
      echo "$app: $PROVIDER · $VAR from $ENVF"
      echo "  dev DB:   $(U="$DEV_URL" url mask)"
      [ -z "$DVAR" ] || echo "  $DVAR (used by migrations): test $(U="$TEST_DIRECT" url mask)"
      if [ -f "$TEST_ENV" ]; then echo "  test DB:  $(U="$TEST_URL" url mask) — set up ($TEST_ENV)"
      else echo "  test DB:  $(U="$TEST_URL" url mask) — not created yet ⇒ bash ai-sdlc/bin/sdlc testdb create $app$FLAG"; fi
      safe_target >/dev/null || echo "  $(safe_target)"
      if [ "$PURPOSE" = e2e ] && [ "${SDLC_TESTDB_RESET:-off}" = run ]; then
        if ! is_pg; then echo "  reset before each e2e run: not possible — it copies a PostgreSQL template database, $PROVIDER has none (testdb refresh cleans it)"
        elif tpl_resolve "$app" >/dev/null; then echo "  reset before each e2e run: a fresh copy of the template $(U="$TPL_URL" url mask)"
        else echo "  $(tpl_resolve "$app")"; fi
      fi
      if [ "$PURPOSE" = e2e ] && [ -n "$(ev "$app" INT)" ]; then   # the app has integration tests: their own DB
        iname="$(ev "$app" INT_TESTDB_NAME)"; [ -z "$iname" ] && iname="$(U="$DEV_URL" url db)_int"
        iurl="$(U="$(U="$DEV_URL" url with-db "$iname")" url mask)"; ienv="$(adir "$app")/.env.int"; ienv="${ienv#./}"
        if [ -f "$ienv" ]; then echo "  integration test DB: $iurl — set up ($ienv)"
        else echo "  integration test DB: $iurl — not created yet ⇒ bash ai-sdlc/bin/sdlc testdb create $app --int"; fi
      fi
    done
    [ "$n" = 0 ] && { echo "no app with a Prisma schema (pack prisma) — set the test database up by hand (README › Test database)"; exit 3; }
    echo "e2e:     SDLC_E2E_DB=${SDLC_E2E_DB:-unset} · servers on the test DB: ${SDLC_TESTDB_APPS:-none} · reset before each run: $([ "${SDLC_TESTDB_RESET:-off}" = run ] && printf 'yes' || printf 'no (SDLC_TESTDB_RESET=run turns it on)')"
    exit 0 ;;

  create)
    app="${1:?usage: testdb create <app> [--int] [name]}"; [ -n "${2:-}" ] && eval "APP_${app}_${NAME_KEY}=\$2"
    resolve "$app" || exit 3
    safe_target || exit 1
    echo "$app: $LABEL $(U="$TEST_URL" url mask) ($PROVIDER), from $VAR in $ENVF"
    migrate_seed "$app" || exit 1
    # Atomic 0600 creation (no world-readable window before chmod, same-dir rename)
    _env_dir="$(dirname "$TEST_ENV")"; mkdir -p "$_env_dir"
    _env_tmp="$(umask 077 && mktemp "$_env_dir/.sdlc-env.XXXXXX")" || exit 1
    { if [ "$PURPOSE" = int ]; then
        printf '# Test database for integration tests — written by `sdlc testdb create --int`, local only. Run tests on it with:\n'
        printf '#   bash ai-sdlc/bin/sdlc testdb run %s --int -- <test command>\n' "$app"
      else
        printf '# Test database for e2e — written by `sdlc testdb create`, local only. Start a server on it with:\n'
        printf '#   bash ai-sdlc/bin/sdlc testdb run %s -- %s\n' "$app" "$(start_cmd "$app")"
      fi
      printf "%s='%s'\n" "$VAR" "$(printf '%s' "$TEST_URL" | sed "s/'/'\\\\''/g")"
      [ -z "$DVAR" ] || printf "%s='%s'\n" "$DVAR" "$(printf '%s' "$TEST_DIRECT" | sed "s/'/'\\\\''/g")"; } > "$_env_tmp"
    chmod 600 "$_env_tmp" && mv -f "$_env_tmp" "$TEST_ENV" || { rm -f "$_env_tmp"; exit 1; }
    git check-ignore -q "$TEST_ENV" 2>/dev/null || { printf '%s\n' "/$TEST_ENV" >> "$(git rev-parse --git-path info/exclude)"; echo "  $TEST_ENV added to .git/info/exclude"; }
    record_rows "$app"
    if [ "$PURPOSE" = int ]; then   # integration tests run in-process (G11): no server, no e2e settings
      [ -n "$(ev "$app" INT_DB)" ] || { set_config "APP_${app}_INT_DB" testdb; echo "  sdlc.config.sh: APP_${app}_INT_DB=\"testdb\""; }
      echo "  wrote $TEST_ENV"
      decision_log user "integration test database created for $app: $(U="$TEST_URL" url mask)"
      echo "next: G11 runs APP_${app}_INT on it; by hand:  bash ai-sdlc/bin/sdlc testdb run $app --int -- <test command>"
      exit 0
    fi
    apps=" ${SDLC_TESTDB_APPS:-} "; case "$apps" in *" $app "*) ;; *) apps="$apps$app" ;; esac
    apps="$(printf '%s' "$apps" | tr -s ' ' | sed 's/^ //; s/ $//')"
    set_config SDLC_E2E_DB dedicated
    set_config SDLC_TESTDB_APPS "$apps"
    [ -n "${SDLC_E2E_NOTE:-}" ] || set_config SDLC_E2E_NOTE "e2e runs on the test DB: stop the dev $app server, then run  bash ai-sdlc/bin/sdlc e2e up  (or: bash ai-sdlc/bin/sdlc testdb run $app -- $(start_cmd "$app"))"
    sc="$(start_cmd "$app")"
    case "$sc" in "<"*) ;; *) [ -z "$(ev "$app" START)" ] && set_config "APP_${app}_START" "$sc" && echo "  APP_${app}_START=\"$sc\" — e2e starts it on the test DB when needed (sdlc e2e up)" ;; esac
    [ -z "${SDLC_E2E_START:-}" ] && set_config SDLC_E2E_START agent
    echo "  wrote $TEST_ENV · sdlc.config.sh: SDLC_E2E_DB=dedicated, SDLC_TESTDB_APPS=\"$apps\""
    decision_log user "test database created for $app: $(U="$TEST_URL" url mask)"
    echo "next: stop the dev $app server and start it on the test DB:  bash ai-sdlc/bin/sdlc testdb run $app -- $(start_cmd "$app")"
    exit 0 ;;

  run)
    app="${1:?usage: testdb run <app> [--int] [--dir <d>] [--server] [--] <command...>}"; shift; RUN_DIR=""; SERVER=0
    while [ $# -gt 0 ]; do
      case "$1" in --dir) RUN_DIR="${2:?usage: testdb run $app --dir <d> -- <command...>}"; shift 2 ;; --server) SERVER=1; shift ;; --) shift; break ;; *) break ;; esac
    done
    [ $# -gt 0 ] || { echo "usage: testdb run $app -- <command...>"; exit 2; }
    f="$(adir "$app")/$ENV_NAME"; f="${f#./}"
    [ -f "$f" ] || { echo "no $LABEL for $app yet ($f) — /ai-sdlc:testdb, or: bash ai-sdlc/bin/sdlc testdb create $app$FLAG"; exit 3; }
    # Only an e2e server is tracked (`check`, `e2e up`). A one-off command (a script, a query; integration tests) ends: recording it left
    # `check` on a dead pid while the server still ran — G10 NOTREADY until `e2e down && e2e up`.
    if [ "$PURPOSE" = e2e ] && { [ "$SERVER" = 1 ] || is_start_cmd "$app" "$*"; }; then
      mkdir -p "$STATE" && printf '%s|%s\n' "$$" "$(date +%s)" > "$STATE/testdb-run.$app"
    fi
    set -a; . "./$f"; set +a   # shellcheck source=/dev/null
    echo "[sdlc testdb] $app runs on the $LABEL ($f): $*"
    cd "${RUN_DIR:-$(adir "$app")}" || exit 2
    exec "$@" ;;

  migrate)
    app="${1:?usage: testdb migrate <app> [--int]}"
    resolve "$app" || exit 3
    [ -f "$TEST_ENV" ] || { echo "$app: no $LABEL yet ($TEST_ENV) ⇒ bash ai-sdlc/bin/sdlc testdb create $app$FLAG"; exit 3; }
    env_points_here "$app" || exit 1
    safe_target || exit 1
    migrate_pending "$app" "$TEST_URL" "$TEST_DIRECT" "$LABEL" || exit 1
    exit 0 ;;

  check)
    rc=0; READY_ONLY=0; [ "${1:-}" = --ready ] && { READY_ONLY=1; shift; }   # --ready: e2e's readiness probe, called often — no row count
    apps="$*"; [ -z "$apps" ] && apps="${SDLC_TESTDB_APPS:-}"
    for app in $apps; do
      f="$(adir "$app")/$ENV_NAME"; f="${f#./}"
      if [ ! -f "$f" ]; then echo "$app: no test DB yet — /ai-sdlc:testdb"; rc=3; continue; fi
      pid="$(cut -d'|' -f1 "$STATE/testdb-run.$app" 2>/dev/null)"
      if alive "$pid"; then echo "$app: running on the test DB (pid $pid)"
      # no live record (a one-off `testdb run` before 0.19.1 overwrote it, or a second start lost the port), yet the server `e2e up` started
      # through `testdb run` still runs
      elif pid="$(up_server "$app")"; then echo "$app: running on the test DB (pid $pid, started by sdlc e2e up)"
      else echo "$app: not running on the test DB — stop the dev $app server, then: bash ai-sdlc/bin/sdlc testdb run $app -- $(start_cmd "$app") (another start command: run $app --server -- <it>)"; rc=3; fi
      [ "$READY_ONLY" = 1 ] || leak_warn "$app"
    done
    exit $rc ;;

  rows)
    app="${1:?usage: testdb rows <app> [--int]}"
    resolve "$app" || exit 3
    [ -f "$TEST_ENV" ] || { echo "$app: no $LABEL yet ($TEST_ENV) ⇒ bash ai-sdlc/bin/sdlc testdb create $app$FLAG"; exit 3; }
    if ! now="$(count_rows "$app")"; then
      echo "$app: cannot count the rows of the $LABEL (postgres only, through the app's @prisma/client; the env file must point at it)"; exit 3
    fi
    f="$(rows_file "$app")"
    if [ -f "$f" ]; then read -r b w < "$f"; echo "$app: $LABEL holds $now rows · $b right after the last create/refresh/reset ($(date -r "$w" '+%Y-%m-%d %H:%M' 2>/dev/null || date -d "@$w" '+%Y-%m-%d %H:%M' 2>/dev/null))"
    else echo "$app: $LABEL holds $now rows · no count from its create/refresh to compare with (recorded from 0.19 on: testdb refresh$FLAG records one)"; fi
    leak_warn "$app"
    exit 0 ;;

  refresh)
    app="${1:?usage: testdb refresh <app> [--int]}"
    resolve "$app" || exit 3
    [ -f "$TEST_ENV" ] || { echo "no $LABEL for $app yet — create it first"; exit 3; }
    env_points_here "$app" || exit 1
    safe_target || exit 1
    echo "$app: wiping the $LABEL $(U="$TEST_URL" url mask), then migrate + seed"
    if is_pg && tpl_resolve "$app" >/dev/null; then   # dropped, then created again by the migrations (see PG_ADMIN_JS: not migrate reset)
      out="$(pg_admin "$app" drop-test)" || { printf '%s\n' "$out"; exit 1; }
    else
      out="$(prisma_in "$app" "$TEST_URL" migrate reset --force --skip-generate --skip-seed 2>&1)" || { printf '%s\n' "$out" | mask_out | tail -10; exit 1; }
    fi
    migrate_seed "$app" || exit 1
    record_rows "$app"
    # the template `reset` copies holds the seed it was built with: the next reset builds it again from these migrations and this seed
    if [ "$PURPOSE" = e2e ] && is_pg && tpl_resolve "$app" >/dev/null; then
      out="$(pg_admin "$app" drop-template)"
      case $? in 0) echo "  dropped the template $TPL_NAME — the next reset builds it again" ;; 4) ;; *) echo "  WARN the template $TPL_NAME was not dropped: $out" ;; esac
    fi
    decision_log user "$LABEL wiped and re-seeded for $app"
    exit 0 ;;

  reset)
    app="${1:?usage: testdb reset <app>}"
    [ "$PURPOSE" = e2e ] || { echo "reset is for the e2e test DB — integration specs remove what they create (testdb refresh --int wipes that DB)"; exit 2; }
    resolve "$app" || exit 3
    is_pg || { echo "$app: reset copies a PostgreSQL template database — $PROVIDER has none; clean the test DB with testdb refresh $app"; exit 3; }
    [ -f "$TEST_ENV" ] || { echo "$app: no $LABEL yet ($TEST_ENV) ⇒ bash ai-sdlc/bin/sdlc testdb create $app"; exit 3; }
    env_points_here "$app" || exit 1
    safe_target || exit 1
    tpl_resolve "$app" || exit 1
    tpl_reset "$app" || exit 1
    record_rows "$app"
    exit 0 ;;

  *) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 2 ;;
esac
