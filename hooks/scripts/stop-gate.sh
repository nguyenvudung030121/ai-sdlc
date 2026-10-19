#!/usr/bin/env bash
# Stop: (1) applicable e2e never attempted on the current code ⇒ block once; (2) code changed after the last gate run ⇒ ask once to run the gate.
. "$(dirname "$0")/lib.sh"
hook_off STOPGATE && exit 0
[ "$SDLC_ACTIVE" = 1 ] || exit 0
[ "$(jget stop_hook_active)" = "true" ] && exit 0
[ -n "$BRANCH" ] && is_protected "$BRANCH" && exit 0
mkdir -p "$STATE_DIR" 2>/dev/null

# (1) e2e — judged against the branch diff, so it also fires after the agent has committed.
# MISSING/STALE = never attempted on this code. NOTREADY/FAIL are valid places to stop (they were attempted and recorded).
if [ "${SDLC_E2E:-auto}" != off ] && [ -f "$CORE/gate/e2e.sh" ]; then
  es="$( (set -a; . "$ROOT/ai-sdlc/sdlc.config.sh"; set +a; cd "$ROOT" && bash "$CORE/gate/e2e.sh" status --machine) 2>/dev/null | awk -F'|' '$2=="MISSING"||$2=="STALE"{printf "%s(%s) ", $1, $2}')"
  if [ -n "$es" ]; then
    esig="$(printf '%s %s' "$es" "$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)$(git -C "$ROOT" status --porcelain 2>/dev/null | shasum | cut -c1-8)" | shasum | cut -c1-16)"
    if [ "$(cat "$STATE_DIR/stop-nag-e2e" 2>/dev/null)" != "$esig" ]; then
      printf '%s' "$esig" > "$STATE_DIR/stop-nag-e2e"
      R="[ai-sdlc] End-to-end tests apply to this change but were not run on the current code: $es. Run: bash ai-sdlc/bin/sdlc gate --full --e2e --quiet . If the environment is not ready and nothing can be started (sdlc e2e up), tell the user what to start or offer the waiver (sdlc e2e waive — the user approves it in a prompt). Never skip e2e silently." \
        emit '{"decision":"block","reason":os.environ["R"]}'
      exit 0
    fi
  fi
fi

# (1b) review — a source file changed and the gatekeeper has not reviewed exactly this code ⇒ block once. (MICRO = no source file touched, so it never gets here.)
if ! hook_off REVIEWNAG && [ -f "$CORE/bin/sdlc" ]; then
  if rn="$( (set -a; . "$ROOT/ai-sdlc/sdlc.config.sh"; set +a; cd "$ROOT" && bash "$CORE/bin/sdlc" review needed) 2>/dev/null)"; then
    rsig="$(printf '%s %s' "$rn" "$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)$(git -C "$ROOT" status --porcelain 2>/dev/null | shasum | cut -c1-8)" | shasum | cut -c1-16)"
    if [ "$(cat "$STATE_DIR/stop-nag-review" 2>/dev/null)" != "$rsig" ]; then
      printf '%s' "$rsig" > "$STATE_DIR/stop-nag-review"
      R="[ai-sdlc] $rn. Every source change gets one review before hand-off: run  bash ai-sdlc/bin/sdlc review tier  — 'self' (small, low-risk diff): check it against  sdlc checklist self-review  and record  sdlc review self \"<what you checked>\" ; 'gatekeeper': spawn the ai-sdlc:gatekeeper agent (it records its verdict). Changing a source file is never MICRO. After a BLOCK and a fix, the re-review covers only the delta." \
        emit '{"decision":"block","reason":os.environ["R"]}'
      exit 0
    fi
  fi
fi

# (2) gate staleness for uncommitted code
changed="$(git -C "$ROOT" status --porcelain --untracked-files=all 2>/dev/null | sed 's/^...//; s/.* -> //' | grep -vE '\.md$' || true)"
[ -z "$changed" ] && exit 0
newest=0
while IFS= read -r f; do t="$(mtime "$ROOT/$f")"; [ "$t" -gt "$newest" ] && newest="$t"; done <<< "$changed"
last=0; [ -f "$STATE_DIR/last-gate" ] && read -r last _ < "$STATE_DIR/last-gate"
[ "$newest" -le "${last:-0}" ] && exit 0
sig="$(printf '%s %s' "$changed" "$newest" | shasum | cut -c1-16)"
[ "$(cat "$STATE_DIR/stop-nag" 2>/dev/null)" = "$sig" ] && exit 0
printf '%s' "$sig" > "$STATE_DIR/stop-nag"
n="$(printf '%s\n' "$changed" | grep -c .)"
R="[ai-sdlc] $n code file(s) changed after the last gate run. If this unit of work is finished, run: bash ai-sdlc/bin/sdlc gate --fast --quiet (or --full before hand-off) and report the result. If work is still in progress, say so in one line and stop." \
  emit '{"decision":"block","reason":os.environ["R"]}'
