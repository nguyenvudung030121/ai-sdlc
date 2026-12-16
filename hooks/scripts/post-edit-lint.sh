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
  eval "dir=\${APP_${app}_DIR:-$app}; cmd=\${APP_${app}_LINT:-}; fcmd=\${APP_${app}_FORMAT:-}; re=\${APP_${app}_SRC_RE:-}"
  if [ "$dir" = "." ]; then rel="$REL"; else case "$REL" in "$dir"/*) rel="${REL#"$dir"/}" ;; *) continue ;; esac; fi
  [ -n "$re" ] && ! printf '%s' "$REL" | grep -qE "$re" && continue
  rep=""
  case "$cmd" in *"{files}"*)
    out="$(cd "$ROOT/$dir" && RUFF_OUTPUT_FORMAT=concise eval "${cmd//\{files\}/$rel}" 2>&1)" \
      || rep="${rep}[ai-sdlc] lint errors in $REL — fix them before moving on (gate G3 will fail otherwise):
$(printf '%s\n' "$out" | sed -e $'s/\x1b\\[[0-9;]*[A-Za-z]//g' | grep -v '^$' | head -25)
" ;;
  esac
  case "$fcmd" in *"{files}"*)
    fout="$(cd "$ROOT/$dir" && RUFF_OUTPUT_FORMAT=concise eval "${fcmd//\{files\}/$rel}" 2>&1)" \
      || rep="${rep}[ai-sdlc] format check failed in $REL — format it before moving on (gate G3 format will fail otherwise):
$(printf '%s\n' "$fout" | sed -e $'s/\x1b\\[[0-9;]*[A-Za-z]//g' | grep -v '^$' | head -10)
" ;;
  esac
  [ -n "$rep" ] && { add_context PostToolUse "${rep%$'\n'}"; exit 0; }
done
exit 0
