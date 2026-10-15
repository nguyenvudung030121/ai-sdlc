# Pack: prisma — generated client is fresh (G0) and migrations are append-only (G8).
# Config: PRISMA_SCHEMA (default <dir>/prisma/schema.prisma), PRISMA_MIGRATIONS (default <dir>/prisma/migrations)
_prisma_schema() { printf '%s' "${PRISMA_SCHEMA:-$1/prisma/schema.prisma}"; }
_prisma_migrations() { printf '%s' "${PRISMA_MIGRATIONS:-$1/prisma/migrations}"; }

pack_prisma_env() { # <app> <dir>
  local app="$1" dir="$2" schema client
  schema="$(_prisma_schema "$dir")"
  [ -f "$schema" ] || { skip "G0 ($app): no prisma schema at $schema"; return 0; }
  client="${PRISMA_CLIENT_STAMP:-$dir/node_modules/.prisma/client/index.d.ts}"
  if [ ! -f "$client" ]; then bad "G0 ($app): Prisma client not generated ⇒ cd $dir && npx prisma generate"; return 1; fi
  if [ "$schema" -nt "$client" ]; then bad "G0 ($app): schema.prisma newer than Prisma client ⇒ cd $dir && npx prisma generate"; return 1; fi
  ok "G0 ($app): Prisma client is fresh"
}

pack_prisma_migration() { # <app> <dir>
  local app="$1" dir="$2" schema mig changed added edited
  schema="$(_prisma_schema "$dir")"; mig="$(_prisma_migrations "$dir")"
  [ -f "$schema" ] || return 0
  changed="$(printf '%s\n' "$FILES" | grep -qxF "$schema" && echo 1 || echo 0)"
  added=""; edited=""
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    if [ -n "$MERGE_BASE" ] && git cat-file -e "$MERGE_BASE:$f" 2>/dev/null; then edited="$edited $f"; else added="$added $f"; fi
  done <<< "$(printf '%s\n' "$FILES" | grep -E "^$mig/.+/migration\.sql$" || true)"
  if [ -n "$edited" ]; then bad "G8 ($app): committed migration edited:$edited ⇒ create a NEW migration instead (prisma migrate dev --create-only)"
  elif [ "$changed" = 1 ] && [ -z "$added" ]; then bad "G8 ($app): schema.prisma changed without a new migration ⇒ cd $dir && npx prisma migrate dev --create-only --name <change>"
  elif [ "$changed" = 1 ]; then ok "G8 ($app): schema change ships migration(s):$added"
  else ok "G8 ($app): schema untouched"; fi
}
