# Checklist: database / Prisma / migrations

BLOCK if:
- `schema.prisma` changed without a new migration, or a committed migration was edited (G8 should catch it).
- Breaking schema change done in one step (rename/drop column, NOT NULL without default on a table with rows) — needs expand → backfill → contract, or an explicit note that the table is empty/dev-only.
- `deleteMany`/`updateMany` without `where`, or with a `where` that can be empty from user input.
- Code relies on `updateMany` returning records (it returns `{ count }`), or on `@updatedAt` being set by `updateMany` (it isn't).
- Multi-write business operation without a transaction where partial failure leaves inconsistent data.
- Interactive `$transaction` doing slow work (network/AI calls) inside — default timeout 5 s.
- Soft-deleted rows leaking through `findUnique`/`findFirst` without the soft-delete filter.
- `$queryRawUnsafe` / `$executeRawUnsafe` / `Prisma.raw` with interpolated input — use the tagged `$queryRaw` template.
- Money stored as `Float` — use `Decimal` or integer minor units (rounding errors).

Flag:
- N+1: query inside a loop over results — use `include`/`select` or `in` batching.
- Unbounded `findMany` on a growing table — paginate (cursor for feeds).
- New filter/sort column without an index; composite index order (equality first, then range). A new relation's foreign key without an index
  (Postgres does not index FK columns; with `relationMode = "prisma"` add `@@index`).
- A new `PrismaClient` instance outside the project's shared one (each opens its own connection pool).
- `include` pulling whole relations where `select` of a few fields would do.
- Migration with data backfill: idempotent? safe to re-run? batched for large tables?
- Prisma errors (P2002 unique, P2025 not found) mapped to proper HTTP errors, not 500.
