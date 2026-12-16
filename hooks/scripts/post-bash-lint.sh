#!/usr/bin/env bash
# PostToolUse(Bash): lint the source files a shell command wrote — a python or node script, sed -i, a formatter — which the Edit/Write lint hook
# never sees (in real sessions about as many source edits went through Bash as through Edit/Write). Files changed since the last check
# (ai-sdlc/.state/lint-mark: SessionStart sets it, this hook and post-edit-lint move it); apps whose LINT takes {files}. Non-blocking.
. "$(dirname "$0")/lib.sh"
[ "$FOREIGN_WORKSPACE" = 1 ] && exit 0
_aud_cmd="$(jget tool_input.command)"; [ -z "$_aud_cmd" ] && _aud_cmd="$(jget tool_input.script)"; [ -z "$_aud_cmd" ] && _aud_cmd="$(jget toolCall.args.CommandLine)"
[ -n "$_aud_cmd" ] && night_audit "Bash" "$_aud_cmd"
hook_off POSTLINT && exit 0

lint_since_mark() { # the project in ROOT → the lint report for its files changed since the mark (nothing when clean); moves the mark
  local mark="$STATE_DIR/lint-mark" prev files f app dir cmd re rel list out rep=""
  [ "$SDLC_ACTIVE" = 1 ] && [ -n "$STATE_DIR" ] || return 0
  mkdir -p "$STATE_DIR" 2>/dev/null || return 0
  [ -f "$mark" ] || { touch "$mark"; return 0; }   # no mark yet (hooks installed mid-conversation): from now on
  prev="$mark.prev"; mv -f "$mark" "$prev" && touch "$mark"
  files="$(git -C "$ROOT" status --porcelain --untracked-files=all 2>/dev/null | sed 's/^...//; s/.* -> //' | while IFS= read -r f; do
             [ -f "$ROOT/$f" ] && [ -n "$(find "$ROOT/$f" -prune -newer "$prev" 2>/dev/null)" ] && printf '%s\n' "$f"; done)"
  rm -f "$prev"
  [ -n "$files" ] || return 0
  for app in ${SDLC_APPS:-}; do
    eval "dir=\${APP_${app}_DIR:-$app}; cmd=\${APP_${app}_LINT:-}; re=\${APP_${app}_SRC_RE:-}"
    case "$cmd" in *"{files}"*) ;; *) continue ;; esac
    list=""
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      [ -n "$re" ] && ! printf '%s' "$f" | grep -qE "$re" && continue
      if [ "$dir" = "." ]; then rel="$f"; else case "$f" in "$dir"/*) rel="${f#"$dir"/}" ;; *) continue ;; esac; fi
      list="$list $rel"
    done <<< "$files"
    [ -n "$list" ] || continue
    out="$(cd "$ROOT/$dir" && RUFF_OUTPUT_FORMAT=concise eval "${cmd//\{files\}/${list# }}" 2>&1)" && continue
    rep="$rep[ai-sdlc] $(proj_rel | sed 's|$|: |; s|^: $||')lint errors in what this command wrote ($([ "$dir" = . ] || printf '%s/: ' "$dir")${list# }) — fix them before moving on (gate G3 will fail otherwise):
$(printf '%s\n' "$out" | sed -e $'s/\x1b\\[[0-9;]*[A-Za-z]//g' | grep -v '^$' | head -25)
"
  done
  printf '%s' "$rep"
}

if [ "$SDLC_ACTIVE" = 1 ]; then rep="$(lint_since_mark)"
else   # a session opened above several projects: each one with its own mark and linters
  rep=""
  while IFS= read -r r; do [ -n "$r" ] && rep="$rep$(retarget "$r"; lint_since_mark)"; done <<< "$(child_projects)"
fi
[ -n "$rep" ] && add_context PostToolUse "${rep%$'\n'}"
exit 0
