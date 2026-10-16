# Checklist: React / Next.js web

BLOCK if:
- Hook rules broken (conditional hooks, hooks in loops) or effect with missing deps causing stale data / infinite loops.
- Server-only code (secrets, DB) imported into a client component; `"use client"` boundary wrong.
- A fetch without loading / error / empty states on a screen the task changed.
- Unsanitized HTML (`dangerouslySetInnerHTML`, iframe without sandbox) from user/AI content.
- State duplicated between server data and local state so the UI shows stale values after save.
- State mutated in place (`items.push(x); setItems(items)`) — no re-render, memoized children see no change.
- An effect that subscribes, sets an interval/listener or starts a fetch without cleanup (`return () => …`, `AbortController`).
- A user-supplied URL in `href`/`src` without a scheme check (`javascript:` / `data:` run code).
- A Server Action (`"use server"`) without input validation and the same auth check as the matching route — it is a public endpoint.
- A Server Component passing a whole record (hashes, tokens, internal fields) as props to a Client Component.

Flag:
- Effect doing work that belongs in an event handler; derived state stored in `useState`.
- List keys from array index on reorderable/removable lists.
- Large component (> ~300 lines) gaining more responsibilities — extract.
- `// eslint-disable-next-line react-hooks/exhaustive-deps` without a reason in the comment.
- Re-render hot spots: inline object/array props to memoized children, context value recreated every render.
- Next.js version-specific APIs: check `node_modules/next/dist/docs/` or the project's AGENTS.md before using an API from memory.
- UI library (MUI etc.): use the theme tokens/sx conventions already used nearby, not hard-coded colors/sizes.
