# Checklist: React / Next.js web

BLOCK if:
- Hook rules broken (conditional hooks, hooks in loops) or effect with missing deps causing stale data / infinite loops.
- Server-only code (secrets, DB) imported into a client component; `"use client"` boundary wrong.
- A fetch without loading / error / empty states on a screen the task changed.
- Unsanitized HTML (`dangerouslySetInnerHTML`, iframe without sandbox) from user/AI content.
- State duplicated between server data and local state so the UI shows stale values after save.

Flag:
- Effect doing work that belongs in an event handler; derived state stored in `useState`.
- List keys from array index on reorderable/removable lists.
- Large component (> ~300 lines) gaining more responsibilities — extract.
- Re-render hot spots: inline object/array props to memoized children, context value recreated every render.
- Next.js version-specific APIs: check `node_modules/next/dist/docs/` or the project's AGENTS.md before using an API from memory.
- UI library (MUI etc.): use the theme tokens/sx conventions already used nearby, not hard-coded colors/sizes.
