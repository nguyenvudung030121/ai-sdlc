# Changelog

## 0.3.0 — 2026-10-15
Behavior specs, recorded lazily.
- `ai-sdlc/specs/<module>.md` (+ `index.md`): what the product does per module — `WHEN/THEN` and `RULE` lines, each with a source tag
  (`[user date]` · `[code path]` · `[task id]`), plus Open questions. Front matter: `status`, `paths` (code prefixes it covers), `updated`.
- `sdlc specs [paths]`, `specs new <module> <prefix>…`, `specs status|scaffold|confirm` (confirm is human-only, same guards as rules).
- New pipeline step 5 RECORD (LIGHT/FULL): save what the user told you, rules found in code and behavior the task changed, as draft. Not scanned up front.
- Authority order when sources disagree: user's instruction > confirmed spec > code today > draft spec.
- Gatekeeper: only confirmed specs can block; missing/unsourced records are INFO. G9 also checks spec `paths:` still exist. SessionStart prints a specs line.

## 0.2.0 — 2026-10-15
Per-project architecture/rules profile.
- `ai-sdlc/rules/` folder per project: `index.md`, `shared.md` (2+ apps), and per app `architecture` / `conventions` / `golden-files` / `testing`.
  Files carry `status: empty | draft | confirmed` — empty is ignored, draft is a hint, only confirmed is binding.
- `sdlc rules [paths]` (relevant files by touched app), `rules status`, `rules scaffold`, `rules confirm` (human-only).
- `init` fills the rules from the code (references/rules-scan.md): vertical-slice scan, golden files, conflicts asked to the user, drafts only.
- Hooks: agents cannot mark rules confirmed (Bash and Edit/Write guards); SessionStart prints a one-line rules summary.
- Gate G9: golden-file paths named in rules must still exist (warn).
- INTAKE, BUILD, dev, fixer and gatekeeper read/enforce the rules (gatekeeper blocks only on confirmed ones).
- Fix: the Bash guard judged branch rules by the session's cwd even for `cd <other repo> && git push` / `git -C <other repo>`;
  it now evaluates the repo the command really targets (outside any ai-sdlc project the branch/project rules are off).
- Known limit: the Bash guard matches the command text, so documentation containing a guarded phrase must be written with the
  file tools, not pasted into a shell command.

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
