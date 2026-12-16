#!/usr/bin/env bash
# PostToolUse(Edit|Write|MultiEdit): lint the edited file right away (G3, shifted left). Non-blocking.
HOOK_FILE_TOOL=1   # lib.sh takes the project from the edited file
. "$(dirname "$0")/lib.sh"
[ "$FOREIGN_WORKSPACE" = 1 ] && exit 0
night_audit "Edit" "${HOOK_FILE#"$ROOT"/}"
hook_off POSTLINT && exit 0
[ "$SDLC_ACTIVE" = 1 ] || exit 0
[ -f "$STATE_DIR/lint-mark" ] && touch "$STATE_DIR/lint-mark"   # this edit is linted here, so the Bash lint hook does not report it again
FILE="$HOOK_FILE"; [ -f "$FILE" ] || exit 0
case "$FILE" in "$ROOT"/*) REL="${FILE#"$ROOT"/}" ;; *) exit 0 ;; esac
for app in ${SDLC_APPS:-}; do
  eval "dir=\${APP_${app}_DIR:-$app}; cmd=\${APP_${app}_LINT:-}; re=\${APP_${app}_SRC_RE:-}"
  case "$cmd" in *"{files}"*) ;; *) continue ;; esac
  if [ "$dir" = "." ]; then rel="$REL"; else case "$REL" in "$dir"/*) rel="${REL#"$dir"/}" ;; *) continue ;; esac; fi
  [ -n "$re" ] && ! printf '%s' "$REL" | grep -qE "$re" && continue
  out="$(cd "$ROOT/$dir" && RUFF_OUTPUT_FORMAT=concise eval "${cmd//\{files\}/$rel}" 2>&1)" && exit 0
  add_context PostToolUse "[ai-sdlc] lint errors in $REL — fix them before moving on (gate G3 will fail otherwise):
$(printf '%s\n' "$out" | sed -e $'s/\x1b\\[[0-9;]*[A-Za-z]//g' | grep -v '^$' | head -25)"
  exit 0
done
exit 0
