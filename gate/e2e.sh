#!/usr/bin/env bash
# End-to-end tests as an automatic step: decide what applies, check the environment, run, remember the result.
#   e2e.sh plan   [--machine] [path ...]   which apps' e2e apply to the changed files (or given paths) and which specs cover them
#   e2e.sh check  [--machine]              is the environment ready (servers answering, device/simulator present)
#   e2e.sh run                             check, then run the applicable e2e (writes ai-sdlc/.state/last-e2e)
#   e2e.sh status [--machine]              PASS | FAIL | STALE | MISSING | NOTREADY | NOSPEC | WAIVED | NA  per app
#   e2e.sh up                              start the apps' dev servers for e2e (APP_<id>_START, in the background; test-DB apps through `testdb run`)
#   e2e.sh down                            stop what `up` started
#   e2e.sh waive "<reason>"                the user's call (the Bash hook asks them): excuse this branch from e2e — logged in ai-sdlc/decisions.log
# Config (ai-sdlc/sdlc.config.sh):  SDLC_E2E=auto|off · SDLC_E2E_MAP="changed-file-regex|spec-path-prefix" lines ·
#   APP_<id>_E2E (command; "{files}" = specs relative to the app dir) · _E2E_RE (spec file regex) · _E2E_AFFECTS (source regex, default SRC_RE) ·
#   _E2E_URLS (must answer HTTP) · _E2E_CHECK (command, exit 0 = ready) · packs may add pack_<name>_e2e_check.
#   SDLC_E2E_START=agent|user (agent: `run` starts what is down with `up` first) · APP_<id>_START (command, run in the app dir) · _START_URL (answers once up) ·
#   SDLC_E2E_START_TIMEOUT (seconds, default 120).
# Exit: 0 ok · 1 e2e failed · 3 environment not ready · 4 no spec covers the change
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not inside a git repo"; exit 2; }
cd "$ROOT" || exit 2
CORE="$(cd "$(dirname "$0")/.." && pwd)"
STATE="ai-sdlc/.state"; mkdir -p "$STATE"; LAST="$STATE/last-e2e"; WAIVER="$STATE/e2e-waiver"
BASE="${SDLC_BASE_BRANCH:-main}"
for p in "$CORE"/gate/packs/*.sh; do . "$p"; done   # shellcheck source=/dev/null
. "$CORE/gate/decisions.sh"   # shellcheck source=/dev/null

sub="${1:-status}"; shift || true
MACHINE=0; PATHS=""
for a in "$@"; do case "$a" in --machine) MACHINE=1 ;; *) [ "$sub" = waive ] && PATHS="$PATHS $a" || PATHS="$PATHS
$a" ;; esac; done

ev() { eval "printf '%s' \"\${APP_$1_$2:-}\""; }
adir() { local d; d="$(ev "$1" DIR)"; printf '%s' "${d:-$1}"; }
in_app() { local d; d="$(adir "$1")"; [ "$d" = "." ] && return 0; case "$2" in "$d"/*) return 0 ;; esac; return 1; }
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }   # GNU first: GNU `stat -f` prints file-system info
branch() { git rev-parse --abbrev-ref HEAD; }

changed() {
  if [ -n "$(printf '%s' "$PATHS" | tr -d '[:space:]')" ]; then printf '%s\n' "$PATHS" | sed '/^$/d'; return; fi
  local base; base="$(git merge-base HEAD "$BASE" 2>/dev/null || true)"
  { [ -n "$base" ] && git diff --name-only --diff-filter=ACMR "$base"...HEAD; git diff --name-only --diff-filter=ACMR; git diff --cached --name-only --diff-filter=ACMR; git ls-files --others --exclude-standard; } 2>/dev/null \
    | grep -vE '^ai-sdlc/|\.md$' | sort -u
}
CHANGED="$(changed)"

map_targets() { # <file> → spec path prefixes mapped to a changed file
  local f="$1" line re t
  while IFS= read -r line; do
    case "$line" in *"|"*) ;; *) continue ;; esac
    re="${line%|*}"; t="${line##*|}"; re="$(printf '%s' "$re" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    [ -z "$re" ] && continue; case "$re" in \#*) continue ;; esac
    printf '%s\n' "$f" | grep -qE "$re" && printf '%s\n' "$t"
  done <<< "${SDLC_E2E_MAP:-}"
}

all_specs() { local re d; re="$(ev "$1" E2E_RE)"; d="$(adir "$1")"; [ -z "$re" ] && return 0
  if [ "$d" = "." ]; then git ls-files; else git ls-files "$d"; fi | grep -E "$re" || true; }

applicable() { # app → 0 when e2e should run for the current change
  local app="$1" cmd aff src re f t
  cmd="$(ev "$app" E2E)"; [ -z "$cmd" ] && return 1
  [ "${SDLC_E2E:-auto}" = off ] && return 1
  src="$(ev "$app" SRC_RE)"; aff="$(ev "$app" E2E_AFFECTS)"; aff="${aff:-$src}"; re="$(ev "$app" E2E_RE)"
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    if in_app "$app" "$f"; then
      { [ -n "$aff" ] && printf '%s\n' "$f" | grep -qE "$aff"; } && return 0
      { [ -n "$re" ] && printf '%s\n' "$f" | grep -qE "$re"; } && return 0
    fi
    for t in $(map_targets "$f"); do in_app "$app" "$t" && return 0; done
  done <<< "$CHANGED"
  return 1
}

specs_for() { # app → spec files (repo-relative) covering the change
  local app="$1" re f s sd t out="" specs
  re="$(ev "$app" E2E_RE)"; specs="$(all_specs "$app")"
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    if in_app "$app" "$f" && [ -n "$re" ] && printf '%s\n' "$f" | grep -qE "$re" && [ -f "$f" ]; then out="$out
$f"; continue; fi
    if in_app "$app" "$f"; then
      while IFS= read -r s; do [ -z "$s" ] && continue; sd="$(dirname "$s")"; case "$f" in "$sd"/*) out="$out
$s" ;; esac; done <<< "$specs"
    fi
    for t in $(map_targets "$f"); do
      while IFS= read -r s; do [ -z "$s" ] && continue; case "$s" in "$t"*) out="$out
$s" ;; esac; done <<< "$specs"
    done
  done <<< "$CHANGED"
  printf '%s\n' "$out" | sed '/^$/d' | sort -u
}

uses_files() { case "$(ev "$1" E2E)" in *"{files}"*) return 0 ;; esac; return 1; }

problems() { # app → lines describing what is not ready
  local app="$1" u code pack fn out chk d; d="$(adir "$app")"
  for u in $(ev "$app" E2E_URLS); do
    code="$(curl -s -o /dev/null -m 5 -w '%{http_code}' "$u" 2>/dev/null)"
    [ -z "$code" ] || [ "$code" = 000 ] && echo "no response from $u — start the server (or set E2E_BASE_URL / E2E_API_URL to the right address)"
  done
  for pack in $(ev "$app" PACKS); do fn="pack_${pack}_e2e_check"
    if type "$fn" >/dev/null 2>&1; then out="$("$fn" "$app" "$d" 2>&1)" || printf '%s\n' "$out"; fi
  done
  # dedicated test DB: the servers in SDLC_TESTDB_APPS must have been started with `sdlc testdb run` (same ports as dev, test DB)
  if [ "${SDLC_E2E_DB:-}" = dedicated ] && [ -n "${SDLC_TESTDB_APPS:-}" ]; then
    out="$(bash "$CORE/gate/testdb.sh" check 2>&1)" || printf '%s\n' "$out" | grep -v 'running on the test DB (pid'
  fi
  chk="$(ev "$app" E2E_CHECK)"
  [ -n "$chk" ] && { out="$(cd "$d" && eval "$chk" 2>&1)" || printf 'check failed (%s)%s\n' "$chk" "${out:+: $out}"; }
  return 0
}

record() { printf '%s|%s|%s|%s\n' "$(date +%s)" "$1" "$2" "$(printf '%s' "$3" | tr '\n' ' ')" >> "$LAST"; }

waived() { [ -f "$WAIVER" ] || return 1; local b r; b="$(cut -d'|' -f1 "$WAIVER")"; r="$(cut -d'|' -f2 "$WAIVER")"; [ "$b" = "$(branch)" ] && { printf '%s' "$r"; return 0; }; return 1; }

status_of() { # app → "STATE|detail"
  local app="$1" specs rec ep st last="" f t newest=0 m r
  applicable "$app" || { echo "NA|e2e not applicable to this change"; return; }
  r="$(waived)" && { echo "WAIVED|$r"; return; }
  if uses_files "$app"; then specs="$(specs_for "$app")"; [ -z "$specs" ] && { echo "NOSPEC|no e2e spec covers the changed files"; return; }; fi
  rec="$(awk -F'|' -v a="$app" '$2==a{l=$0} END{print l}' "$LAST" 2>/dev/null)"
  [ -z "$rec" ] && { echo "MISSING|e2e not run yet"; return; }
  ep="$(printf '%s' "$rec" | cut -d'|' -f1)"; st="$(printf '%s' "$rec" | cut -d'|' -f3)"
  case "$st" in
    PASS)
      while IFS= read -r f; do [ -z "$f" ] && continue; [ -f "$f" ] || continue; m="$(mtime "$f")"; [ "$m" -gt "$newest" ] && newest="$m"; done <<< "$CHANGED"
      if [ "$newest" -gt "$ep" ]; then echo "STALE|files changed after the last passing e2e run"; else echo "PASS|$(printf '%s' "$rec" | cut -d'|' -f4)"; fi ;;
    FAIL) echo "FAIL|$(printf '%s' "$rec" | cut -d'|' -f4)" ;;
    NOTREADY) echo "NOTREADY|$(printf '%s' "$rec" | cut -d'|' -f4)" ;;
    *) echo "MISSING|e2e not run yet" ;;
  esac
}

apps_with_e2e() { local a; for a in ${SDLC_APPS:-}; do [ -n "$(ev "$a" E2E)" ] && echo "$a"; done; }
start_apps() { local a; for a in ${SDLC_APPS:-}; do [ -n "$(ev "$a" START)" ] && echo "$a"; done; }
answers() { local code; code="$(curl -s -o /dev/null -m 3 -w '%{http_code}' "$1" 2>/dev/null)"; [ -n "$code" ] && [ "$code" != 000 ]; }
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null && ! ps -o stat= -p "$1" 2>/dev/null | grep -q '^Z'; }   # a killed, not yet reaped process is not alive
on_testdb() { [ "${SDLC_E2E_DB:-}" = dedicated ] && case " ${SDLC_TESTDB_APPS:-} " in *" $1 "*) return 0 ;; esac; return 1; }
up_app() { # <app> → 0 already running · 10 started now · 3 cannot (prints why)
  local app="$1" st="$STATE/e2e-up.$1" pid url cmd dir out
  pid="$(cut -d'|' -f1 "$st" 2>/dev/null)"; alive "$pid" && { echo "$app: running (started by sdlc e2e up, pid $pid)"; return 0; }
  url="$(ev "$app" START_URL)"; cmd="$(ev "$app" START)"; dir="$ROOT/$(adir "$app")"
  if on_testdb "$app"; then
    out="$(bash "$CORE/gate/testdb.sh" check "$app" 2>&1)" && { echo "$out"; return 0; }
    if [ -n "$url" ] && answers "$url"; then
      echo "$app: $url answers, but that server does not run on the test DB — the dev $app server holds the port; stop it, then run e2e again"; return 3
    fi
    # Migrations pulled since the test DB was made would leave it behind the code; apply only what is pending (never wipes).
    out="$(bash "$CORE/gate/testdb.sh" migrate "$app" 2>&1)" || echo "$app: test DB migrations not applied — $(printf '%s\n' "$out" | tail -1)"
    case "$out" in *"pending migrations applied"*) echo "$out" ;; esac
    cmd="bash \"$CORE/gate/testdb.sh\" run $app -- $cmd"; dir="$ROOT"   # testdb run loads <dir>/.env.e2e and changes into the app dir itself
  elif [ -n "$url" ] && answers "$url"; then echo "$app: running ($url)"; return 0
  fi
  # Its own process group, deaf to SIGHUP (like nohup): it outlives this command, and `down` stops the whole group.
  # Not setsid: on macOS a server in a new session can hang before it listens (seen on CI: bound, never accepting).
  (cd "$dir" && exec python3 -c 'import os, signal, sys; os.setpgid(0, 0); signal.signal(signal.SIGHUP, signal.SIG_IGN); os.execvp("bash", ["bash", "-c", sys.argv[1]])' "$cmd" </dev/null >"$ROOT/$STATE/e2e-up-$app.log" 2>&1) &
  printf '%s|%s\n' "$!" "$(date +%s)" > "$st"
  echo "$app: starting ($(ev "$app" START)$(on_testdb "$app" && printf ', test DB')) — log $STATE/e2e-up-$app.log"; return 10
}

case "$sub" in
  plan)
    n=0
    for app in $(apps_with_e2e); do
      if applicable "$app"; then n=$((n+1))
        if [ "$MACHINE" = 1 ]; then echo "$app|APPLIES|$(specs_for "$app" | tr '\n' ' ')"; else
          echo "e2e applies: $app  ($(ev "$app" E2E))"
          if uses_files "$app"; then s="$(specs_for "$app")"; if [ -n "$s" ]; then printf '  specs:\n'; printf '%s\n' "$s" | sed 's/^/    /'; else echo "  specs: none cover these files — if this changes a user flow, add one"; fi
          else echo "  runs the whole suite"; fi
        fi
      fi
    done
    [ "$n" = 0 ] && echo "e2e: not applicable to this change (or SDLC_E2E=off / no app has APP_<id>_E2E)"; exit 0 ;;
  check)
    rc=0; n=0
    for app in $(apps_with_e2e); do applicable "$app" || continue; n=$((n+1))
      p="$(problems "$app")"
      if [ -n "$p" ]; then rc=3; echo "NOT READY ($app):"; printf '%s\n' "$p" | sed 's/^/  - /'; else echo "ready ($app)"; fi
    done
    [ "$n" = 0 ] && echo "e2e: not applicable to this change — nothing to check"
    [ "$rc" = 3 ] && [ -n "${SDLC_E2E_NOTE:-}" ] && echo "  note: $SDLC_E2E_NOTE"
    exit $rc ;;
  up)
    apps="$(start_apps)"
    [ -n "$apps" ] || { echo "no app has APP_<id>_START — the servers are started by hand${SDLC_E2E_NOTE:+: $SDLC_E2E_NOTE}"; exit 3; }
    rc=0; started=""
    for app in $apps; do up_app "$app"; r=$?; [ "$r" = 3 ] && rc=3; [ "$r" = 10 ] && started="$started $app"; done
    if [ -n "$started" ]; then
      decision_log agent "started the servers for e2e:$started" "SDLC_E2E_START=agent; stop them with: sdlc e2e down"
      end=$(( $(date +%s) + ${SDLC_E2E_START_TIMEOUT:-120} ))
      for app in $started; do
        url="$(ev "$app" START_URL)"; pid="$(cut -d'|' -f1 "$STATE/e2e-up.$app")"
        while :; do
          if ! alive "$pid"; then echo "$app: the server stopped — last lines of $STATE/e2e-up-$app.log:"; tail -15 "$STATE/e2e-up-$app.log" | sed 's/^/    /'; rc=3; break; fi
          if [ -z "$url" ]; then sleep 3; alive "$pid" && echo "$app: started (no START_URL to wait for)"; break; fi
          answers "$url" && { echo "$app: up ($url)"; break; }
          if [ "$(date +%s)" -ge "$end" ]; then
            echo "$app: running, but no answer from $url after ${SDLC_E2E_START_TIMEOUT:-120}s (wrong START_URL, or still starting?) — last lines of $STATE/e2e-up-$app.log:"
            tail -8 "$STATE/e2e-up-$app.log" | sed 's/^/    /'; rc=3; break
          fi
          sleep 2
        done
      done
      while [ "$rc" = 0 ]; do   # then until every e2e app is ready (covers servers without a START_URL)
        p=""; for a in $(apps_with_e2e); do p="$p$(problems "$a")"; done
        [ -z "$p" ] && break
        [ "$(date +%s)" -ge "$end" ] && { echo "still not ready after ${SDLC_E2E_START_TIMEOUT:-120}s:"; printf '%s\n' "$p" | sed 's/^/  - /'; rc=3; break; }
        sleep 2
      done
    fi
    exit $rc ;;
  down)
    n=0
    for st in "$STATE"/e2e-up.*; do
      [ -f "$st" ] || continue; app="${st##*/e2e-up.}"; pid="$(cut -d'|' -f1 "$st")"
      if alive "$pid"; then
        kill -- "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null
        for _ in 1 2 3 4 5 6 7 8 9 10; do alive "$pid" || break; sleep 0.5; done   # return once it is gone
        alive "$pid" && kill -9 -- "-$pid" 2>/dev/null
        echo "$app: stopped (pid $pid)"; n=$((n+1))
      fi
      rm -f "$st"
    done
    [ "$n" = 0 ] && echo "nothing started by sdlc e2e up is running"
    exit 0 ;;
  run)
    worst=0; ran=0
    if [ "${SDLC_E2E_START:-user}" = agent ] && [ -n "$(start_apps)" ]; then   # bring up what is down before judging readiness
      need=0; if ! waived >/dev/null; then for app in $(apps_with_e2e); do applicable "$app" && [ -n "$(problems "$app")" ] && need=1; done; fi
      [ "$need" = 1 ] && bash "$0" up
    fi
    for app in $(apps_with_e2e); do applicable "$app" || continue
      if r="$(waived)"; then echo "$app: waived by the user ($r)"; continue; fi
      d="$(adir "$app")"; cmd="$(ev "$app" E2E)"; specs=""
      if uses_files "$app"; then
        specs="$(specs_for "$app")"
        if [ -z "$specs" ]; then echo "$app: no e2e spec covers the changed files — add one if this changes a user flow"; [ "$worst" = 0 ] && worst=4; continue; fi
        files=""; for s in $specs; do if [ "$d" = "." ]; then files="$files $s"; else files="$files ${s#"$d"/}"; fi; done
        cmd="${cmd//\{files\}/${files# }}"
      fi
      p="$(problems "$app")"
      if [ -n "$p" ]; then
        echo "$app: environment not ready — nothing was run:"; printf '%s\n' "$p" | sed 's/^/  - /'
        record "$app" NOTREADY "$(printf '%s' "$p" | head -1)"; worst=3; continue
      fi
      ran=$((ran+1)); log="/tmp/sdlc-e2e-$app.log"
      if [ -n "$specs" ]; then desc="$(printf '%s\n' "$specs" | wc -l | tr -d ' ') spec file(s)"; else desc="whole suite"; fi
      echo "$app: running e2e ($desc, db: ${SDLC_E2E_DB:-unset}) …"
      if (cd "$d" && eval "$cmd") >"$log" 2>&1; then echo "$app: e2e PASS"; record "$app" PASS "${specs:-whole suite}"
      else echo "$app: e2e FAIL — log $log"; tail -25 "$log" | sed 's/^/    /'; record "$app" FAIL "${specs:-whole suite}"; worst=1; fi
    done
    [ "$ran" = 0 ] && [ "$worst" = 0 ] && echo "e2e: nothing to run for this change"
    exit $worst ;;
  status)
    for app in $(apps_with_e2e); do
      line="$(status_of "$app")"; st="${line%%|*}"; det="${line#*|}"
      if [ "$MACHINE" = 1 ]; then echo "$app|$st|$det"; else printf '%-10s %-9s %s\n' "$app" "$st" "$det"; fi
    done ;;
  waive)
    reason="$(printf '%s' "$PATHS" | sed 's/^ *//')"; [ -n "$reason" ] || { echo "usage: e2e waive \"<reason>\""; exit 1; }
    printf '%s|%s|%s\n' "$(branch)" "$reason" "$(date +%s)" > "$WAIVER"; echo "e2e waived for branch $(branch): $reason"
    decision_log user "e2e waived" "$reason" ;;
  *) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
