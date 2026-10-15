# Changelog

## 0.1.0 — 2026-10-15
First version, extracted from the madison-workspace-tool AI-SDLC v1 and generalised.
- Router skill `run` with per-step references; levels MICRO / LIGHT / FULL.
- `init` skill with stack fingerprinting (Node/NestJS/Prisma/Next.js, Flutter, Android, iOS).
- Agents `dev`, `gatekeeper`, `fixer` (`model: inherit`).
- Gate engine G0–G8 driven by `ai-sdlc/sdlc.config.sh`; packs node, prisma, flutter, android, ios; `--quiet`, `--update-baseline`.
- Hooks: protected-branch edit guard, destructive/secret Bash guard, project deny list, immutable migrations,
  ratchet-only baseline, post-edit lint, SessionStart state + watched files, PreCompact snapshot, Stop gate reminder.
- 12 review checklists routed by diff path.
- Bitbucket PR client; PR/merge stage optional (`SDLC_PR`).
