#!/usr/bin/env bash
# PreCompact: snapshot working state so the post-compact session can re-orient (read back by session-start.sh).
. "$(dirname "$0")/lib.sh"
hook_off COMPACT && exit 0
[ "$SDLC_ACTIVE" = 1 ] || exit 0
mkdir -p "$STATE_DIR" 2>/dev/null
{
  echo "- at: $(date '+%Y-%m-%d %H:%M') · branch: $BRANCH"
  [ -f "$STATE_DIR/last-gate" ] && read -r t mode fails < "$STATE_DIR/last-gate" && echo "- last gate: $mode · FAIL=$fails · $(date -r "$t" '+%H:%M' 2>/dev/null)"
  p="$(ls -t "$ROOT"/ai-sdlc/tasks/*/PROGRESS.md 2>/dev/null | head -1)"; [ -n "$p" ] && echo "- task progress file: ${p#"$ROOT"/}"
  echo "- uncommitted:"; git -C "$ROOT" status --short 2>/dev/null | head -12 | sed 's/^/    /'
} > "$STATE_DIR/precompact.md"
exit 0
