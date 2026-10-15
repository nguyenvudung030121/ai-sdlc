---
status: empty
source: -
app: __APP__
---
# __APP__ — architecture

<!-- Facts proven by code, each with a path. Draft it by reading entry points and one full vertical slice. -->

## Stack
- <language, framework, key libraries with versions from the manifest>

## Layers and dependency direction
- <layer A → layer B → layer C; what may call what; where the boundary is enforced (lint rule, module visibility, convention)>

## Module map
| Area | Path | Responsibility |
|---|---|---|
| <e.g. feature "orders"> | `<path>` | <one line> |

## State / data flow
- <how data moves from source to UI or from request to response; where state lives>
