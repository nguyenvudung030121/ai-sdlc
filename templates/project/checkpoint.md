# Checkpoint: __NAME__

> Project-defined external / manual hand-off step (referenced by `SDLC_CHECKPOINTS` in `ai-sdlc/sdlc.config.sh`).
> When this checkpoint triggers, the agent tells the user **when to activate it**, **what to run**, and **what to report back** to continue.

## 1. Khi nào cần kích hoạt (When to activate)
- Area / paths: `<files or modules that require this external verification>`
- Stage: `VERIFY` / `HANDOFF` (after automated unit & integration gates are green)

## 2. Chuẩn bị / Môi trường ngoài (Prepare / Switch context)
- Switch to the external environment or workspace (for example, SIFT VM or `~/vhir/` — separate from your dev repo so hooks/sandboxes never collide):
  - `<command or step to open / enter the external tool>`

## 3. Các bước cần làm (What to do)
1. `<step 1 — exact command or UI action>`
2. `<step 2 — expected output or verification check>`

## 4. Làm xong thì làm gì tiếp (When done — what next)
- **If PASS:** Return to this AI-SDLC session and reply `"checkpoint __NAME__ pass"` to continue to Review / Hand-off / PR.
- **If FAIL:** Paste the error output (redacting any secrets/tokens) back into this session so the agent can diagnose and fix on the current feature branch.
