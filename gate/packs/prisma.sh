# Pack: prisma — generated client is fresh (G0), migrations are append-only (G8); G8 WARNs on a new foreign key without an index and on a new table
# that the branch's approved DB design does not name (SDLC_DB_DESIGN=off: never).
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

_prisma_fk_noindex() { # <migrations dir> <added migration.sql…> → "Table.column" of each foreign key the added files introduce that no index, key or unique starts with
  local p pp py=""   # replays every migration in order (indexes dropped, tables and columns renamed); columns that only say who did it (createdById…) are left out
  for p in "${SDLC_PYTHON:-}" python3 python; do
    [ -n "$p" ] || continue
    pp="$(command -v "$p" 2>/dev/null || true)"
    case "$pp" in ""|*WindowsApps*) continue ;; esac
    py="$pp"; break
  done
  [ -n "$py" ] || return 0
  "$py" - "$@" <<'PY'
import glob, os, re, sys
root, added = sys.argv[1], {os.path.normpath(p) for p in sys.argv[2:]}
ID = r'(?:"?\w+"?\.)?"?(\w+)"?'
AUDIT = re.compile(r'^(created|updated|modified|deleted|uploaded|invited|approved|reviewed|granted|revoked|resolved|assigned)_?by(_?id)?$', re.I)
X = re.I | re.S
def first(cols):
    m = re.match(r'\s*"?(\w+)"?', cols)
    return m.group(1) if m else ""
idx, fks, new = {}, set(), []   # idx: name -> (table, leading column)
for f in sorted(glob.glob(os.path.join(root, "*", "migration.sql")), key=lambda p: (os.path.normpath(p) in added, p)):
    try: sql = open(f, encoding="utf-8", errors="replace").read()
    except OSError: continue
    is_new = os.path.normpath(f) in added
    sql = re.sub(r'--[^\n]*', '', re.sub(r'/\*.*?\*/', ' ', sql, flags=re.S))
    for n, st in enumerate(sql.split(";")):
        m = re.search(r'CREATE\s+(?:UNIQUE\s+)?INDEX\s+(?:CONCURRENTLY\s+)?(?:IF\s+NOT\s+EXISTS\s+)?"?(\w+)"?\s+ON\s+(?:ONLY\s+)?' + ID + r'\s*(?:USING\s+(\w+)\s*)?\(([^)]*)', st, X)
        if m:
            if (m.group(3) or "btree").lower() in ("btree", "hash"): idx[m.group(1)] = (m.group(2), first(m.group(4)))
            continue
        m = re.search(r'DROP\s+INDEX\s+(?:CONCURRENTLY\s+)?(?:IF\s+EXISTS\s+)?' + ID, st, X)
        if m: idx.pop(m.group(1), None); continue
        m = re.search(r'(CREATE|ALTER)\s+TABLE\s+(?:IF\s+(?:NOT\s+)?EXISTS\s+)?(?:ONLY\s+)?' + ID, st, X)
        if not m: continue
        t, body = m.group(2), st[m.end():]
        r = re.match(r'\s*RENAME\s+TO\s+"?(\w+)"?', body, X)
        if r:
            idx = {k: (r.group(1) if a == t else a, c) for k, (a, c) in idx.items()}
            fks = {(r.group(1) if a == t else a, c) for a, c in fks}; continue
        r = re.match(r'\s*RENAME\s+(?:COLUMN\s+)?"?(\w+)"?\s+TO\s+"?(\w+)"?', body, X)
        if r:
            ren = lambda a, c: (a, r.group(2) if (a, c) == (t, r.group(1)) else c)
            idx = {k: ren(*v) for k, v in idx.items()}; fks = {ren(*v) for v in fks}; continue
        for d in re.finditer(r'DROP\s+CONSTRAINT\s+(?:IF\s+EXISTS\s+)?"?(\w+)"?', body, X): idx.pop(d.group(1), None)
        for k in re.finditer(r'(?:CONSTRAINT\s+"?(\w+)"?\s+)?(?:PRIMARY\s+KEY|UNIQUE)\s*\(([^)]*)', body, X):
            idx[k.group(1) or f"{f}:{n}:{k.start()}"] = (t, first(k.group(2)))
        for k in re.finditer(r'(?:^|[(,])\s*"?(\w+)"?\s+[^,;]*?\b(?:PRIMARY\s+KEY|UNIQUE)\b(?!\s*\()', body, X):
            idx[f"{f}:{n}:c{k.start()}"] = (t, k.group(1))
        for k in re.finditer(r'FOREIGN\s+KEY\s*\(([^)]*)', body, X):
            key = (t, first(k.group(1)))
            if is_new and key not in fks and key not in new and not AUDIT.match(key[1]): new.append(key)
            fks.add(key)
have = set(idx.values())
miss = [f"{t}.{c}" for t, c in new if (t, c) not in have]
if miss: print(", ".join(miss[:8]) + (f" (+{len(miss) - 8} more)" if len(miss) > 8 else ""))
PY
}

_prisma_undesigned() { # <added migration.sql…> → why the new tables lack an approved design ("" = none new, or all in it); implicit many-to-many tables (_AToB) do not count
  local tables t miss="" slug f
  tables="$(sed 's/--.*//' "$@" 2>/dev/null | grep -oiE 'CREATE TABLE[[:space:]]+(IF NOT EXISTS[[:space:]]+)?("?[A-Za-z0-9_]+"?\.)?"?[A-Za-z0-9_]+"?' \
    | sed -E 's/"//g; s/.*[[:space:].]//' | grep -vE '^(_|new_)' | sort -u)"
  [ -n "$tables" ] || return 0
  slug="${BRANCH:-$(git rev-parse --abbrev-ref HEAD 2>/dev/null)}"; f="ai-sdlc/tasks/${slug#"${SDLC_BRANCH_PREFIX:-feat/}"}/db-design.md"
  if [ ! -f "$f" ]; then printf '%s: no %s' "$(printf '%s\n' $tables | paste -sd, - | sed 's/,/, /g')" "$f"; return 0; fi
  grep -qiE '^Status:[[:space:]]*approved' "$f" || { printf '%s: %s is not approved yet' "$(printf '%s\n' $tables | paste -sd, - | sed 's/,/, /g')" "$f"; return 0; }
  for t in $tables; do grep -qwF -- "$t" "$f" || miss="$miss${miss:+, }$t"; done
  [ -n "$miss" ] && printf '%s: not in %s' "$miss" "$f"
  return 0
}

pack_prisma_migration() { # <app> <dir>
  local app="$1" dir="$2" schema mig changed added edited nofk nodes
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
  [ -n "$added" ] || return 0
  # shellcheck disable=SC2086
  [ "${SDLC_DB_DESIGN:-on}" = off ] || nodes="$(_prisma_undesigned $added)"
  [ -n "${nodes:-}" ] && warn "G8 ($app): new table without an approved DB design — $nodes ⇒ skills/run/references/db-design.md: design it with the user, or say in the hand-off why it needs none"
  # Postgres (unlike MySQL) does not index a foreign key: joins on it, and every delete of the parent row, scan the child table
  ! grep -qE '^[[:space:]]*provider[[:space:]]*=[[:space:]]*"mysql"' "$schema" || return 0
  # shellcheck disable=SC2086
  nofk="$(_prisma_fk_noindex "$mig" $added 2>/dev/null)"
  [ -n "$nofk" ] && warn "G8 ($app): new foreign key without an index that starts with it: $nofk ⇒ add @@index([<column>]) to the model, or say in the hand-off why the table stays small"
  return 0
}
