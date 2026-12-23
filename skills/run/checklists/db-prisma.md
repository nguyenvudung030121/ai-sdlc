# Checklist: database / Prisma / migrations

BLOCK if:
- `schema.prisma` changed without a new migration, or a committed migration was edited (G8 should catch it).
- The migration departs from the approved `db-design.md` of the branch (`sdlc review context` prints its path): a table, relation, delete rule, unique or index that is missing or different, with no logged decision.
- Breaking schema change done in one step (rename/drop column, NOT NULL without default on a table with rows) — needs expand → backfill → contract, or an explicit note that the table is empty/dev-only.
- `deleteMany`/`updateMany` without `where`, or with a `where` that can be empty from user input.
- Code relies on `updateMany` returning records (it returns `{ count }`), or on `@updatedAt` being set by `updateMany` (it isn't).
- Multi-write business operation without a transaction where partial failure leaves inconsistent data.
- Interactive `$transaction` doing slow work (network/AI calls) inside — default timeout 5 s.
- Lock order: a transaction that locks or updates several rows without a fixed order (`SELECT … ORDER BY id FOR UPDATE` first), or takes two tables in the opposite order to another code path —
  two requests deadlock (Postgres `40P01`, Prisma `P2034`). Name the other path in the finding.
- A database error caught inside an interactive `$transaction` and then more queries on the same `tx`: Postgres has already aborted it (`25P02`). Avoid the error
  (`createMany({ skipDuplicates: true })`, `ON CONFLICT`) or catch it outside and run the transaction again.
- Soft-deleted rows leaking through `findUnique`/`findFirst` without the soft-delete filter.
- `$queryRawUnsafe` / `$executeRawUnsafe` / `Prisma.raw` with interpolated input — use the tagged `$queryRaw` template.
- Money stored as `Float` — use `Decimal` or integer minor units (rounding errors).

Flag:
- N+1: query inside a loop over results — use `include`/`select` or `in` batching.
- Unbounded `findMany` on a growing table — paginate (cursor for feeds).
- New filter/sort column without an index; composite index order (equality first, then range). A new relation's foreign key without an index
  (Postgres does not index FK columns; with `relationMode = "prisma"` add `@@index`). G8 WARNs with the names; the index must start with that column.
- A filter no plain index can serve on a growing table: `contains` / `ILIKE '%x%'` (needs a `pg_trgm` GIN index), or a function around the column, `lower(email)`, `date(created_at)`
  (an expression index, or a range on the bare column).
- `CREATE INDEX` on a large live table blocks its writes while it builds: `CREATE INDEX CONCURRENTLY`, alone in its own migration.
- A new `PrismaClient` instance outside the project's shared one (each opens its own connection pool).
- `include` pulling whole relations where `select` of a few fields would do.
- Migration with data backfill: idempotent? safe to re-run? batched for large tables?
- Prisma errors (P2002 unique, P2025 not found) mapped to proper HTTP errors, not 500.
