#!/usr/bin/env bash
# PreCompact: snapshot working state so the post-compact session can re-orient (read back by session-start.sh).
. "$(dirname "$0")/lib.sh"
hook_off COMPACT && exit 0
snapshot() { # of the project in ROOT, into its own state
  mkdir -p "$STATE_DIR" 2>/dev/null
  {
    echo "- at: $(date '+%Y-%m-%d %H:%M') · branch: $BRANCH"
    [ -f "$STATE_DIR/last-gate" ] && read -r t mode fails < "$STATE_DIR/last-gate" && echo "- last gate: $mode · FAIL=$fails · $(hhmm "$t")"
    p="$(ls -t "$ROOT"/ai-sdlc/tasks/*/PROGRESS.md 2>/dev/null | head -1)"; [ -n "$p" ] && echo "- task progress file: ${p#"$ROOT"/}"
    lp="$STATE_DIR/progress.$(printf '%s' "$BRANCH" | tr '/' '_').md"
    [ -f "$lp" ] && ! grep -qE 'Run-state:[[:space:]]*DONE' "$lp" 2>/dev/null \
      && echo "- light progress: $(grep -m1 -E '^- Step:' "$lp" | sed 's/^- //') · $(grep -m1 -E '^- Plan:' "$lp" | sed 's/^- Plan: //')"
    echo "- uncommitted:"; git -C "$ROOT" status --short 2>/dev/null | head -12 | sed 's/^/    /'
  } > "$STATE_DIR/precompact.md"
}
if [ "$SDLC_ACTIVE" = 1 ]; then snapshot; exit 0; fi
# A session opened above several projects: one snapshot per project.
while IFS= read -r r; do
  [ -n "$r" ] && (retarget "$r"; snapshot)
done <<< "$(child_projects)"
exit 0
