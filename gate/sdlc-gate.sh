#!/usr/bin/env bash
# AI-SDLC gate engine. Project behaviour comes from ai-sdlc/sdlc.config.sh; numbers from ai-sdlc/baseline.env.
# Usage: sdlc-gate.sh [--fast|--prepush|--full] [--quiet] [--update-baseline]
#   --fast     pre-commit : G0 G1 G2 G3 G6 G8
#   --prepush  before push: + G4 G7 G9
#   --full     before PR  : + G5            (default)
#   --quiet    print only FAIL/WARN lines and the summary
#   --reset-baseline  HUMAN ONLY: set typecheck/test baselines to what is measured now, even if worse (accepting existing debt)
#   --no-cache measure lint/typecheck/tests again even if this exact code already passed (use after changing dependencies)
#   --e2e      (with --full) run the applicable e2e suites after every other gate is green, then judge G10
#   --update-baseline  ratchet baseline.env toward measured values (never loosens it)
# Exit: 0 pass · 1 failed gate · 2 blind gate (nothing was measured) or config error
# Bash 3.2 compatible (macOS default shell).
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not inside a git repo"; exit 2; }
cd "$ROOT" || exit 2
CONFIG="${SDLC_CONFIG:-ai-sdlc/sdlc.config.sh}"
[ -f "$CONFIG" ] || { echo "missing $CONFIG — run the ai-sdlc:init skill first"; exit 2; }
# shellcheck source=/dev/null
. "$CONFIG"
CORE="$(cd "$(dirname "$0")/.." && pwd)"

MODE="--full"; QUIET=0; UPDATE_BASELINE=0; RUN_E2E=0; NO_CACHE=0; RESET_BASELINE=0
for a in "$@"; do
  case "$a" in
    --fast|--prepush|--full) MODE="$a" ;;
    --quiet) QUIET=1 ;;
    --e2e) RUN_E2E=1 ;;
    --no-cache) NO_CACHE=1 ;;
    --reset-baseline) RESET_BASELINE=1 ;;
    --update-baseline) UPDATE_BASELINE=1 ;;
    *) echo "unknown flag: $a"; exit 2 ;;
  esac
done

BASE_BRANCH="${SDLC_BASE_BRANCH:-main}"
BASELINE_FILE="${SDLC_BASELINE_FILE:-ai-sdlc/baseline.env}"
STATE_DIR="ai-sdlc/.state"
# shellcheck source=/dev/null
[ -f "$BASELINE_FILE" ] && . "$BASELINE_FILE"

FAILS=0; WARNS=0; RAN=0
ok()   { [ "$QUIET" = 1 ] || printf '[ OK ]   %s\n' "$*"; RAN=$((RAN+1)); }
bad()  { printf '[ FAIL ] %s\n' "$*"; FAILS=$((FAILS+1)); RAN=$((RAN+1)); }
warn() { printf '[ WARN ] %s\n' "$*"; WARNS=$((WARNS+1)); RAN=$((RAN+1)); }
skip() { [ "$QUIET" = 1 ] || printf '[ SKIP ] %s\n' "$*"; }
hdr()  { [ "$QUIET" = 1 ] || printf '\n── %s\n' "$*"; }
strip_ansi() { LC_ALL=C sed -e $'s/\x1b\\[[0-9;]*[A-Za-z]//g'; }
hhmm() { date -r "$1" '+%H:%M' 2>/dev/null || date -d "@$1" '+%H:%M' 2>/dev/null; }   # epoch → HH:MM (BSD date -r, GNU date -d)
appvar() { eval "printf '%s' \"\${APP_$1_$2:-}\""; }   # appvar <app> <FIELD>
basevar() { eval "printf '%s' \"\${BASELINE_$1_$2:-}\""; }  # basevar <METRIC> <app>

set_baseline() { # <var> <value>  (writes/replaces one line)
  local var="$1" val="$2"
  [ -f "$BASELINE_FILE" ] || : > "$BASELINE_FILE"
  if grep -qE "^$var=" "$BASELINE_FILE"; then
    sed -i '' -e "s/^$var=.*/$var=$val/" "$BASELINE_FILE" 2>/dev/null || sed -i -e "s/^$var=.*/$var=$val/" "$BASELINE_FILE"
  else
    printf '%s=%s\n' "$var" "$val" >> "$BASELINE_FILE"
  fi
  printf '        ↳ baseline: %s=%s\n' "$var" "$val"
}

# ── changed files ──────────────────────────────────────────────────────────────
MERGE_BASE="$(git merge-base HEAD "$BASE_BRANCH" 2>/dev/null || true)"
collect() {
  if [ "$MODE" = "--fast" ]; then
    git diff --cached --name-only --diff-filter=ACMR
  else
    [ -n "$MERGE_BASE" ] && git diff --name-only --diff-filter=ACMR "$MERGE_BASE"...HEAD
    git diff --name-only --diff-filter=ACMR
    git diff --cached --name-only --diff-filter=ACMR
    git ls-files --others --exclude-standard
  fi
}
FILES="$(collect 2>/dev/null | grep -v '^$' | sort -u || true)"
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
FILE_CNT="$(printf '%s\n' "$FILES" | grep -c . || true)"
printf 'AI-SDLC gate · mode=%s · branch=%s · base=%s · files=%s\n' "$MODE" "$BRANCH" "$BASE_BRANCH" "${FILE_CNT:-0}"

app_dir() { local d; d="$(appvar "$1" DIR)"; printf '%s' "${d:-$1}"; }
touched() { local d; d="$(app_dir "$1")"; [ "$d" = "." ] && [ -n "$FILES" ] && return 0; printf '%s\n' "$FILES" | grep -qE "^$d/"; }
files_in() { # <app> <regex> → paths relative to repo root
  local d; d="$(app_dir "$1")"
  if [ "$d" = "." ]; then printf '%s\n' "$FILES" | grep -E "$2" || true
  else printf '%s\n' "$FILES" | grep -E "^$d/" | grep -E "$2" || true; fi
}
rel_to_app() { local d; d="$(app_dir "$1")"; if [ "$d" = "." ]; then cat; else sed "s|^$d/||"; fi; }
has_pack() { case " $(appvar "$1" PACKS) " in *" $2 "*) return 0 ;; esac; return 1; }

for p in "$CORE"/gate/packs/*.sh; do . "$p"; done   # shellcheck source=/dev/null

lint_err_count() { # stdin = linter output → number of errors (eslint "✖ N problems (E errors…" else "line:col error" rows)
  local t e; t="$(strip_ansi)"
  e="$(printf '%s\n' "$t" | grep -oE '✖ [0-9]+ problems? \([0-9]+ errors?' | tail -1 | grep -oE '\([0-9]+' | tr -d '(')"
  [ -z "$e" ] && e="$(printf '%s\n' "$t" | grep -cE '^[[:space:]]+[0-9]+:[0-9]+[[:space:]]+error' || true)"
  printf '%s' "${e:-0}"
}

type_sig_of() { # <err_re> <log line> → "file: <err_re match>". Line/col move with edits and tsc prints unions in an unstable
  # order, so neither the position nor the message text is part of the signature — only the file and the error code.
  local f; f="$(printf '%s' "$2" | sed -E 's/^[[:space:]]*//; s/[(:].*$//')"
  printf '%s: %s\n' "$f" "$(printf '%s' "$2" | grep -oE "$1" | head -1)"
}
type_sigs() { # <err_re>, stdin = typecheck log → sorted error signatures (a multiset: one line per error)
  local line; strip_ansi | grep -E "$1" | while IFS= read -r line; do type_sig_of "$1" "$line"; done | LC_ALL=C sort
}
type_new_lines() { # <err_re> <log> <new sigs> → the log lines of the errors whose signature is new
  local line; strip_ansi < "$2" | grep -E "$1" | while IFS= read -r line; do
    printf '%s\n' "$3" | grep -qxF -- "$(type_sig_of "$1" "$line")" && printf '%s\n' "$line"
  done
}
type_owners() { # <app> <err_re>, stdin = typecheck log → " file (last author)" for each file with errors
  local d f who; d="$(app_dir "$1")"
  type_sigs "$2" | sed -E 's/: .*$//' | sort -u | while IFS= read -r f; do
    [ -z "$f" ] && continue
    if [ "$d" = "." ]; then who="$(git log -1 --format=%an -- "$f" 2>/dev/null)"; else who="$(git log -1 --format=%an -- "$d/$f" 2>/dev/null)"; fi
    printf ' %s (%s)' "$f" "${who:-?}"
  done
}
base_type_sigs() { # <app> <cmd> <err_re> → prints the path of the error signatures measured at the merge base; 1 = could not measure
  # Runs the typecheck in a throw-away worktree of the merge base, with the app's installed dependencies linked in
  # (APP_<id>_TYPECHECK_BASE_LINKS, default node_modules). Cached per merge base + command, so it runs once per base commit.
  local app="$1" cmd="$2" re="$3" d key out tmp wt l links
  [ -n "$MERGE_BASE" ] || return 1
  links="$(appvar "$app" TYPECHECK_BASE_LINKS)"; links="${links:-node_modules}"
  d="$(app_dir "$app")"
  key="$(printf 'v2|%s|%s|%s|%s' "$MERGE_BASE" "$cmd" "$re" "$links" | shasum | cut -c1-12)"
  out="$ROOT/$STATE_DIR/g4-base-$app-$key.sigs"
  [ -f "$out.done" ] && { printf '%s' "$out"; return 0; }
  mkdir -p "$ROOT/$STATE_DIR" || return 1
  tmp="$(mktemp -d)" || return 1; wt="$tmp/base"
  git worktree add --detach -q "$wt" "$MERGE_BASE" >/dev/null 2>&1 || { rm -rf "$tmp"; return 1; }
  for l in $links; do
    [ -e "$ROOT/$d/$l" ] && [ ! -e "$wt/$d/$l" ] && ln -s "$ROOT/$d/$l" "$wt/$d/$l"
  done
  (cd "$wt/$d" && eval "$cmd") > "$tmp/log" 2>&1
  type_sigs "$re" < "$tmp/log" > "$out"
  git worktree remove --force "$wt" >/dev/null 2>&1; rm -rf "$tmp"
  : > "$out.done"; printf '%s' "$out"
}

# ── G0 ENV ─────────────────────────────────────────────────────────────────────
hdr "G0 ENV — environment must be right before any error is trusted"
G0_BAD=0
for app in ${SDLC_APPS:-}; do
  for pack in $(appvar "$app" PACKS); do
    fn="pack_${pack}_env"
    if type "$fn" >/dev/null 2>&1; then "$fn" "$app" "$(app_dir "$app")" || G0_BAD=1; fi
  done
done
[ "$G0_BAD" = 1 ] && printf '        ↳ G0 is red: do NOT trust G3/G4/G5 below. Fix the environment, then re-run.\n'

# ── G6 BRANCH ──────────────────────────────────────────────────────────────────
hdr "G6 BRANCH — no code changes on protected branches"
NON_DOC="$(printf '%s\n' "$FILES" | grep -vE '(\.md$|^ai-sdlc/)' | grep -v '^$' || true)"
if printf ' %s ' "${SDLC_PROTECTED_BRANCHES:-main}" | grep -qF " $BRANCH "; then
  if [ -z "$FILES" ]; then skip "G6: nothing changed"
  elif [ -z "$NON_DOC" ]; then warn "G6: on '$BRANCH' but only docs changed — allowed"
  else bad "G6: code changed on protected branch '$BRANCH' ⇒ git checkout -b ${SDLC_BRANCH_PREFIX:-feat/}<slug>"; fi
else
  ok "G6: branch '$BRANCH'"
fi

# ── G1 TRACE ───────────────────────────────────────────────────────────────────
hdr "G1 TRACE — new/changed tests carry the trace tag"
TESTS=""
for app in ${SDLC_APPS:-}; do
  re="$(appvar "$app" TEST_RE)"; [ -n "$re" ] && TESTS="$TESTS
$(files_in "$app" "$re")"
done
TESTS="$(printf '%s\n' "$TESTS" | grep -v '^$' | sort -u || true)"
if [ -z "$TESTS" ]; then
  skip "G1: no test files in the diff"
else
  PREFIX="${SDLC_BRANCH_PREFIX:-feat/}"; EXPECT=""
  case "$BRANCH" in "$PREFIX"*) EXPECT="@${BRANCH#"$PREFIX"}" ;; esac
  BADF=""
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    if [ -n "$EXPECT" ]; then grep -qF -- "$EXPECT" "$f" || BADF="$BADF $f"
    else grep -qE '@[A-Za-z][A-Za-z0-9._-]*-[A-Za-z0-9]' "$f" || BADF="$BADF $f"; fi
  done <<< "$TESTS"
  if [ -n "$BADF" ]; then bad "G1: test files missing tag ${EXPECT:-@<task>}:$BADF"
  else ok "G1: all test files in the diff carry ${EXPECT:-a trace tag}"; fi
fi

# ── G2 SECRET ──────────────────────────────────────────────────────────────────
hdr "G2 SECRET — includes .md files"
SECRET_RE='(-----BEGIN [A-Z ]*PRIVATE KEY-----|"private_key"[[:space:]]*:|sk-[A-Za-z0-9_-]{20,}|sk-ant-[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{30,}|xox[baprs]-[A-Za-z0-9-]{10,}|gh[pousr]_[A-Za-z0-9]{30,}|ATBB[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16})'
[ -n "${SDLC_SECRET_EXTRA_RE:-}" ] && SECRET_RE="$SECRET_RE|$SDLC_SECRET_EXTRA_RE"
HITS=""
printf '%s\n' "$FILES" | grep -qE '(^|/)\.env(\.[A-Za-z0-9_-]+)?$' && \
  printf '%s\n' "$FILES" | grep -E '(^|/)\.env(\.[A-Za-z0-9_-]+)?$' | grep -vqE '\.(example|sample|template)$' && HITS="$HITS\n  an .env file is in the diff"
while IFS= read -r f; do
  [ -f "$f" ] || continue
  case "$f" in */node_modules/*|*.lock|*package-lock.json|*.png|*.jpg|*.jpeg|*.gif|*.pdf|*.jar|*.keystore) continue ;; esac
  M="$(grep -nEo "$SECRET_RE" "$f" 2>/dev/null | head -3 | cut -c1-60 || true)"
  [ -n "$M" ] && HITS="$HITS\n  $f: $(printf '%s' "$M" | tr '\n' ';')"
done <<< "$FILES"
if [ -n "$HITS" ]; then bad "G2: possible secret in diff:$(printf '%b' "$HITS")"
else ok "G2: no secrets found"; fi

# ── G8 MIGRATION (pack hooks) ─────────────────────────────────────────────────
hdr "G8 MIGRATION — schema changes ship a new migration; committed migrations are immutable"
G8_RAN=0
for app in ${SDLC_APPS:-}; do
  for pack in $(appvar "$app" PACKS); do
    fn="pack_${pack}_migration"
    if type "$fn" >/dev/null 2>&1; then G8_RAN=1; "$fn" "$app" "$(app_dir "$app")"; fi
  done
done
[ "$G8_RAN" = 0 ] && skip "G8: no pack with migration rules"

# ── result cache: lint + typecheck + tests are the slow gates; identical code that already passed them is not measured twice ──
# shellcheck source=/dev/null
. "$CORE/gate/treehash.sh"
CACHE_FILE="$STATE_DIR/gate-cache"; CACHE_HIT=0; CACHE_KEY=""
case "$MODE" in --prepush) RANK=2 ;; --full) RANK=3 ;; *) RANK=1 ;; esac
if [ "$RANK" -ge 2 ] && [ "$NO_CACHE" = 0 ] && [ "$UPDATE_BASELINE" = 0 ]; then
  CACHE_KEY="$(printf '%s|%s|%s|%s' "$(tree_hash .)" "$MERGE_BASE" "$(shasum < "$CONFIG" | cut -c1-12)" "$(shasum < "$BASELINE_FILE" 2>/dev/null | cut -c1-12)" | shasum | cut -c1-16)"
  CACHE_HIT_INFO="$(awk -F'|' -v k="$CACHE_KEY" -v r="$RANK" '$1==k && $2>=r{print $3"|"$4; exit}' "$CACHE_FILE" 2>/dev/null)"
  [ -n "$CACHE_HIT_INFO" ] && CACHE_HIT=1
fi
if [ "$CACHE_HIT" = 1 ]; then
  hdr "G3 LINT · G4 TYPECHECK · G5 TEST — remembered"
  RAN=$((RAN+1)); printf '[ OK ]   %s\n' "G3/G4/G5: cached — this exact code, config and baseline already passed ${CACHE_HIT_INFO#*|} at $(hhmm "${CACHE_HIT_INFO%%|*}") (key $CACHE_KEY). Not measured again; --no-cache forces it"
else
# ── G3 LINT (changed files only) ───────────────────────────────────────────────
hdr "G3 LINT — changed files must be lint-clean (never a --fix script)"
G3_RAN=0
for app in ${SDLC_APPS:-}; do
  cmd="$(appvar "$app" LINT)"; [ -z "$cmd" ] && continue
  LF="$(files_in "$app" "$(appvar "$app" SRC_RE)")"; [ -z "$LF" ] && continue
  case "$cmd" in
    *"{files}"*) REL="$(printf '%s\n' "$LF" | rel_to_app "$app" | tr '\n' ' ')"; run="${cmd//\{files\}/$REL}" ;;
    *) [ "$MODE" = "--fast" ] && { skip "G3 ($app): whole-project lint skipped in --fast"; continue; }; run="$cmd" ;;
  esac
  G3_RAN=1; LOG="/tmp/sdlc-g3-$app.log"
  if (cd "$(app_dir "$app")" && eval "$run" >"$LOG" 2>&1); then ok "G3 ($app): $(printf '%s\n' "$LF" | grep -c .) file(s) lint-clean"
  else
    # Lint errors exist. Fail only for errors this change ADDED: compare each changed file with its version at the merge base.
    # A file that did not exist at the base must be clean. No stdin linter configured / no merge base ⇒ the old strict rule.
    stdin_cmd="$(appvar "$app" LINT_STDIN)"
    [ -z "$stdin_cmd" ] && case "$cmd" in *eslint*) stdin_cmd='npx eslint --stdin --stdin-filename {file}' ;; esac
    NEWERR=""; OLDERR=""; ADIR="$(app_dir "$app")"
    if [ -n "$stdin_cmd" ] && [ -n "$MERGE_BASE" ] && case "$cmd" in *"{files}"*) true ;; *) false ;; esac; then
      while IFS= read -r rf; do
        [ -z "$rf" ] && continue
        arel="$(printf '%s\n' "$rf" | rel_to_app "$app")"
        out_cur="$( (cd "$ADIR" && eval "${cmd//\{files\}/$arel}") 2>&1 )"; ec="$(printf '%s' "$out_cur" | lint_err_count)"
        [ "$ec" -eq 0 ] && continue
        if git cat-file -e "$MERGE_BASE:$rf" 2>/dev/null; then
          out_base="$(git show "$MERGE_BASE:$rf" | (cd "$ADIR" && eval "${stdin_cmd//\{file\}/$arel}") 2>&1 )"; eb="$(printf '%s' "$out_base" | lint_err_count)"
        else eb=0; fi
        if [ "$ec" -gt "$eb" ]; then NEWERR="${NEWERR} ${rf}(${eb} -> ${ec} errors)"; else OLDERR="${OLDERR} ${rf}(${ec} errors)"; fi
      done <<< "$LF"
    else NEWERR="(cannot compare with the base: set APP_${app}_LINT_STDIN) see $LOG"; fi
    if [ -n "$NEWERR" ]; then bad "G3 ($app): lint errors ADDED by this change:$NEWERR — $LOG"
    else warn "G3 ($app): lint errors in changed files, none added by this change (already at the base):$OLDERR"; fi
  fi
done
[ "$G3_RAN" = 0 ] && skip "G3: no lintable source files in the diff"

# ── G4 TYPECHECK (ratchet) ─────────────────────────────────────────────────────
if [ "$MODE" = "--fast" ]; then skip "G4: runs in --prepush/--full"
else
  hdr "G4 TYPECHECK — error count may not rise above baseline"
  G4_RAN=0
  for app in ${SDLC_APPS:-}; do
    cmd="$(appvar "$app" TYPECHECK)"; [ -z "$cmd" ] && continue
    touched "$app" || continue
    G4_RAN=1; LOG="/tmp/sdlc-g4-$app.log"
    (cd "$(app_dir "$app")" && eval "$cmd" >"$LOG" 2>&1); RC=$?
    ERR_RE="$(appvar "$app" TYPECHECK_ERR_RE)"
    if [ -n "$ERR_RE" ]; then N="$(strip_ansi < "$LOG" | grep -cE "$ERR_RE" || true)"
    else N=$([ "$RC" = 0 ] && echo 0 || echo 1); fi
    B="$(basevar TYPECHECK "$app")"
    if [ -z "$B" ]; then warn "G4 ($app): no baseline (measured $N) — run with --update-baseline"
      [ "$UPDATE_BASELINE" = 1 ] && set_baseline "BASELINE_TYPECHECK_$app" "$N"
    elif [ "$N" -gt "$B" ] && [ "$RESET_BASELINE" = 1 ]; then warn "G4 ($app): baseline raised $B → $N by the user's decision"; set_baseline "BASELINE_TYPECHECK_$app" "$N"
    elif [ "$N" -gt "$B" ] && [ -n "$ERR_RE" ] && BSIGS="$(base_type_sigs "$app" "$cmd" "$ERR_RE")"; then
      # Above the baseline: fail only for errors this change ADDED. Errors identical at the merge base are someone else's debt.
      NEWSIGS="$(type_sigs "$ERR_RE" < "$LOG" | LC_ALL=C comm -23 - "$BSIGS")"
      if [ -z "$NEWSIGS" ]; then
        warn "G4 ($app): $N type errors > baseline $B, none added by this change (the same errors are on $BASE_BRANCH) — owners:$(type_owners "$app" "$ERR_RE" < "$LOG") — $LOG"
      else
        bad "G4 ($app): $(printf '%s\n' "$NEWSIGS" | grep -c .) type error(s) ADDED by this change (not at the merge base) — $LOG"
        type_new_lines "$ERR_RE" "$LOG" "$NEWSIGS" | head -5 | cut -c1-240 | sed 's/^/        ↳ /'
      fi
    elif [ "$N" -gt "$B" ]; then bad "G4 ($app): $N type errors > baseline $B — $LOG ⇒ could not measure the merge base to tell old errors from new; if these errors already exist on the base branch the user can accept them with  bash ai-sdlc/bin/sdlc gate --full --reset-baseline"
    elif [ "$N" -lt "$B" ]; then ok "G4 ($app): $N < baseline $B"
      if [ "$UPDATE_BASELINE" = 1 ]; then set_baseline "BASELINE_TYPECHECK_$app" "$N"; else printf '        ↳ improvement: re-run with --update-baseline to lock it in\n'; fi
    else ok "G4 ($app): $N = baseline"; fi
  done
  [ "$G4_RAN" = 0 ] && skip "G4: no touched app with a typecheck command"
fi

# ── G5 TEST (ratchet) ──────────────────────────────────────────────────────────
parse_tests() { # <parser> <log> → "failed passed" (passed may be -)
  local p="$1" log="$2" f="" ps=""
  case "$p" in
    jest)
      f="$(strip_ansi < "$log" | grep -E '^Test Suites:' | grep -oE '[0-9]+ failed' | grep -oE '[0-9]+' | head -1)"
      ps="$(strip_ansi < "$log" | grep -E '^Tests:' | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | head -1)" ;;
    vitest)
      f="$(strip_ansi < "$log" | grep -E 'Test Files' | grep -oE '[0-9]+ failed' | grep -oE '[0-9]+' | tail -1)"
      ps="$(strip_ansi < "$log" | grep -E '^ *Tests ' | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | tail -1)" ;;
    flutter)
      local last; last="$(strip_ansi < "$log" | grep -oE '\+[0-9]+( ~[0-9]+)?( -[0-9]+)?:' | tail -1)"
      ps="$(printf '%s' "$last" | grep -oE '^\+[0-9]+' | tr -d '+')"
      f="$(printf '%s' "$last" | grep -oE ' -[0-9]+' | tr -d ' -')" ;;
  esac
  printf '%s %s' "${f:-0}" "${ps:--}"
}
if [ "$MODE" != "--full" ]; then skip "G5: runs in --full only"
else
  hdr "G5 TEST — failures may not rise; passed-test floor may not drop"
  G5_RAN=0
  for app in ${SDLC_APPS:-}; do
    cmd="$(appvar "$app" TEST)"; [ -z "$cmd" ] && continue
    touched "$app" || { skip "G5 ($app): not touched"; continue; }
    G5_RAN=1; LOG="/tmp/sdlc-g5-$app.log"
    (cd "$(app_dir "$app")" && eval "$cmd" >"$LOG" 2>&1); RC=$?
    PARSER="$(appvar "$app" TEST_PARSER)"
    if [ -z "$PARSER" ] || [ "$PARSER" = "exit" ]; then
      if [ "$RC" = 0 ]; then ok "G5 ($app): tests pass (exit 0)"; else bad "G5 ($app): tests failed (exit $RC) — $LOG"; fi
      continue
    fi
    read -r F P <<< "$(parse_tests "$PARSER" "$LOG")"
    BF="$(basevar TEST_FAILED "$app")"; BF="${BF:-0}"
    BP="$(basevar TEST_PASSED "$app")"
    if [ "$F" = 0 ] && [ "$P" = "-" ] && [ "$RC" != 0 ]; then
      bad "G5 ($app): runner exited $RC and printed no summary — $LOG"
    elif [ "$F" -gt "$BF" ]; then bad "G5 ($app): $F failing > baseline $BF (passed: $P) — $LOG"
    elif [ "$P" != "-" ] && [ -n "$BP" ] && [ "$P" -lt "$BP" ]; then bad "G5 ($app): only $P passed < floor $BP ⇒ tests deleted/skipped? — $LOG"
    else
      ok "G5 ($app): $F failing ≤ $BF · $P passed ≥ ${BP:-?}"
      if [ "$UPDATE_BASELINE" = 1 ]; then
        [ "$F" -lt "$BF" ] && set_baseline "BASELINE_TEST_FAILED_$app" "$F"
        [ "$P" != "-" ] && { [ -z "$BP" ] || [ "$P" -gt "$BP" ]; } && set_baseline "BASELINE_TEST_PASSED_$app" "$P"
      fi
    fi
    note="$(appvar "$app" TEST_NOTE)"; [ -n "$note" ] && printf '        ↳ %s\n' "$note"
  done
  [ "$G5_RAN" = 0 ] && skip "G5: no touched app with a test command"
fi

fi   # end of the cached block (G3/G4/G5)

# ── G7 DATA-STATE DRIFT ────────────────────────────────────────────────────────
if [ "$MODE" = "--fast" ] || [ "${SDLC_DATA_STATE:-off}" != "on" ]; then skip "G7: off or --fast"
else
  hdr "G7 DATA-STATE — touching an UNKNOWN area requires an audit in the same change"
  DS="ai-sdlc/data-state.md"
  UNK="$(sed -n 's/.*DATA-STATE-UNKNOWN:\(.*\)-->.*/\1/p' "$DS" 2>/dev/null | tr -s ' \t' '\n' | grep -v '^$' || true)"
  if [ -z "$UNK" ]; then ok "G7: no UNKNOWN areas declared"
  else
    HIT=""; while IFS= read -r n; do printf '%s\n' "$FILES" | grep -qF -- "$n" && HIT="$HIT $n"; done <<< "$UNK"
    if [ -n "$HIT" ]; then warn "G7: diff touches UNKNOWN area(s):$HIT ⇒ audit MOCK/REAL and update $DS in this change"
    else ok "G7: no UNKNOWN area touched"; fi
  fi
fi

# ── G9 RULES DRIFT ─────────────────────────────────────────────────────────────
if [ "$MODE" = "--fast" ]; then skip "G9: runs in --prepush/--full"
elif [ ! -d ai-sdlc/rules ] && [ ! -d ai-sdlc/specs ]; then skip "G9: no ai-sdlc/rules/ or specs/"
else
  hdr "G9 RULES/SPECS — golden files and spec paths must still exist"
  MISSING=""; CHECKED=0
  while IFS= read -r gf; do
    st="$(awk 'NR==1&&$0!="---"{exit} NR>1&&$0=="---"{exit} /^status:/{print $2; exit}' "$gf")"
    [ "$st" = confirmed ] || [ "$st" = draft ] || continue
    for tok in $(grep -oE '`[^`]+`' "$gf" | tr -d '`' | grep -E '/' | grep -vE '^<|[[:space:]*<>]' || true); do
      CHECKED=$((CHECKED+1)); [ -e "$tok" ] || MISSING="$MISSING ${gf#ai-sdlc/rules/}:$tok"
    done
  done <<< "$( [ -d ai-sdlc/rules ] && find ai-sdlc/rules -name 'golden-files.md' | sort)"
  while IFS= read -r sf; do
    [ -z "$sf" ] && continue
    st="$(awk 'NR==1&&$0!="---"{exit} NR>1&&$0=="---"{exit} /^status:/{print $2; exit}' "$sf")"
    [ "$st" = confirmed ] || [ "$st" = draft ] || continue
    for pre in $(awk 'NR==1&&$0!="---"{exit} NR>1&&$0=="---"{exit} /^paths:/{sub(/^paths:[ \t]*/,""); print; exit}' "$sf"); do
      CHECKED=$((CHECKED+1)); [ -e "$pre" ] || MISSING="$MISSING ${sf#ai-sdlc/specs/}:$pre"
    done
  done <<< "$( [ -d ai-sdlc/specs ] && find ai-sdlc/specs -name '*.md' ! -name index.md | sort)"
  if [ -n "$MISSING" ]; then warn "G9: path(s) no longer exist:$MISSING ⇒ update ai-sdlc/rules or specs (the user re-confirms)"
  elif [ "$CHECKED" -eq 0 ]; then skip "G9: no filled golden-files.md / spec paths yet"
  else ok "G9: $CHECKED rules/specs path(s) exist"; fi
fi

# ── G10 E2E ────────────────────────────────────────────────────────────────────
if [ "$MODE" != "--full" ]; then skip "G10: runs in --full only"
elif [ "${SDLC_E2E:-auto}" = off ]; then skip "G10: SDLC_E2E=off"
else
  hdr "G10 E2E — applicable end-to-end tests must have passed on the current code"
  if [ "$RUN_E2E" = 1 ]; then
    if [ "$FAILS" -eq 0 ]; then
      if bash "$CORE/gate/e2e.sh" status --machine 2>/dev/null | awk -F'|' '$2=="MISSING"||$2=="STALE"||$2=="FAIL"||$2=="NOTREADY"{f=1} END{exit !f}'; then
        bash "$CORE/gate/e2e.sh" run >/tmp/sdlc-e2e-run.log 2>&1
      else skip "G10: e2e already passed on the current code — not run again"; fi
    else warn "G10: e2e not run — fix the red gates above first (e2e writes to the test database)"; fi
  fi
  G10_ANY=0
  while IFS='|' read -r e_app e_st e_det; do
    [ -z "$e_app" ] && continue; G10_ANY=1
    case "$e_st" in
      PASS)     ok "G10 ($e_app): e2e passed on the current code — $e_det" ;;
      WAIVED)   warn "G10 ($e_app): e2e waived by the user — $e_det" ;;
      NOSPEC)   warn "G10 ($e_app): $e_det — add an e2e spec if this changes a user flow" ;;
      NA)       skip "G10 ($e_app): $e_det" ;;
      MISSING)  bad "G10 ($e_app): $e_det ⇒ bash ai-sdlc/bin/sdlc gate --full --e2e" ;;
      STALE)    bad "G10 ($e_app): $e_det ⇒ bash ai-sdlc/bin/sdlc gate --full --e2e" ;;
      FAIL)     bad "G10 ($e_app): e2e failed — /tmp/sdlc-e2e-$e_app.log" ;;
      NOTREADY) bad "G10 ($e_app): environment not ready — $e_det ${SDLC_E2E_NOTE:+| $SDLC_E2E_NOTE} (details: bash ai-sdlc/bin/sdlc e2e check)" ;;
    esac
  done <<< "$(bash "$CORE/gate/e2e.sh" status --machine 2>/dev/null)"
  [ "$G10_ANY" = 0 ] && skip "G10: no app has e2e configured"
fi

# ── summary ────────────────────────────────────────────────────────────────────
printf '\n── SUMMARY: ran %s · FAIL %s · WARN %s\n' "$RAN" "$FAILS" "$WARNS"
mkdir -p "$STATE_DIR" 2>/dev/null && printf '%s %s %s\n' "$(date +%s)" "$MODE" "$FAILS" > "$STATE_DIR/last-gate"
[ "$FAILS" -eq 0 ] && [ "$CACHE_HIT" = 0 ] && [ -n "$CACHE_KEY" ] && printf '%s|%s|%s|%s\n' "$CACHE_KEY" "$RANK" "$(date +%s)" "$MODE" >> "$CACHE_FILE"
if [ "$RAN" -eq 0 ] || [ "${FILE_CNT:-0}" -eq 0 ]; then echo "🔴 BLIND GATE: no changed files in scope (empty diff? nothing staged? wrong base branch?) — nothing was verified."; exit 2; fi
if [ "$FAILS" -gt 0 ]; then echo "🔴 GATE RED ($FAILS). Fix and re-run; SKIP_SDLC_GATE=1 only for real emergencies."; exit 1; fi
echo "✅ GATE GREEN ($WARNS warning(s))."
exit 0
