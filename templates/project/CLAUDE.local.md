# __PROJECT_NAME__ — local agent map (not committed)

<!-- Keep this file short: it loads every session. Details live in ai-sdlc/project.md and are read on demand. -->

## Repo map
- <app dir> — <stack> — run: `<command>`
- Docs: <paths> — may be stale; verify in code before relying on them.

## Workflow
- Any code change: follow the **ai-sdlc:run** skill. Decisions/guardrails: `ai-sdlc/project.md`. How the code is built: `bash ai-sdlc/bin/sdlc rules <paths>`.
- Tools: `bash ai-sdlc/bin/sdlc gate --full --quiet` · `sdlc status` · `sdlc doctor` · `sdlc checklist <name>`.
- Hooks enforce branch/secret/destructive-command rules — read a denial's reason and comply.
- Reply to the user in <language>; write code, tests and commit messages in English.
