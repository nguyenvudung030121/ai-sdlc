#!/usr/bin/env bash
# SessionStart: short, dynamic project state instead of large static docs.
. "$(dirname "$0")/lib.sh"
[ "$FOREIGN_WORKSPACE" = 1 ] && done_empty
hook_off SESSION && done_empty
L=""; add() { L="$L$1
"; }

# A session opened above several projects (two repos side by side): name them; each keeps its own branch, gate, review and PR.
if [ "$SDLC_ACTIVE" != 1 ]; then
  kids="$(child_projects)"; [ -z "$kids" ] && done_empty
  n=0; list=""; snaps=""; src="$(jget source)"
  while IFS= read -r r; do
    n=$((n + 1))
    ( retarget "$r"; session_mark; mkdir -p "$STATE_DIR" 2>/dev/null && touch "$STATE_DIR/lint-mark" )
    list="$list${list:+ · }$(retarget "$r"; pr="$(proj_rel)"
      if [ -n "$BRANCH" ] && is_protected "$BRANCH"; then printf '%s (branch %s, protected: edits blocked until %s<slug>)' "$pr" "$BRANCH" "${SDLC_BRANCH_PREFIX:-feat/}"
      else printf '%s (branch %s)' "$pr" "${BRANCH:-?}"; fi)"
    case "$src" in compact|compress)
      if [ -f "$r/ai-sdlc/.state/precompact.md" ]; then
        snaps="$snaps
${r#"$CWD"/}:
$(head -8 "$r/ai-sdlc/.state/precompact.md")"
      fi ;;
    esac
  done <<< "$kids"
  add "[ai-sdlc] This folder holds $n ai-sdlc projects, each with its own branch, gate, review and PR: $list."
  add "[ai-sdlc] A code change belongs to one project and goes through the ai-sdlc:run skill there: run git and its tools from inside it (cd <project> && bash ai-sdlc/bin/sdlc …) and name the project folder in every agent prompt. A change both need = one run per project, same ACs. For SRS analysis or planning, read each project's ai-sdlc/specs/index.md (when filled) before scanning code. Hooks judge each edit by the project holding the file."
  [ -n "$snaps" ] && add "[ai-sdlc] Context was compacted. Snapshots taken just before:$snaps"
  add_context SessionStart "$L"
  exit 0
fi
mkdir -p "$STATE_DIR" 2>/dev/null
session_mark
touch "$STATE_DIR/lint-mark" 2>/dev/null   # the Bash lint hook lints what changes from now on

add "[ai-sdlc] Code changes go through the ai-sdlc:run skill. Project rules: ai-sdlc/project.md. Tools: bash ai-sdlc/bin/sdlc <gate|rules|specs|e2e|status|doctor>."
if [ -n "$BRANCH" ] && is_protected "$BRANCH"; then
  add "[ai-sdlc] On protected branch '$BRANCH' — code edits are blocked until you create ${SDLC_BRANCH_PREFIX:-feat/}<slug>."
else
  add "[ai-sdlc] Branch: $BRANCH"
fi
case "${SDLC_TRACE_TAG:-off}" in warn|fail)
  add "[ai-sdlc] Test files you add or change carry the trace tag @<branch name without ${SDLC_BRANCH_PREFIX:-feat/}> in a comment (SDLC_TRACE_TAG=${SDLC_TRACE_TAG}: G1 checks it)." ;;
esac

if [ -d "$ROOT/ai-sdlc/rules" ]; then
  sm="$(find "$ROOT/ai-sdlc/rules" -name '*.md' | while IFS= read -r f; do awk 'NR==1&&$0!="---"{exit} NR>1&&$0=="---"{exit} /^status:/{print $2; exit}' "$f"; done | sort | uniq -c | awk '{printf "%s %s, ", $1, $2}')"
  add "[ai-sdlc] Rules: ${sm%, } — before coding run: bash ai-sdlc/bin/sdlc rules <paths>"
fi

if [ -d "$ROOT/ai-sdlc/specs" ]; then
  ns="$(find "$ROOT/ai-sdlc/specs" -name '*.md' ! -name index.md | wc -l | tr -d ' ')"
  nf="$(find "$ROOT/ai-sdlc/specs" -name '*.md' ! -name index.md | while IFS= read -r f; do awk 'NR==1&&$0!="---"{exit} NR>1&&$0=="---"{exit} /^status:[[:space:]]*(draft|confirmed)/{print 1; exit}' "$f"; done | wc -l | tr -d ' ')"
  if [ "${nf:-0}" -gt 0 ]; then
    add "[ai-sdlc] Specs: $nf module spec(s) — for SRS analysis, planning, business Q&A, or when unsure which files a feature touches, read ai-sdlc/specs/index.md and matching module specs first to map rules & paths:, then verify in code (bash ai-sdlc/bin/sdlc specs <paths>); record what you learn (draft) before hand-off."
  else
    add "[ai-sdlc] Specs: $ns module spec(s) (0 filled) — read the code and record what you learn (draft) before hand-off: bash ai-sdlc/bin/sdlc specs <paths>."
  fi
fi

# G0 quick check: reuse the gate packs, collect only failures.
G0=""
ok() { :; }; skip() { :; }; warn() { G0="$G0 · $*"; }; bad() { G0="$G0 · $*"; }
for p in "$CORE"/gate/packs/*.sh; do . "$p"; done   # shellcheck source=/dev/null
( cd "$ROOT" || exit 0
  for app in ${SDLC_APPS:-}; do eval "dir=\${APP_${app}_DIR:-$app}; packs=\${APP_${app}_PACKS:-}"
    for pk in $packs; do type "pack_${pk}_env" >/dev/null 2>&1 && "pack_${pk}_env" "$app" "$dir"; done
  done; printf '%s' "$G0" ) > "$STATE_DIR/g0" 2>/dev/null
G0="$(cat "$STATE_DIR/g0" 2>/dev/null)"
[ -n "$G0" ] && add "[ai-sdlc] G0 ENV is red${G0} — fix the environment before trusting any type/lint/test error."
fc_warn="$(foreign_global_claude_conflict || true)"
[ -n "$fc_warn" ] && add "[ai-sdlc] WARN $fc_warn"

# Team-owned files excluded from auto-load: report once when they change.
for f in ${SDLC_WATCH_FILES:-}; do
  [ -f "$ROOT/$f" ] || continue
  key="$STATE_DIR/watch-$(printf '%s' "$f" | tr '/.' '__')"
  now="$(git -C "$ROOT" hash-object "$f" 2>/dev/null)"
  prev="$(cat "$key" 2>/dev/null || true)"
  [ -n "$prev" ] && [ "$prev" != "$now" ] && add "[ai-sdlc] $f changed since last session (not auto-loaded). Skim: git log -p -3 -- $f — tell the user if a rule there affects current work."
  printf '%s' "$now" > "$key"
done

newest=""
for cand in $(ls -t "$STATE_DIR"/progress.*.md "$ROOT"/ai-sdlc/tasks/*/PROGRESS.md 2>/dev/null); do
  grep -qE 'Run-state:[[:space:]`]*DONE' "$cand" 2>/dev/null && continue
  newest="$cand"; break
done
if [ -n "$newest" ] && [ $(( $(date +%s) - $(mtime "$newest") )) -lt 259200 ]; then
  case "$newest" in
    */ai-sdlc/.state/progress.*.md)
      pbr="$(grep -m1 -E '^- Branch:' "$newest" | sed 's/^- Branch: *//')"
      pst="$(grep -m1 -E '^- Step:' "$newest" | sed 's/^- Step: *//')"
      ppl="$(grep -m1 -E '^- Plan:' "$newest" | sed 's/^- Plan: *//')"
      add "[ai-sdlc] Active LIGHT task on ${pbr:-$BRANCH} (step ${pst:-?}): $ppl — on 'resume', run  bash ai-sdlc/bin/sdlc progress  and verify its state with git before continuing." ;;
    *)
      add "[ai-sdlc] Recently active task: ${newest#"$ROOT"/} — on 'resume', verify its state with git before continuing." ;;
  esac
fi

case "$(jget source)" in compact|compress)
  if [ -f "$STATE_DIR/precompact.md" ]; then
    add "[ai-sdlc] Context was compacted. Snapshot taken just before:
$(head -20 "$STATE_DIR/precompact.md")"
  fi ;;
esac
add_context SessionStart "$L"
