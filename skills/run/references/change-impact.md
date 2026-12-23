# Impact analysis (FULL level, before BUILD; re-check after)

Answer with evidence from imports/calls/routes/schemas (`grep`, `git grep`, reading call sites) — never from directory names. Unproven ⇒ mark `unverified`.

1. **Code** — entry points, direct callers, downstream consumers, generated artifacts.
2. **Data** — schema, migrations, existing rows (backfill? defaults?), caches, serialized formats. A new table, relation or column rule ⇒ `db-design.md`.
3. **Interfaces** — API routes/DTOs, client wrappers, mobile app versions still in the field (they keep calling the old API).
4. **Tests** — which existing tests cover the affected paths; which new ones prove the change.
5. **Release** — deploy order (backend before clients), compatibility window, rollback steps, irreversible effects.

Record the answers in the task `index.md` §2. A breaking interface or data migration without a rollback/compat note is a blocker.

After implementation: compare `git diff --stat` with the plan; anything outside it is scope drift — explain or remove.
