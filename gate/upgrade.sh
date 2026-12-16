#!/usr/bin/env bash
# Bring an older ai-sdlc/sdlc.config.sh up to date: propose the settings later versions added, write them only with --apply.
#   upgrade.sh            show what is missing and the value it would add (nothing is written)
#   upgrade.sh --apply    append those lines to ai-sdlc/sdlc.config.sh (existing settings are never changed)
# Covers: G5 related tests (TEST_SCOPED, TEST_ALL_RE, TEST_FILES — 0.10), e2e servers started by the agent (START, SDLC_E2E_START — 0.12),
# an outdated pre-push hook (0.14). SDLC_SUITE_BUDGET (0.14) needs no line: its default (300 s) applies.
# The test database (0.11) needs a yes and a database: /ai-sdlc:testdb.
# G12 test speed (0.19) needs no line: APP_<id>_TEST_SLOW_MS defaults to 300 ms and vitest/jest are timed by default; 0.20 times flutter and Gradle
# apps by default too (flutter-json, junit-xml) — a note names each app that 0.20 starts timing, and the apps it still cannot time
# (APP_<id>_TEST_TIMED + APP_<id>_TEST_TIMED_FORMAT). Shared e2e setup (0.19) runs the whole e2e suite through APP_<id>_E2E_ALL_RE; Playwright gets
# a default from its config — a note names other e2e suites without it.
# 0.21: e2e servers started by `sdlc e2e up` restart once their code changed (nothing to add; APP_<id>_START_RELOADS=yes for a watch-mode command
# it does not recognize); a test DB can be reset before each e2e run — a note offers SDLC_TESTDB_RESET=run.
# 0.22: G1 trace tags are off by default — a note says how to keep them (SDLC_TRACE_TAG=fail).
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not inside a git repo"; exit 2; }
cd "$ROOT" || exit 2
CONFIG="${SDLC_CONFIG:-ai-sdlc/sdlc.config.sh}"
[ -f "$CONFIG" ] || { echo "missing $CONFIG — run /ai-sdlc:init first"; exit 2; }
# shellcheck source=/dev/null
. "$CONFIG"
# shellcheck source=/dev/null
. "$(cd "$(dirname "$0")" && pwd)/speed.sh"   # g12_timed_cmd, g12_format: what G12 times, as the gate decides it
APPLY=0; [ "${1:-}" = "--apply" ] && APPLY=1

ev() { eval "printf '%s' \"\${APP_$1_$2:-}\""; }
adir() { local d; d="$(ev "$1" DIR)"; printf '%s' "${d:-$1}"; }
set_in_config() { grep -qE "^$1=" "$CONFIG"; }
ADD=""; NOTES=""
add() { set_in_config "$1" && return 0; ADD="$ADD$1='$2'"$'\n'; }   # <KEY> <value> [comment]
note() { NOTES="$NOTES  - $1"$'\n'; }

script_sep() { case "$1" in "npm "*|"pnpm "*|"yarn "*) case "$1" in *" -- "*) printf ' ' ;; *) printf ' -- ' ;; esac ;; *) printf ' ' ;; esac; }
npm_script() { case "$1" in "npm "*|"pnpm "*|"yarn "*) return 0 ;; esac; return 1; }
dev_script() { # <app> → "npm run <script>" for its dev server, or nothing
  local d s; d="$(adir "$1")"; [ -f "$d/package.json" ] || return 0
  for s in start:dev dev start; do
    node -e 'process.exit(require(process.argv[1]).scripts?.[process.argv[2]] ? 0 : 1)' "$ROOT/$d/package.json" "$s" 2>/dev/null && { printf 'npm run %s' "$s"; return; }
  done
}
is_mobile() { case " $(ev "$1" PACKS) " in *" flutter "*|*" android "*|*" ios "*) return 0 ;; esac; return 1; }

for app in ${SDLC_APPS:-}; do
  t="$(ev "$app" TEST)"; p="$(ev "$app" TEST_PARSER)"; d="$(adir "$app")"
  # ── 0.10: G5 runs the tests related to the change ──
  if [ -n "$t" ] && [ -z "$(ev "$app" TEST_SCOPED)" ]; then
    case "$p" in
      jest) add "APP_${app}_TEST_SCOPED" "$t$(script_sep "$t")--passWithNoTests --findRelatedTests {files}" ;;
      vitest) case "$t" in
                *"vitest run"*) add "APP_${app}_TEST_SCOPED" "$(printf '%s' "$t" | sed 's/vitest run/vitest related --run/') --passWithNoTests {files}" ;;
                *) note "$app: TEST ($t) does not call 'vitest run' directly — set APP_${app}_TEST_SCOPED by hand (e.g. 'npx vitest related --run --passWithNoTests {files}')" ;;
              esac ;;
      flutter) case "$t" in "flutter test"*) add "APP_${app}_TEST_SCOPED" "flutter test {tests}" ;; *) note "$app: set APP_${app}_TEST_SCOPED='flutter test {tests}' by hand" ;; esac ;;
      pytest)
        case "$t" in
          "uv run pytest"*) add "APP_${app}_TEST_SCOPED" "uv run pytest {tests}" ;;
          "poetry run pytest"*) add "APP_${app}_TEST_SCOPED" "poetry run pytest {tests}" ;;
          "python3 -m pytest"*) add "APP_${app}_TEST_SCOPED" "python3 -m pytest {tests}" ;;
          "python -m pytest"*) add "APP_${app}_TEST_SCOPED" "python -m pytest {tests}" ;;
          *"/python -m pytest"*|*"/python3 -m pytest"*|*"/python.exe -m pytest"*) add "APP_${app}_TEST_SCOPED" "${t%%-m pytest*}-m pytest {tests}" ;;
          *"/pytest"|*"/pytest "*) add "APP_${app}_TEST_SCOPED" "${t%%pytest*}pytest {tests}" ;;
          *) add "APP_${app}_TEST_SCOPED" "pytest {tests}" ;;
        esac ;;
      *) note "$app: TEST_PARSER=${p:-exit} names no tests — G5 keeps running the whole suite (no TEST_SCOPED)" ;;
    esac
    npm_script "$t" && [ -z "$(ev "$app" TEST_FILES)" ] && case "$p" in jest|vitest) add "APP_${app}_TEST_FILES" "$t$(script_sep "$t"){tests}" ;; esac
    if [ -z "$(ev "$app" TEST_ALL_RE)" ] && case "$p" in jest|vitest|flutter|pytest) true ;; *) false ;; esac; then
      if [ "$d" = . ]; then pre='(^|/)'; else pre="^$d/"; fi
      extra=""; case " $(ev "$app" PACKS) " in *" prisma "*) extra='|prisma/schema\.prisma' ;; esac
      if [ "$p" = flutter ]; then add "APP_${app}_TEST_ALL_RE" "${pre}pubspec\\.(yaml|lock)\$"
      elif [ "$p" = pytest ]; then add "APP_${app}_TEST_ALL_RE" "${pre}(pyproject\\.toml|uv\\.lock|poetry\\.lock|requirements[^/]*\\.txt|conftest\\.py|pytest\\.ini)\$"
      else add "APP_${app}_TEST_ALL_RE" "${pre}(package(-lock)?\\.json|pnpm-lock\\.yaml|yarn\\.lock|(jest|vite|vitest)\\.config\\.[cm]?[jt]s|tsconfig[^/]*\\.json${extra})\$"; fi
    fi
  fi
  # ── 0.19/0.20: G12 times the changed test files (0.20: flutter and Gradle too); a change to shared e2e setup runs the whole e2e suite ──
  if [ -n "$t" ] && [ -z "$(ev "$app" TEST_TIMED)" ]; then case "$p" in jest|vitest) ;; *)
    tc="$(g12_timed_cmd "$app")"
    if [ -n "$tc" ]; then
      note "$app: G12 now times its changed test files by itself (0.20, $(g12_format "$app" "$tc")): $tc — nothing to add; APP_${app}_TEST_SLOW_MS sets the budget (default 300 ms per test)"
    else
      note "$app: G12 cannot time its tests (TEST_PARSER=${p:-exit}) — optional: APP_${app}_TEST_TIMED='<runs {files} one file at a time, report to {out}>' with APP_${app}_TEST_TIMED_FORMAT=jest-json|flutter-json|junit-xml (junit-xml: {out} is a directory of JUnit XML files — any tool that writes them, e.g. … | xcbeautify --report junit --report-path {out})"
    fi ;; esac
  fi
  e="$(ev "$app" E2E)"
  if [ -n "$e" ] && [ "${SDLC_E2E:-auto}" != off ] && [ -z "$(ev "$app" E2E_ALL_RE)" ]; then
    case "$(ev "$app" E2E_PARSER)|$e" in "playwright|"*|"|"*playwright*) ;; *)
      if [ "$d" = . ]; then pre='^'; else pre="^$d/"; fi
      note "$app: optional — APP_${app}_E2E_ALL_RE='${pre}<folder of the e2e fixtures, helpers and global setup>/' runs the whole e2e suite when shared setup changes" ;; esac
  fi
  # ── 0.12: the agent starts the dev servers for e2e ──
  if [ "${SDLC_E2E:-auto}" != off ] && [ -z "$(ev "$app" START)" ] && ! is_mobile "$app"; then
    s="$(dev_script "$app")"
    if [ -n "$s" ]; then
      add "APP_${app}_START" "$s"
      u="$(ev "$app" E2E_URLS | awk '{print $1}')"
      if [ -n "$u" ]; then add "APP_${app}_START_URL" "$(printf '%s' "$u" | sed -E 's/\$\{[A-Za-z_]+:-([^}]*)\}/\1/g')"
      else note "$app: optional — APP_${app}_START_URL='http://localhost:<port>' lets 'sdlc e2e up' wait for exactly this server"; fi
    fi
  fi
done
if printf '%s' "$ADD" | grep -q '_START='; then add SDLC_E2E_START agent; fi
case "${SDLC_E2E_DB:-}" in dedicated)
  # ── 0.21: every e2e run can start on a fresh copy of the test DB ──
  [ -z "${SDLC_TESTDB_RESET:-}" ] && note "optional — SDLC_TESTDB_RESET=run: every e2e run starts on a fresh copy of the test DB (PostgreSQL: copied from a template in about a second; the server on it restarts each run) — docs/test-db.vi.md" ;; *)
  [ "${SDLC_E2E:-auto}" != off ] && for app in ${SDLC_APPS:-}; do case " $(ev "$app" PACKS) " in *" prisma "*)
    note "e2e runs on the dev database (SDLC_E2E_DB=${SDLC_E2E_DB:-unset}) — a separate test DB: /ai-sdlc:testdb (asks first, then creates it)"; break ;; esac; done ;;
esac

# ── 0.22: G1 trace tags are off unless the config asks for them ──
[ -z "${SDLC_TRACE_TAG:-}" ] && note "G1 trace tags are off by default since 0.22 (git log already ties a test to its change; a missing tag caused one red gate run in four) — SDLC_TRACE_TAG=fail keeps requiring them, warn only reports"

# ── 0.14: the pre-push hook asks sdlc ready (the pushed code must be verified and reviewed) ──
hp="$(git rev-parse --git-path hooks/pre-push)"
[ -f "$hp" ] && ! grep -q 'ready --push' "$hp" && note "the pre-push hook predates 0.14 (it does not check sdlc ready) — re-install it: bash ai-sdlc/bin/sdlc install-git-hooks"

# ── 0.30: Antigravity / Gemini CLI local adapter files ──
CORE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
if [ -f "$ROOT/.agent/rules/ai-sdlc.md" ] && [ "$APPLY" = 1 ]; then
  bash "$CORE_DIR/bin/sdlc" host-setup >/dev/null 2>&1 || true
elif ! bash "$CORE_DIR/bin/sdlc" host-setup --check >/dev/null 2>&1; then
  note "optional — use Gemini CLI or Antigravity IDE on this project too: bash ai-sdlc/bin/sdlc host-setup (writes git-excluded .agent/ rules & workflows, .antigravityignore, .geminiignore)"
fi

if [ -z "$ADD" ]; then echo "config is up to date — nothing to add"
else
  if [ "$APPLY" = 1 ]; then
    { printf '\n# ── added by sdlc upgrade (%s) — edit freely ──\n' "$(date '+%Y-%m-%d')"; printf '%s' "$ADD"; } >> "$CONFIG"
    echo "added to $CONFIG:"
  else echo "would add to $CONFIG (run again with --apply to write it):"; fi
  printf '%s' "$ADD" | sed 's/^/  /'
fi
[ -n "$NOTES" ] && { echo "notes:"; printf '%s' "$NOTES"; }
[ "$APPLY" = 1 ] && [ -n "$ADD" ] && echo "check: bash ai-sdlc/bin/sdlc doctor"
exit 0
