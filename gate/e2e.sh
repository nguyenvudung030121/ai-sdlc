#!/usr/bin/env bash
# End-to-end tests as an automatic step: decide what applies, check the environment, run, remember the result.
#   e2e.sh plan   [--machine] [path ...]   which apps' e2e apply to the changed files (or given paths) and which specs cover them
#   e2e.sh check  [--machine]              is the environment ready (servers answering, device/simulator present)
#   e2e.sh run                             check, then run the applicable e2e (writes ai-sdlc/.state/last-e2e); failing spec files run once more alone
#   e2e.sh status [--machine]              PASS | FLAKY | KNOWNRED | FAIL | STALE | MISSING | NOTREADY | NOSPEC | WAIVED | NA  per app
#   e2e.sh up                              start the apps' dev servers for e2e (APP_<id>_START, in the background; test-DB apps through `testdb run`);
#                                          one it started earlier whose code changed since is restarted, unless it reloads by itself (watch mode)
#   e2e.sh down                            stop what `up` started
#   e2e.sh waive "<reason>"                the user's call (the Bash hook asks them): excuse this branch from e2e — logged in ai-sdlc/decisions.log
#   e2e.sh known-red "<reason>"            the user's call (asked too): the tests that failed again alone in the last run fail on the base branch as
#                                          well — every branch then gets KNOWNRED (a WARN) for exactly those tests until one passes (Playwright)
# Config (ai-sdlc/sdlc.config.sh):  SDLC_E2E=auto|off · SDLC_E2E_MAP="changed-file-regex|spec-path-prefix" lines ·
#   APP_<id>_E2E (command; "{files}" = specs relative to the app dir) · _E2E_RE (spec file regex) · _E2E_AFFECTS (source regex, default SRC_RE) ·
#   _E2E_ALL_RE (repo paths whose change runs the whole suite: shared fixtures, global setup, runner config; spec files excluded — default for
#   Playwright: playwright.config.* and the folder of its globalSetup/globalTeardown, other runners none) ·
#   _E2E_PARSER (playwright | none; default playwright when E2E calls it — names the failing spec files, which then run once more alone) ·
#   _E2E_URLS (must answer HTTP) · _E2E_CHECK (command, exit 0 = ready) · packs may add pack_<name>_e2e_check.
#   SDLC_E2E_START=agent|user (agent: `run` starts what is down, or serves old code, with `up` first) · APP_<id>_START (command, run in the app dir) ·
#   _START_URL (answers once up) · _START_RELOADS=yes|no (the server picks up code changes itself; default: read from the command or the package.json
#   script it runs — --watch, nodemon, next dev, vite …) · SDLC_E2E_START_TIMEOUT (seconds, default 120).
#   SDLC_TESTDB_RESET=run: before the specs run, each test DB (SDLC_TESTDB_APPS) becomes a fresh copy of its template (`testdb reset`); the server
#   `up` started on it is stopped for that and started again. Not reset (a server or client still connected, …) ⇒ a WARN, e2e runs on it as it is.
# Not applicable: a change that, for an app, touches only unit-test files (its TEST_RE, not E2E_RE / E2E_ALL_RE) — the app under test is the base's.
# FLAKY: a spec failed in the full run and passed alone (specs share data or depend on order) — G10 WARNs, never a plain PASS.
# Exit: 0 ok (FLAKY included, with a WARN line) · 1 e2e failed · 3 environment not ready · 4 no spec covers the change
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not inside a git repo"; exit 2; }
cd "$ROOT" || exit 2
CORE="$(cd "$(dirname "$0")/.." && pwd)"
STATE="ai-sdlc/.state"; mkdir -p "$STATE"; LAST="$STATE/last-e2e"; WAIVER="$STATE/e2e-waiver"
BASE="${SDLC_BASE_BRANCH:-main}"
for p in "$CORE"/gate/packs/*.sh; do . "$p"; done   # shellcheck source=/dev/null
. "$CORE/gate/decisions.sh"   # shellcheck source=/dev/null
. "$CORE/gate/measure.sh"     # strip_ansi  # shellcheck source=/dev/null
. "$CORE/gate/treehash.sh"    # tree_hash  # shellcheck source=/dev/null

sub="${1:-status}"; shift || true
MACHINE=0; PATHS=""
for a in "$@"; do case "$a" in --machine) MACHINE=1 ;; *) case "$sub" in waive|known-red) true ;; *) false ;; esac && PATHS="$PATHS $a" || PATHS="$PATHS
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

e2e_parser() { # <app> → playwright | none: how the runner's output names failing spec files
  local p; p="$(ev "$1" E2E_PARSER)"; [ -n "$p" ] && { printf '%s' "$p"; return; }
  case "$(ev "$1" E2E)" in *playwright*) printf playwright ;; *) printf none ;; esac
}
re_quote() { printf '%s' "$1" | sed 's/[]\\.*^$()+?{}|[]/\\&/g'; }   # ERE-quote a path ("[." would open a collating symbol: '.' is not first)
all_re_default() { # <app> → Playwright: its config file and the folder of its globalSetup/globalTeardown (the file itself when it sits in the app dir)
  local d pre cf p dir alt
  [ "$(e2e_parser "$1")" = playwright ] || return 0
  d="$(adir "$1")"; pre=""; [ "$d" = . ] || pre="$(re_quote "$d")/"
  alt='playwright\.config\.[cm]?[jt]s$'
  for cf in "$d"/playwright.config.*; do
    [ -f "$cf" ] || continue
    for p in $(grep -oE "global(Setup|Teardown)[[:space:]]*:[[:space:]]*\\[?[[:space:]]*(require\\.resolve\\()?['\"][^'\"]+['\"]" "$cf" | sed -E "s/.*['\"]([^'\"]+)['\"]$/\\1/"); do
      p="${p#./}"; case "$p" in /*|*..*) continue ;; esac
      dir="$(dirname "$p")"
      if [ "$dir" = . ]; then alt="$alt|$(re_quote "$p")\$"; else alt="$alt|$(re_quote "$dir")/"; fi
    done
  done
  printf '^%s(%s)' "$pre" "$alt"
}
for a in ${SDLC_APPS:-}; do   # APP_<id>_E2E_ALL_RE, else the default — computed once (it reads the runner config)
  v="$(ev "$a" E2E_ALL_RE)"; [ -n "$v" ] || [ -z "$(ev "$a" E2E)" ] || v="$(all_re_default "$a")"
  printf -v "E2E_ALLRE_$a" '%s' "$v"
done
all_re() { eval "printf '%s' \"\${E2E_ALLRE_$1:-}\""; }

is_unit_test() { # <repo path> → 0 when an app holding it calls it a test (TEST_RE) and none calls it e2e material (E2E_RE, E2E_ALL_RE)
  local f="$1" a re hit=1
  for a in ${SDLC_APPS:-}; do
    in_app "$a" "$f" || continue
    re="$(ev "$a" E2E_RE)"; [ -n "$re" ] && printf '%s\n' "$f" | grep -qE "$re" && return 1
    re="$(all_re "$a")"; [ -n "$re" ] && printf '%s\n' "$f" | grep -qE "$re" && return 1
    re="$(ev "$a" TEST_RE)"; [ -n "$re" ] && printf '%s\n' "$f" | grep -qE "$re" && hit=0
  done
  return $hit
}
CHANGED_NU="$(printf '%s\n' "$CHANGED" | while IFS= read -r f; do [ -n "$f" ] && ! is_unit_test "$f" && printf '%s\n' "$f"; done)"   # without unit-test files

applicable() { # app [raw] → 0 when e2e should run for the current change. Unit-test files change no app under test and are left out — raw counts them
  local app="$1" cmd aff src re are f t
  cmd="$(ev "$app" E2E)"; [ -z "$cmd" ] && return 1
  [ "${SDLC_E2E:-auto}" = off ] && return 1
  src="$(ev "$app" SRC_RE)"; aff="$(ev "$app" E2E_AFFECTS)"; aff="${aff:-$src}"; re="$(ev "$app" E2E_RE)"; are="$(all_re "$app")"
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    if in_app "$app" "$f"; then
      { [ -n "$aff" ] && printf '%s\n' "$f" | grep -qE "$aff"; } && return 0
      { [ -n "$re" ] && printf '%s\n' "$f" | grep -qE "$re"; } && return 0
    fi
    { [ -n "$are" ] && printf '%s\n' "$f" | grep -qE "$are"; } && return 0
    for t in $(map_targets "$f"); do in_app "$app" "$t" && return 0; done
  done <<< "$(if [ "${2:-}" = raw ]; then printf '%s' "$CHANGED"; else printf '%s' "$CHANGED_NU"; fi)"
  return 1
}
na_reason() { # app → why e2e does not apply
  if applicable "$1" raw; then printf 'only unit-test files changed for %s — the app under test is the same as on %s, e2e not needed' "$1" "$BASE"
  else printf 'e2e not applicable to this change'; fi
}
all_hit() { # app → the first changed file (not a spec itself) matching its E2E_ALL_RE: the whole suite applies
  local are re f; are="$(all_re "$1")"; [ -n "$are" ] || return 1; re="$(ev "$1" E2E_RE)"
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    printf '%s\n' "$f" | grep -qE "$are" || continue
    [ -n "$re" ] && printf '%s\n' "$f" | grep -qE "$re" && continue
    printf '%s' "$f"; return 0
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
app_rel() { # <app> <repo-relative paths> → the same paths relative to the app dir, space-separated
  local d s out=""; d="$(adir "$1")"
  for s in $2; do if [ "$d" = "." ]; then out="$out $s"; else out="$out ${s#"$d"/}"; fi; done
  printf '%s' "${out# }"
}
failed_specs() { # <app> <log> → the spec files (app-relative, space-separated) the runner reports as failed; empty = it cannot tell
  # Playwright: the "N failed" summary block, else the ✘ lines of the list reporter — "[project] › <path>:<line>:<col> › <title>".
  # It prints paths relative to its test dir: each is matched to the app's spec file that ends with it. Other runners: nothing (no re-run).
  local app="$1" d specs p m
  [ "$(e2e_parser "$app")" = playwright ] || return 0
  d="$(adir "$app")"; specs="$(all_specs "$app")"
  strip_ansi < "$2" | tr '\r' '\n' | awk '
    function spec(line,   n, i, f) { n = split(line, f, /[ \t]+/)
      for (i = 1; i < n; i++) if (f[i + 1] == "›" && f[i] ~ /:[0-9]+:[0-9]+$/) { sub(/:[0-9]+:[0-9]+$/, "", f[i]); return f[i] }
      return "" }
    /^ +[0-9]+ failed$/ { blk = 1; next }
    blk { s = spec($0); if (s != "") { sum[s] = 1; ns++; next }; blk = 0 }
    index($0, "✘") > 0 { s = spec($0); if (s != "") x[s] = 1 }
    END { if (ns) { for (s in sum) print s } else for (s in x) print s }' \
  | while IFS= read -r p; do
      [ -z "$p" ] && continue
      m="$(printf '%s\n' "$specs" | awk -v p="$p" -v d="$d" '$0 == p || $0 == d "/" p || substr($0, length($0) - length(p)) == "/" p { print; exit }')"
      if [ -n "$m" ]; then app_rel "$app" "$m"; else printf '%s' "$p"; fi; echo
    done | sort -u | tr '\n' ' ' | sed 's/ *$//'
}

marked_tests() { # <app> <log> <failed|passed> → "spec › title" per test (spec app-relative, title without position or duration); Playwright only
  # failed: the "N failed" summary block, else the ✘ lines · passed: the ✓ lines of the list reporter.
  local app="$1" d specs p t
  [ "$(e2e_parser "$app")" = playwright ] || return 0
  d="$(adir "$app")"; specs="$(all_specs "$app")"
  strip_ansi < "$2" | tr '\r' '\n' | awk -v want="$3" '
    function tst(line,   n, i, f, s, rest, k) { n = split(line, f, /[ \t]+/)
      for (i = 1; i < n; i++) if (f[i + 1] == "›" && f[i] ~ /:[0-9]+:[0-9]+$/) {
        s = f[i]; sub(/:[0-9]+:[0-9]+$/, "", s); rest = ""
        for (k = i + 2; k <= n; k++) if (f[k] != "") rest = rest (rest == "" ? "" : " ") f[k]
        sub(/ *─+$/, "", rest); sub(/ *\(retry #[0-9]+\)$/, "", rest); sub(/ *\([0-9.]+(ms|s|m)\)$/, "", rest)
        return s "\t" rest }
      return "" }
    want == "failed" && /^ +[0-9]+ failed$/ { blk = 1; next }
    want == "failed" && blk { t = tst($0); if (t != "") { sum[t] = 1; ns++; next }; blk = 0 }
    want == "failed" && index($0, "✘") > 0 { t = tst($0); if (t != "") x[t] = 1 }
    want == "passed" && index($0, "✓") > 0 { t = tst($0); if (t != "") x[t] = 1 }
    END { if (ns) { for (t in sum) print t } else for (t in x) print t }' \
  | while IFS="$(printf '\t')" read -r p t; do
      [ -n "$p" ] || continue
      m="$(printf '%s\n' "$specs" | awk -v p="$p" -v d="$d" '$0 == p || $0 == d "/" p || substr($0, length($0) - length(p)) == "/" p { print; exit }')"
      [ -n "$m" ] && p="$(app_rel "$app" "$m")"
      printf '%s › %s\n' "$p" "$(printf '%s' "$t" | tr '|' '/')"
    done | sort -u
}

# ── known red: e2e tests that already fail on the base branch, recorded once (the user's call) for every branch until they pass again ──
# ai-sdlc/.state/e2e-known-red: "app|spec › title|base commit|epoch|branch|reason". A run whose only failures are known red is KNOWNRED (G10 WARN);
# any other failing test fails as before. A known-red test seen passing (a ✓ line, or a run that passed) is dropped.
KR="$STATE/e2e-known-red"
kr_has() { [ -f "$KR" ] && awk -F'|' -v a="$1" -v t="$2" '$1 == a && $2 == t { f = 1 } END { exit !f }' "$KR"; }
kr_detail() { # <app> <tests, one per line> → what G10 shows for them
  local app="$1" n first reason when on owner
  n="$(printf '%s\n' "$2" | grep -c .)"; first="$(printf '%s\n' "$2" | grep -v '^$' | head -1)"
  IFS='|' read -r _ _ _ when on reason <<< "$(awk -F'|' -v a="$app" -v t="$first" '$1 == a && $2 == t { print; exit }' "$KR")"
  owner="$(git log -1 --format=%an -- "$(adir "$app")/${first%% › *}" 2>/dev/null)"
  printf '%s test(s) failed that are already red on %s: %s — %s (recorded %s on %s; spec last changed by %s)' "$n" "$BASE" \
    "$(printf '%s\n' "$2" | grep -v '^$' | tr '\n' ';' | sed 's/;$//; s/;/; /g')" "$reason" "$(date -r "$when" '+%Y-%m-%d' 2>/dev/null || date -d "@$when" '+%Y-%m-%d' 2>/dev/null)" "$on" "${owner:-?}"
}
kr_in_specs() { # <app> <app-relative spec files, space-separated; empty = all> → this app's known-red tests in those files
  [ -f "$KR" ] || return 0
  local t; awk -F'|' -v a="$1" '$1 == a { print $2 }' "$KR" | while IFS= read -r t; do
    case " $2 " in "  "|*" ${t%% › *} "*) printf '%s\n' "$t" ;; esac
  done
}
kr_prune() { # <app> <tests that passed, one per line> → drops this app's known-red tests among them
  local app="$1" line t keep="" gone=""
  [ -f "$KR" ] && [ -n "$2" ] || return 0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    t="$(printf '%s' "$line" | cut -d'|' -f2)"
    case "$line" in "$app|"*) printf '%s\n' "$2" | grep -qxF -- "$t" && { gone="$gone$t; "; continue; } ;; esac
    keep="$keep$line"$'\n'
  done < "$KR"
  [ -n "$gone" ] || return 0
  printf '%s' "$keep" > "$KR"
  echo "$app: passes again — no longer known red on $BASE: ${gone%; }"
}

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
    out="$(bash "$CORE/gate/testdb.sh" check --ready 2>&1)" || printf '%s\n' "$out" | grep -v 'running on the test DB (pid'
  fi
  chk="$(ev "$app" E2E_CHECK)"
  [ -n "$chk" ] && { out="$(cd "$d" && eval "$chk" 2>&1)" || printf 'check failed (%s)%s\n' "$chk" "${out:+: $out}"; }
  return 0
}

record() { printf '%s|%s|%s|%s\n' "$(date +%s)" "$1" "$2" "$(printf '%s' "$3" | tr '\n' ' ')" >> "$LAST"; }

waived() { [ -f "$WAIVER" ] || return 1; local b r; b="$(cut -d'|' -f1 "$WAIVER")"; r="$(cut -d'|' -f2 "$WAIVER")"; [ "$b" = "$(branch)" ] && { printf '%s' "$r"; return 0; }; return 1; }

status_of() { # app → "STATE|detail"
  local app="$1" specs rec ep st last="" f t newest=0 m r
  applicable "$app" || { echo "NA|$(na_reason "$app")"; return; }
  r="$(waived)" && { echo "WAIVED|$r"; return; }
  if uses_files "$app" && ! all_hit "$app" >/dev/null; then specs="$(specs_for "$app")"; [ -z "$specs" ] && { echo "NOSPEC|no e2e spec covers the changed files"; return; }; fi
  rec="$(awk -F'|' -v a="$app" '$2==a{l=$0} END{print l}' "$LAST" 2>/dev/null)"
  [ -z "$rec" ] && { echo "MISSING|e2e not run yet"; return; }
  ep="$(printf '%s' "$rec" | cut -d'|' -f1)"; st="$(printf '%s' "$rec" | cut -d'|' -f3)"
  case "$st" in
    PASS|FLAKY|KNOWNRED)
      while IFS= read -r f; do [ -z "$f" ] && continue; [ -f "$f" ] || continue; m="$(mtime "$f")"; [ "$m" -gt "$newest" ] && newest="$m"; done <<< "$CHANGED"
      if [ "$newest" -gt "$ep" ]; then echo "STALE|files changed after the last e2e run"; else echo "$st|$(printf '%s' "$rec" | cut -d'|' -f4)"; fi ;;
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
resets() { [ "${SDLC_TESTDB_RESET:-off}" = run ] && [ "${SDLC_E2E_DB:-}" = dedicated ] && [ -n "${SDLC_TESTDB_APPS:-}" ]; }

# A server `up` started keeps the code it was started with: one that is not in watch mode serves old code once the app changes. `up` records what
# the server runs — the app's files (tracked and untracked, .gitignore respected) without its test files, ai-sdlc/ and docs — and restarts it when that changed.
TREE=""
code_hash() { # <app> → fingerprint of the code its server runs
  local d; d="$(adir "$1")"
  [ -n "$TREE" ] || TREE="$(tree_hash "$ROOT")"
  { if [ "$d" = . ]; then git ls-tree -r "$TREE"; else git ls-tree -r "$TREE" -- "$d"; fi; } 2>/dev/null \
    | T1="$(ev "$1" TEST_RE)" T2="$(ev "$1" INT_RE)" T3="$(ev "$1" E2E_RE)" awk -F'\t' '
        $2 ~ /^(ai-sdlc|\.claude)\// || $2 ~ /\.md$/ { next }
        (ENVIRON["T1"] != "" && $2 ~ ENVIRON["T1"]) || (ENVIRON["T2"] != "" && $2 ~ ENVIRON["T2"]) || (ENVIRON["T3"] != "" && $2 ~ ENVIRON["T3"]) { next }
        { print }' | git hash-object --stdin
}
RELOAD_RE='--watch|--reload|(^|[ /])(nodemon|ts-node-dev)( |$)|tsx watch|next dev|nuxt dev|ng serve|webpack serve|webpack-dev-server|react-scripts start|runserver|(^|[ /])vite($| --| (dev|serve)( |$))'
npm_script() { # <command> → the package.json script it runs (npm run X, npm start, pnpm/yarn [run] X), else nothing
  printf '%s\n' "$1" | awk '{ for (i = 1; i < NF; i++) if ($i == "npm" || $i == "pnpm" || $i == "yarn") {
    j = i + 1; if ($j == "run" || $j == "run-script") j++
    if (j <= NF && $j !~ /^-/) print $j; exit } }'
}
reloads() { # <app> → 0 when its START server picks up code changes by itself (APP_<id>_START_RELOADS, else read from the command)
  local cmd s; cmd="$(ev "$1" START)"
  case "$(ev "$1" START_RELOADS)" in yes|1|true) return 0 ;; no|0|false) return 1 ;; esac
  printf '%s\n' "$cmd" | grep -qE -- "$RELOAD_RE" && return 0
  s="$(npm_script "$cmd")"; [ -n "$s" ] || return 1
  node -e 'process.stdout.write(String((require(process.argv[1]).scripts || {})[process.argv[2]] || ""))' "$ROOT/$(adir "$1")/package.json" "$s" 2>/dev/null \
    | grep -qE -- "$RELOAD_RE"
}
serves_old_code() { # <app> → 0 when the server `up` started for it runs, does not reload by itself, and was started on other code
  local st="$STATE/e2e-up.$1" pid; pid="$(cut -d'|' -f1 "$st" 2>/dev/null)"
  alive "$pid" && ! reloads "$1" && [ "$(cut -d'|' -f3 "$st")" != "$(code_hash "$1")" ]
}
stop_app() { # <app> → stops the server `up` started for it (its whole process group) and forgets it; 1 = none was running
  local st="$STATE/e2e-up.$1" pid; [ -f "$st" ] || return 1
  pid="$(cut -d'|' -f1 "$st")"; rm -f "$st"
  alive "$pid" || return 1
  kill -- "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null
  for _ in 1 2 3 4 5 6 7 8 9 10; do alive "$pid" || break; sleep 0.5; done   # return once it is gone
  alive "$pid" && kill -9 -- "-$pid" 2>/dev/null
  STOPPED="$pid"; return 0
}
up_app() { # <app> → 0 already running · 10 started now · 11 started again (old code, or its test DB was reset) · 3 cannot (prints why)
  local app="$1" st="$STATE/e2e-up.$1" pid url cmd dir out again=0 fresh=0
  case " ${SDLC_E2E_RESTART:-} " in *" $app "*) again=1 ;; esac   # `run` stopped it to reset its test DB
  case " ${SDLC_E2E_RESET:-} " in *" $app "*) fresh=1 ;; esac     # … and the reset worked
  pid="$(cut -d'|' -f1 "$st" 2>/dev/null)"
  if alive "$pid"; then
    serves_old_code "$app" || { echo "$app: running (started by sdlc e2e up, pid $pid)"; return 0; }
    if [ -z "$(cut -d'|' -f3 "$st")" ]; then echo "$app: started by an older sdlc that did not record its code (pid $pid) — restarting it on the current code"
    else echo "$app: its code changed since sdlc e2e up started it (pid $pid) — restarting it"; fi
    stop_app "$app"; again=1
  fi
  url="$(ev "$app" START_URL)"; cmd="$(ev "$app" START)"; dir="$ROOT/$(adir "$app")"
  if on_testdb "$app"; then
    out="$(bash "$CORE/gate/testdb.sh" check --ready "$app" 2>&1)" && { echo "$out"; return 0; }
    if [ -n "$url" ] && answers "$url"; then
      echo "$app: $url answers, but that server does not run on the test DB — the dev $app server holds the port; stop it, then run e2e again"; return 3
    fi
    # Migrations pulled since the test DB was made would leave it behind the code; apply only what is pending (never wipes).
    # All of a refusal is shown: its last line alone hid how to fix it (a stale test env file ⇒ `testdb create` rewrites it).
    # A test DB `run` just reset is a copy of its template, migrated a moment ago: nothing to apply.
    if [ "$fresh" = 0 ]; then
      out="$(bash "$CORE/gate/testdb.sh" migrate "$app" 2>&1)" || { echo "$app: test DB migrations not applied:"; printf '%s\n' "$out" | sed '/^[[:space:]]*$/d; s/^/    /'; }
      case "$out" in *"pending migrations applied"*) echo "$out" ;; esac
    fi
    cmd="bash \"$CORE/gate/testdb.sh\" run $app --server -- $cmd"; dir="$ROOT"   # testdb run loads <dir>/.env.e2e, records the server, changes into the app dir
  elif [ -n "$url" ] && answers "$url"; then echo "$app: running ($url)"; return 0
  fi
  out="$(code_hash "$app")"   # the code it starts with
  # Its own process group, deaf to SIGHUP (like nohup): it outlives this command, and `down` stops the whole group.
  # Not setsid: on macOS a server in a new session can hang before it listens (seen on CI: bound, never accepting).
  (cd "$dir" && exec python3 -c 'import os, signal, sys; os.setpgid(0, 0); signal.signal(signal.SIGHUP, signal.SIG_IGN); os.execvp("bash", ["bash", "-c", sys.argv[1]])' "$cmd" </dev/null >"$ROOT/$STATE/e2e-up-$app.log" 2>&1) &
  printf '%s|%s|%s\n' "$!" "$(date +%s)" "$out" > "$st"
  echo "$app: starting ($(ev "$app" START)$(on_testdb "$app" && printf ', test DB')) — log $STATE/e2e-up-$app.log"
  [ "$again" = 1 ] && return 11; return 10
}
fresh_dbs() { # SDLC_TESTDB_RESET=run: each test DB back to its template before specs run. A database cannot be dropped while a server holds it:
  # the one `up` started is stopped here and started again by `up` (RESTART lists them, RESET_DONE the DBs reset). Not reset ⇒ a WARN line,
  # e2e runs on the DB as it is.
  local app out
  RESTART=""; RESET_DONE=""
  for app in ${SDLC_TESTDB_APPS:-}; do
    stop_app "$app" && { RESTART="$RESTART $app"; echo "$app: stopped its server (pid $STOPPED) to reset the test DB — it starts again on the fresh copy"; }
    if out="$(bash "$CORE/gate/testdb.sh" reset "$app" 2>&1)"; then printf '%s\n' "$out"; RESET_DONE="$RESET_DONE $app"
    else   # the reason (the last line) on the WARN line itself: G10 repeats that line
      echo "$app: WARN the test DB was not reset, e2e runs on it as it is — $(printf '%s\n' "$out" | sed '/^[[:space:]]*$/d' | tail -1 | sed 's/^[[:space:]]*//')"
      printf '%s\n' "$out" | sed '/^[[:space:]]*$/d; s/^/    /'
    fi
  done
}
has_specs() { ! uses_files "$1" || all_hit "$1" >/dev/null || [ -n "$(specs_for "$1")" ]; }   # <app> → `run` has specs to run for it
ensure_up() { # SDLC_E2E_START=agent: before readiness is judged, bring up what is down (for the apps in $todo) or serves old code
  local a need=0
  [ "${SDLC_E2E_START:-user}" = agent ] && [ -n "$(start_apps)" ] || return 0
  for a in $todo; do [ -n "$(problems "$a")" ] && need=1; done
  if [ "$need" = 0 ]; then for a in $(start_apps); do serves_old_code "$a" && need=1; done; fi
  [ "$need" = 0 ] || SDLC_E2E_RESTART="$RESTART" SDLC_E2E_RESET="$RESET_DONE" bash "$0" up
  return 0
}

case "$sub" in
  plan)
    n=0
    for app in $(apps_with_e2e); do
      if applicable "$app"; then n=$((n+1))
        hit="$(all_hit "$app")"
        if [ "$MACHINE" = 1 ]; then if [ -n "$hit" ]; then echo "$app|APPLIES|whole suite: $hit changed"; else echo "$app|APPLIES|$(specs_for "$app" | tr '\n' ' ')"; fi; else
          echo "e2e applies: $app  ($(ev "$app" E2E))"
          if [ -n "$hit" ]; then echo "  runs the whole suite: $hit changed — shared e2e setup ($([ -n "$(ev "$app" E2E_ALL_RE)" ] && printf 'APP_%s_E2E_ALL_RE' "$app" || printf 'default from the Playwright config'): $(all_re "$app"))"
          elif uses_files "$app"; then s="$(specs_for "$app")"; if [ -n "$s" ]; then printf '  specs:\n'; printf '%s\n' "$s" | sed 's/^/    /'; else echo "  specs: none cover these files — if this changes a user flow, add one"; fi
          else echo "  runs the whole suite"; fi
        fi
      elif [ "$MACHINE" = 0 ] && applicable "$app" raw; then echo "e2e: $(na_reason "$app")"; n=$((n+1))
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
    rc=0; started=""; first=""
    for app in $apps; do
      up_app "$app"; r=$?
      case "$r" in 3) rc=3 ;; 10) started="$started $app"; first="$first $app" ;; 11) started="$started $app" ;; esac
    done
    if [ -n "$started" ]; then
      # a restart (old code, a reset test DB) repeats a start already logged
      [ -n "$first" ] && decision_log agent "started the servers for e2e:$first" "SDLC_E2E_START=agent; stop them with: sdlc e2e down"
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
      [ -f "$st" ] || continue
      app="${st##*/e2e-up.}"; stop_app "$app" && { echo "$app: stopped (pid $STOPPED)"; n=$((n+1)); }
    done
    [ "$n" = 0 ] && echo "nothing started by sdlc e2e up is running"
    exit 0 ;;
  run)
    worst=0; ran=0; RESTART=""; RESET_DONE=""; todo=""
    if ! waived >/dev/null; then for app in $(apps_with_e2e); do applicable "$app" && has_specs "$app" && todo="$todo $app"; done; fi
    if [ -n "$todo" ]; then
      resets && fresh_dbs
      ensure_up
    fi
    for app in $(apps_with_e2e); do
      if ! applicable "$app"; then applicable "$app" raw && echo "$app: $(na_reason "$app")"; continue; fi
      if r="$(waived)"; then echo "$app: waived by the user ($r)"; continue; fi
      d="$(adir "$app")"; cmd="$(ev "$app" E2E)"; specs=""; whole=""
      if uses_files "$app"; then
        if hit="$(all_hit "$app")"; then whole="whole suite ($hit changed: shared e2e setup)"; cmd="${cmd//\{files\}/}"
        else
          specs="$(specs_for "$app")"
          if [ -z "$specs" ]; then echo "$app: no e2e spec covers the changed files — add one if this changes a user flow"; [ "$worst" = 0 ] && worst=4; continue; fi
          cmd="${cmd//\{files\}/$(app_rel "$app" "$specs")}"
        fi
      fi
      p="$(problems "$app")"
      if [ -n "$p" ]; then
        echo "$app: environment not ready — nothing was run:"; printf '%s\n' "$p" | sed 's/^/  - /'
        record "$app" NOTREADY "$(printf '%s' "$p" | head -1)"; worst=3; continue
      fi
      ran=$((ran+1)); log="/tmp/sdlc-e2e-$app.log"
      if [ -n "$specs" ]; then desc="$(printf '%s\n' "$specs" | wc -l | tr -d ' ') spec file(s)"; else desc="${whole:-whole suite}"; fi
      echo "$app: running e2e ($desc, db: ${SDLC_E2E_DB:-unset}) …"
      rm -f "$STATE/e2e-failed-$app"
      if (cd "$d" && eval "$cmd") >"$log" 2>&1; then
        echo "$app: e2e PASS"; record "$app" PASS "${specs:-${whole:-whole suite}}"
        kr_prune "$app" "$(kr_in_specs "$app" "$(app_rel "$app" "$specs")")"   # every test of the specs that ran passed: none of them is red any more
        continue
      fi
      echo "$app: e2e FAIL — log $log"; tail -25 "$log" | sed 's/^/    /'
      kr_prune "$app" "$(marked_tests "$app" "$log" passed)"
      # Diagnosis, never a silent retry: the failing spec files run once more on their own. One that passes alone shares data with the
      # others or depends on their order — a WARN naming it, recorded as FLAKY (never PASS). One that fails again fails as before.
      failed="$(failed_specs "$app" "$log")"
      if [ -z "$failed" ]; then record "$app" FAIL "${specs:-${whole:-whole suite}}"; worst=1; continue; fi
      rlog="/tmp/sdlc-e2e-$app.alone.log"; rcmd="$(ev "$app" E2E)"
      case "$rcmd" in *"{files}"*) rcmd="${rcmd//\{files\}/$failed}" ;; *) rcmd="$rcmd $failed" ;; esac
      # SDLC_TESTDB_RESET=run: the re-run starts on a fresh test DB too — what the full run left there does not count against it
      if resets; then fresh_dbs; ensure_up; fi
      echo "$app: running the failing spec file(s) once more alone, to tell a broken spec from one that depends on the others: $failed — log $rlog"
      if (cd "$d" && eval "$rcmd") >"$rlog" 2>&1; then again=""
      else again="$(failed_specs "$app" "$rlog")"; [ -n "$again" ] || again="$failed"; fi
      alone=""; for s in $failed; do case " $again " in *" $s "*) ;; *) alone="$alone $s" ;; esac; done; alone="${alone# }"
      iso="${alone} failed in the full run, passed alone — specs likely share data or depend on order; fix its isolation (checklist e2e-specs)"
      # the first run held only these files, so the second one was the same run again: a flake (timing, data an earlier run left), not order
      # shellcheck disable=SC2086
      [ -n "$specs" ] && [ "$(printf '%s\n' $failed | sort)" = "$(printf '%s\n' $(app_rel "$app" "$specs") | sort)" ] \
        && iso="${alone} failed, then passed alone on a second run — flaky (timing, or data an earlier run left behind); fix it (checklist e2e-specs)"
      [ -n "$alone" ] && echo "$app: WARN $iso"
      again_t=""; [ -n "$again" ] && again_t="$(marked_tests "$app" "$rlog" failed)"
      [ -n "$again_t" ] && printf '%s\n' "$again_t" > "$STATE/e2e-failed-$app"   # what `e2e known-red` records, if the user says so
      unknown="$(printf '%s\n' "$again_t" | while IFS= read -r t; do [ -n "$t" ] && ! kr_has "$app" "$t" && printf '%s\n' "$t"; done)"
      if [ -n "$again" ] && [ -n "$again_t" ] && [ -z "$unknown" ]; then
        det="$(kr_detail "$app" "$again_t")"; echo "$app: WARN $det"
        record "$app" KNOWNRED "$det$([ -n "$alone" ] && printf ' · ISOLATION: %s' "$iso")"
      elif [ -n "$again" ]; then
        echo "$app: e2e FAIL — failed again alone: $again"
        [ -n "$again_t" ] && echo "$app: failing tests (if they fail on $BASE too, the user can record them once for every branch: sdlc e2e known-red \"<why>\"):" \
          && printf '%s\n' "$again_t" | sed 's/^/    /'
        record "$app" FAIL "failed again alone: $again$([ -n "$alone" ] && printf ' · ISOLATION: %s' "$iso")"; worst=1
      else record "$app" FLAKY "$iso"; fi
    done
    [ "$ran" = 0 ] && [ "$worst" = 0 ] && echo "e2e: nothing to run for this change"
    # Data e2e or perf seeds leave behind slows every later run: compare the test DB with its size right after create/refresh (says nothing when it cannot count).
    if [ "$ran" -gt 0 ] && [ "${SDLC_E2E_DB:-}" = dedicated ]; then
      for app in ${SDLC_TESTDB_APPS:-}; do bash "$CORE/gate/testdb.sh" rows "$app" 2>/dev/null | grep -F ': WARN '; done
    fi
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
  known-red)   # the user's call (the Bash hook asks them): the tests that failed again alone in the last run fail on the base branch too
    reason="$(printf '%s' "$PATHS" | sed 's/^ *//')"; [ -n "$reason" ] || { echo 'usage: e2e known-red "<why they fail on the base branch too>"'; exit 1; }
    base_c="$(git rev-parse --short "$(git merge-base HEAD "$BASE" 2>/dev/null || echo HEAD)" 2>/dev/null)"; n=0
    for app in $(apps_with_e2e); do
      f="$STATE/e2e-failed-$app"; [ -s "$f" ] || continue
      [ "$(awk -F'|' -v a="$app" '$2 == a { l = $3 } END { print l }' "$LAST" 2>/dev/null)" = FAIL ] || continue
      while IFS= read -r t; do
        [ -n "$t" ] && ! kr_has "$app" "$t" || continue
        printf '%s|%s|%s|%s|%s|%s\n' "$app" "$t" "$base_c" "$(date +%s)" "$(branch)" "$(printf '%s' "$reason" | tr '|\n' '/ ')" >> "$KR"; n=$((n + 1))
      done < "$f"
      tests="$(cat "$f")"; record "$app" KNOWNRED "$(kr_detail "$app" "$tests")"
      echo "$app: recorded as known red on $BASE ($base_c), for every branch until they pass: $(printf '%s\n' "$tests" | tr '\n' ';' | sed 's/;$//; s/;/; /g')"
    done
    [ "$n" -gt 0 ] || { echo "nothing to record: no app's last e2e run has a test that failed again alone (and is not known red already)"; exit 1; }
    decision_log user "e2e tests known red on $BASE ($base_c)" "$reason" ;;
  *) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 1 ;;
esac
