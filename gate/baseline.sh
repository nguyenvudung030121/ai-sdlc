#!/usr/bin/env bash
# The numbers G4/G5 ratchet against (ai-sdlc/baseline.env) — measured by the tools, never typed in.
#   baseline.sh show                       each app's baseline keys, the missing ones, the last whole-suite time
#   baseline.sh init [--accept] [app ...]  measure what the file lacks with the gate's own commands and counters (gate/measure.sh): each app's
#                                          TYPECHECK and its whole TEST suite (timed, like a whole gate run). Writes the missing keys:
#                                          a clean result (0 type errors, 0 failing tests, the passed count as floor) at once; existing debt
#                                          (errors or failing tests above 0) only with --accept — the user's call (the Bash hook asks), logged.
#                                          Keys already in the file are never changed here: gate --update-baseline tightens them,
#                                          the user's gate --reset-baseline loosens them. G0 red ⇒ nothing is measured or written.
# Exit: 0 every missing key written (or none missing) · 1 G0 red, a run that measured nothing, or debt left unwritten · 2 usage/config error
# Bash 3.2 compatible.
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not inside a git repo"; exit 2; }
cd "$ROOT" || exit 2
CONFIG="${SDLC_CONFIG:-ai-sdlc/sdlc.config.sh}"
[ -f "$CONFIG" ] || { echo "missing $CONFIG — run the ai-sdlc:init skill first"; exit 2; }
# shellcheck source=/dev/null
. "$CONFIG"
CORE="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
. "$CORE/gate/measure.sh"
# shellcheck source=/dev/null
. "$CORE/gate/decisions.sh"
BASELINE_FILE="${SDLC_BASELINE_FILE:-ai-sdlc/baseline.env}"
STATE_DIR="ai-sdlc/.state"
# shellcheck source=/dev/null
[ -f "$BASELINE_FILE" ] && . "$BASELINE_FILE"

FAILS=0
ok()   { printf '[ OK ]   %s\n' "$*"; }
bad()  { printf '[ FAIL ] %s\n' "$*"; FAILS=$((FAILS+1)); }
warn() { printf '[ WARN ] %s\n' "$*"; }
skip() { printf '[ SKIP ] %s\n' "$*"; }
appvar() { eval "printf '%s' \"\${APP_$1_$2:-}\""; }
basevar() { eval "printf '%s' \"\${BASELINE_$1_$2:-}\""; }
app_dir() { local d; d="$(appvar "$1" DIR)"; printf '%s' "${d:-$1}"; }
FILES=""; MERGE_BASE=""   # the packs' G8 functions read these; only their G0 functions run here
for p in "$CORE"/gate/packs/*.sh; do . "$p"; done   # shellcheck source=/dev/null

sub="${1:-show}"; shift || true
ACCEPT=0; APPS=""
for a in "$@"; do
  case "$a" in
    --accept) ACCEPT=1 ;;
    -*) echo "unknown flag: $a"; exit 2 ;;
    *) case " ${SDLC_APPS:-} " in *" $a "*) APPS="$APPS $a" ;; *) echo "unknown app: $a (SDLC_APPS: ${SDLC_APPS:-none})"; exit 2 ;; esac ;;
  esac
done
APPS="${APPS:-${SDLC_APPS:-}}"
[ -n "${APPS// /}" ] || { echo "no apps in SDLC_APPS"; exit 2; }

if [ "$sub" = show ]; then
  for app in $APPS; do
    line=""
    for k in TYPECHECK TEST_FAILED TEST_PASSED; do v="$(basevar "$k" "$app")"; line="$line ${k}=${v:-—}"; done
    st=""; [ -f "$STATE_DIR/suite-time-$app" ] && st=" · whole suite $(awk '{print $1; exit}' "$STATE_DIR/suite-time-$app")s"
    printf '%-10s%s%s\n' "$app" "$line" "$st"
  done
  exit 0
fi
[ "$sub" = init ] || { echo "usage: sdlc baseline show | init [--accept] [app ...]"; exit 2; }

printf '\n── G0 ENV — a baseline is measured only on a working environment\n'
G0_BAD=0
for app in $APPS; do
  for pack in $(appvar "$app" PACKS); do
    fn="pack_${pack}_env"; type "$fn" >/dev/null 2>&1 && { "$fn" "$app" "$(app_dir "$app")" || G0_BAD=1; }
  done
done
[ "$G0_BAD" = 1 ] && { echo "G0 is red: fix the environment, then run  bash ai-sdlc/bin/sdlc baseline init  again — nothing measured, nothing written."; exit 1; }

WRITE=""; HELD=""
keep()  { WRITE="$WRITE $1=$2"; }   # clean: written now
hold()  { HELD="$HELD $1=$2"; }     # existing debt: written only with --accept
show_errors() { # <log> <err_re> → the first error lines, so environment failures (a missing config file, an SDK) are seen before anything is recorded
  if [ -n "$2" ]; then strip_ansi < "$1" | grep -E "$2" | head -5; else strip_ansi < "$1" | tail -5; fi | cut -c1-240 | sed 's/^/        ↳ /'
}

for app in $APPS; do
  d="$(app_dir "$app")"
  printf '\n── %s (%s)\n' "$app" "$d"
  cmd="$(appvar "$app" TYPECHECK)"
  if [ -z "$cmd" ]; then skip "typecheck ($app): no TYPECHECK configured"
  elif [ -n "$(basevar TYPECHECK "$app")" ]; then skip "typecheck ($app): BASELINE_TYPECHECK_$app=$(basevar TYPECHECK "$app") kept"
  else
    LOG="/tmp/sdlc-baseline-typecheck-$app.log"; T0="$(date +%s)"
    (cd "$d" && eval "$cmd" >"$LOG" 2>&1); RC=$?
    re="$(appvar "$app" TYPECHECK_ERR_RE)"; N="$(type_err_count "$re" "$LOG" "$RC")"
    if [ "$N" = 0 ]; then ok "typecheck ($app): 0 errors ($(( $(date +%s) - T0 ))s)"; keep "BASELINE_TYPECHECK_$app" 0
      [ "$RC" = 0 ] || warn "typecheck ($app): exited $RC with no line matching TYPECHECK_ERR_RE — check $LOG"
    else warn "typecheck ($app): $N error line(s), exit $RC — $LOG"; show_errors "$LOG" "$re"; hold "BASELINE_TYPECHECK_$app" "$N"; fi
  fi

  cmd="$(appvar "$app" TEST)"; parser="$(appvar "$app" TEST_PARSER)"
  bf="$(basevar TEST_FAILED "$app")"; bp="$(basevar TEST_PASSED "$app")"
  if [ -z "$cmd" ]; then skip "tests ($app): no TEST configured"; continue; fi
  case "${parser:-exit}" in exit) ;; *) [ -n "$bf" ] && [ -n "$bp" ] && { skip "tests ($app): BASELINE_TEST_FAILED_$app=$bf BASELINE_TEST_PASSED_$app=$bp kept"; continue; } ;; esac
  LOG="/tmp/sdlc-baseline-test-$app.log"; T0="$(date +%s)"
  (cd "$d" && eval "$cmd" >"$LOG" 2>&1); RC=$?
  secs=$(( $(date +%s) - T0 ))
  if [ "${parser:-exit}" = exit ]; then
    if [ "$RC" = 0 ]; then
      mkdir -p "$STATE_DIR" && printf '%s %s\n' "$secs" "$(date +%s)" > "$STATE_DIR/suite-time-$app"
      ok "tests ($app): whole suite passes (${secs}s) — TEST_PARSER=exit has no counts to record"
    else bad "tests ($app): whole suite fails (exit $RC, ${secs}s) — $LOG ⇒ TEST_PARSER=exit cannot tell old failures from new: every gate --full fails until it passes"
      show_errors "$LOG" ""; fi
    continue
  fi
  read -r F P <<< "$(parse_tests "$parser" "$LOG")"
  if [ "$F" = 0 ] && [ "$P" = "-" ] && [ "$RC" != 0 ]; then bad "tests ($app): runner exited $RC and printed no summary — $LOG"; show_errors "$LOG" ""; continue; fi
  if [ "$F" -gt 0 ] && [ "$P" = 0 ]; then
    bad "tests ($app): suite aborted with $F error(s) and 0 passed (${secs}s — likely collection/import or environment failure; baseline and suite time not recorded) — $LOG"
    show_errors "$LOG" ""
    continue
  fi
  mkdir -p "$STATE_DIR" && printf '%s %s\n' "$secs" "$(date +%s)" > "$STATE_DIR/suite-time-$app"   # read by G5 (SDLC_SUITE_BUDGET)
  ok "tests ($app): whole suite ${secs}s · $F failing · $P passed"
  [ -z "$bp" ] && [ "$P" != "-" ] && keep "BASELINE_TEST_PASSED_$app" "$P"   # a floor: the measured count is the strictest value
  if [ -z "$bf" ]; then if [ "$F" = 0 ]; then keep "BASELINE_TEST_FAILED_$app" 0; else warn "tests ($app): $F failing test(s) — $LOG"; hold "BASELINE_TEST_FAILED_$app" "$F"; fi; fi
done

put() { # <var> <value> — only keys the file lacks reach here
  [ -f "$BASELINE_FILE" ] || printf '%s\n' "# Measured by the sdlc tools (baseline init, gate --update-baseline, the user's --reset-baseline) — never edited by hand." > "$BASELINE_FILE"
  printf '%s=%s\n' "$1" "$2" >> "$BASELINE_FILE"; printf '        ↳ baseline: %s=%s\n' "$1" "$2"
}
at="$(git rev-parse --abbrev-ref HEAD 2>/dev/null)@$(git rev-parse --short HEAD 2>/dev/null)"
printf '\n── RESULT\n'
for kv in $WRITE; do put "${kv%%=*}" "${kv#*=}"; done
[ -n "$WRITE" ] && decision_log agent "baseline init on $at (measured clean):$WRITE"
if [ -n "$HELD" ]; then
  if [ "$ACCEPT" = 1 ]; then for kv in $HELD; do put "${kv%%=*}" "${kv#*=}"; done; decision_log user "baseline init on $at: existing debt accepted:$HELD"
  else
    echo "Not written — existing debt is the user's call:$HELD"
    echo "  If these errors are in the code (not the environment: a missing config file, SDK, simulator), the user accepts them as the starting point:"
    echo "  bash ai-sdlc/bin/sdlc baseline init --accept$( [ "$APPS" = "${SDLC_APPS:-}" ] || printf '%s' "$APPS")"
    FAILS=$((FAILS+1))
  fi
fi
[ -z "$WRITE$HELD" ] && [ "$FAILS" = 0 ] && echo "Nothing to write: every measurable key is already in $BASELINE_FILE."
[ "$FAILS" -gt 0 ] && exit 1
exit 0
