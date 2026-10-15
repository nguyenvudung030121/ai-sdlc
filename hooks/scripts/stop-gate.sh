#!/usr/bin/env bash
# Stop: if code changed after the last gate run, ask once (per change-set) to run the gate before finishing.
. "$(dirname "$0")/lib.sh"
hook_off STOPGATE && exit 0
[ "$SDLC_ACTIVE" = 1 ] || exit 0
[ "$(jget stop_hook_active)" = "true" ] && exit 0
[ -n "$BRANCH" ] && is_protected "$BRANCH" && exit 0
changed="$(git -C "$ROOT" status --porcelain --untracked-files=all 2>/dev/null | sed 's/^...//; s/.* -> //' | grep -vE '\.md$' || true)"
[ -z "$changed" ] && exit 0
newest=0
while IFS= read -r f; do t="$(mtime "$ROOT/$f")"; [ "$t" -gt "$newest" ] && newest="$t"; done <<< "$changed"
last=0; [ -f "$STATE_DIR/last-gate" ] && read -r last _ < "$STATE_DIR/last-gate"
[ "$newest" -le "${last:-0}" ] && exit 0
mkdir -p "$STATE_DIR" 2>/dev/null
sig="$(printf '%s %s' "$changed" "$newest" | shasum | cut -c1-16)"
[ "$(cat "$STATE_DIR/stop-nag" 2>/dev/null)" = "$sig" ] && exit 0
printf '%s' "$sig" > "$STATE_DIR/stop-nag"
n="$(printf '%s\n' "$changed" | grep -c .)"
R="[ai-sdlc] $n code file(s) changed after the last gate run. If this unit of work is finished, run: bash ai-sdlc/bin/sdlc gate --fast --quiet (or --full before hand-off) and report the result. If work is still in progress, say so in one line and stop." \
  emit '{"decision":"block","reason":os.environ["R"]}'
