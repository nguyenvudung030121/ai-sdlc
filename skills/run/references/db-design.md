# Database design — before the migration is written

**When:** the task adds a table or a relation, changes a column's type, nullability or uniqueness, or splits, merges or moves data. LIGHT and FULL alike.
**Not when:** a nullable column nothing filters by, or an index alone. The user already laid the table out ⇒ no second stop: check it against step 4, say what you would change, write the file (step 7), go on.

A wrong table is cheap on paper and expensive once rows, code and old app versions depend on it.

1. **Read what is there.** The models you will touch and their neighbours (a large schema: `ai-sdlc:scout` returns those models and who queries them). Take from them, and keep:
   id type, naming and `@map`, timestamp type, money type, soft delete, tenant column, enum or text for states. The project's convention beats any general advice, this file included.
   Look for a table that already holds this data: extend it before adding one.
2. **Queries before tables.** List every read and write the task needs: which screen, job or endpoint · filter · sort and limit · how many rows after a year · how often.
   A query you cannot name is a table or an index you do not need yet.
3. **Ask what the code cannot tell you** — one round, at most 4 questions, each with the option you recommend: how much data · what happens to the children when the parent is deleted ·
   what must never be there twice · whether the old value must stay readable (history) · who may see a row.
4. **Decide:**
   - **Rules live in the database** where it can hold them: `NOT NULL`, unique, foreign key, check. An "is it already there?" query in code loses to two requests at once.
   - **Delete rule written for every relation** (`onDelete`), not left to the default. Cascade only where the child means nothing without its parent; never onto money, audit or history.
   - **Soft delete + unique:** a plain unique also counts deleted rows, so the same email or code can never be used again. Use a unique index `WHERE "deletedAt" IS NULL` (raw SQL in the migration when the ORM cannot write it).
     A unique column that can be NULL lets any number of NULL rows in.
   - **An index per query in step 2**, equality columns first, then the range or sort; every foreign key leads one. `contains` search needs a trigram index. No query, no index: each one slows every write.
   - **Rows two requests can change at once** (balance, stock, counter, status): say what protects them — a unique key, an atomic update, a version column, a row lock — and the one order in which tables and rows are locked.
   - A state that keeps gaining values, or needs its own label or order, is a lookup table or text + check. JSON only for data nobody filters, joins or validates. A `type` + `id` pair has no foreign key: say why it is worth it.
   - Totals and copies are computed until a measurement says otherwise; a stored copy names who keeps it right. A snapshot (the price at the time of sale) is not a copy: store it.
5. **Migration:** what existing rows get · expand → backfill in batches → contract when old code or an old app still runs · what locks a large live table (a plain `CREATE INDEX`, a type change, a validated constraint) ·
   the way back. A new enum value cannot be used in the transaction that adds it: a separate migration.
6. **Show the user, at most 25 lines, in their language:** each table and what one row means · relations with their delete rule · what the database refuses · decisions with "instead of" · open questions.
   **Stop and wait for the ok, at LIGHT too.** Night run: a design inside the approved `plan.md` is the ok; without one leave the table out and `sdlc log ask`.
7. **After the ok, before the migration:** write `ai-sdlc/tasks/<branch without prefix>/db-design.md` from `$SDLC_CORE/templates/task/db-design.md` with `Status: approved <date>`
   (with the Write tool: a shell heredoc whose "way back" names a table to drop is stopped as destructive SQL), then `sdlc log user "DB design approved: <tables>"`.
   A LIGHT task gets the folder with this one file; that does not make it FULL. Use the table names of the database: G8 WARNs on a new table the approved design does not name, and the gatekeeper compares the migration with it.
   Give it to the `dev` agent. The build shows the design was wrong ⇒ change the file, tell the user what and why, and wait again when a table, relation or delete rule changes.
