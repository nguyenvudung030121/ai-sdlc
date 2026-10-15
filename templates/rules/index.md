---
status: empty
source: -
---
# Rules index — __PROJECT_NAME__

<!--
How agents use this folder: `bash ai-sdlc/bin/sdlc rules` prints only the files relevant to the code being changed.
Status in each file's front matter: empty (ignored) · draft (hint, verify against golden files) · confirmed (binding).
Only the user marks files confirmed. Keep every file under ~1.5 KB: facts + file paths, not essays.
Decisions / "never do X" / traps belong in ai-sdlc/project.md, not here.
-->

## Overview (5 lines max)
- System: <what it is>
- Apps: <app — stack — role>
- How apps talk: <see shared.md>
- Architecture style: <e.g. layered modules / clean architecture / MVVM>

## Files
| File | Contents |
|---|---|
| `shared.md` | how apps talk to each other (only with 2+ apps) |
| `<app>/architecture.md` | layers, dependency direction, module map |
| `<app>/conventions.md` | naming, file placement, error handling, libraries |
| `<app>/golden-files.md` | exemplar files to imitate, per kind of code |
| `<app>/testing.md` | runner, where tests live, mocking style |
