---
status: draft
source: recorded
paths: __PATHS__
docs: __DOCS__
updated: __DATE__
---
# __MODULE__ — behavior spec

<!--
Record only facts you can source. Each line ends with one tag:
  [user YYYY-MM-DD]  the user said it (request or answer)   ·  [code path]  read from the code, path as evidence
  [task T-xxxx]      decided/changed by a task              ·  none of these ⇒ it goes under Open questions
`docs:` lists repo documents (requirements, user stories) to read where the code is unclear — context, never the truth: the running code is.
Keep it focused: recorded while working ~2 KB; researched by /ai-sdlc:survey up to ~6 KB, a bigger module split by feature.
WHEN/THEN for behavior, RULE for always-true constraints. If you edit this file while it is `confirmed`, set `status: draft` — the user re-confirms.
-->

## Purpose
<one or two lines: what this module is for and who uses it>

## Features
### <feature name>
- WHEN <trigger> THEN <outcome> [source]
- RULE <always-true constraint or business rule> [source]

## Not supported / out of scope
- <thing that looks possible but is deliberately not done> [source]

## Open questions (unconfirmed — never treat as facts)
- <question> — seen <date>
