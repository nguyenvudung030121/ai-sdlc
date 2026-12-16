#!/usr/bin/env bash
# AI-SDLC gate engine. Project behaviour comes from ai-sdlc/sdlc.config.sh; numbers from ai-sdlc/baseline.env.
# Usage: sdlc-gate.sh [--fast|--prepush|--full] [--quiet] [--update-baseline]
#   --fast     pre-commit : G0 G1 G2 G3 G6 G8   (the staged files when something is staged, else the branch diff)
#   --prepush  before push: + G4 G7 G9 G11 (G11: boundary files changed without an integration test — WARN)
#   --full     before PR  : + G5 G10 G12, G11 runs the integration suite (default) — G5 runs the app's whole suite while it fits SDLC_SUITE_BUDGET (seconds, default 300; measured on each
#                                           whole run, never measured ⇒ whole); a slower suite runs the tests related to the change (APP_<id>_TEST_SCOPED) unless
#                                           TEST_ALL_RE, a deleted source file or a confirmed spec calls for the whole suite. SDLC_SUITE_BUDGET=off: related unless those.
#                                           G12 times the unit-test files the branch adds or changes, one file at a time (APP_<id>_TEST_SLOW_MS ms per test, default 300).
#   --all-tests (with --full) G5 runs the app's whole suite (APP_<id>_TEST) even when a scoped command is set
#   --quiet    print only FAIL/WARN lines and the summary
#   --reset-baseline  the user's call (the Bash hook asks them): set typecheck/test baselines to what is measured now, even if worse — logged in ai-sdlc/decisions.log
#   --no-cache measure lint/typecheck/tests again even if this exact code already passed (use after changing dependencies)
#   --e2e      (with --full) run the applicable e2e suites after every other gate is green, then judge G10
#   --update-baseline  ratchet baseline.env toward measured values (never loosens it)
# G4, G5 and G11 judge errors and failing tests against the merge base: what already fails there is a WARN naming its owner, only what the branch adds fails.
# G5 proof (--full, after G5 is green for the app): the branch's new and changed unit-test files run against the merge-base code — passing there WARNs.
# G12 (--full, after G5 is green for the app): a changed test file over the budget WARNs; a file new on the branch over twice the budget fails.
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

MODE="--full"; QUIET=0; UPDATE_BASELINE=0; RUN_E2E=0; NO_CACHE=0; RESET_BASELINE=0; ALL_TESTS=0; G5_SCOPED=0
for a in "$@"; do
  case "$a" in
    --fast|--prepush|--full) MODE="$a" ;;
    --quiet) QUIET=1 ;;
    --e2e) RUN_E2E=1 ;;
    --all-tests) ALL_TESTS=1 ;;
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
. "$CORE/gate/measure.sh"   # strip_ansi, type_err_count, parse_tests (shared with sdlc baseline)  # shellcheck source=/dev/null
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
  CHANGED_BL="$CHANGED_BL $var=$val"
}
CHANGED_BL=""

# ── changed files ──────────────────────────────────────────────────────────────
MERGE_BASE="$(git merge-base HEAD "$BASE_BRANCH" 2>/dev/null || true)"
SCOPE_NOTE=""
# --fast is the pre-commit mode (the staged files); with nothing staged it is the cheap inner-loop check of the branch diff.
[ "$MODE" = "--fast" ] && [ -n "$(git diff --cached --name-only 2>/dev/null)" ] && SCOPE_NOTE=" (staged)"
collect() {
  if [ -n "$SCOPE_NOTE" ]; then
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
printf 'AI-SDLC gate · mode=%s · branch=%s · base=%s · files=%s%s\n' "$MODE" "$BRANCH" "$BASE_BRANCH" "${FILE_CNT:-0}" "$SCOPE_NOTE"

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

lint_err_count() { # stdin = linter output → number of errors. Formats: eslint summary "✖ N problems (E errors…", else error rows of
  # eslint stylish "  line:col  error", compiler style "path:line[:col]: error: …" (SwiftLint, swiftc, clang, gcc; "<nopath>:" from stdin),
  # ruff concise "path:line:col: F401 …" / "invalid-syntax: …" / "error[CODE] …", ruff/black format check "Would reformat: …", and dart/flutter analyze "  error • …".
  # 0 = none of these seen — G3 never reads that as clean when the linter failed.
  local t e; t="$(strip_ansi)"
  e="$(printf '%s\n' "$t" | grep -oE '✖ [0-9]+ problems? \([0-9]+ errors?' | tail -1 | grep -oE '\([0-9]+' | tr -d '(')"
  [ -z "$e" ] && e="$(printf '%s\n' "$t" | grep -cE '^[[:space:]]+[0-9]+:[0-9]+[[:space:]]+error|:[0-9]+(:[0-9]+)?:[[:space:]]*((fatal )?error(\[[^]]+\])?[: ]|invalid-syntax:|unformatted:|[A-Z]+[0-9]+[[:space:]])|^[[:space:]]*error[[:space:]]+•|^Would reformat:[[:space:]]|^would reformat[[:space:]]' || true)"
  printf '%s' "${e:-0}"
}
lint_stdin_cmd() { # <app> <lint cmd> → the command that lints one file read from stdin ({file} = its path), for comparing with the merge base
  local c r; c="$(appvar "$1" LINT_STDIN)"; [ -n "$c" ] && { printf '%s' "$c"; return; }
  case "$2" in *"&&"*|*";"*|*"||"*) return ;; esac
  case "$2" in
    *eslint*) printf '%s' 'npx eslint --stdin --stdin-filename {file}' ;;
    *swiftlint*"{files}"*) printf '%s' "${2//\{files\}/--use-stdin}" ;;   # same binary and options; .swiftlint.yml is read from the app dir
    *ruff*"{files}"*) r='--stdin-filename {file} -'; printf '%s' "${2//\{files\}/$r}" ;;
    *ruff*) printf '%s' 'ruff check --stdin-filename {file} -' ;;
  esac
}

type_sig_of() { # <err_re> <log line> → "file: <err_re match>". Line/col move with edits and tsc prints unions in an unstable
  # order, so neither the position nor the message text is part of the signature — only the file and the error code.
  local f; f="$(printf '%s' "$2" | tr '\\' '/' | sed -E 's/^[[:space:]]*//; s/[(:].*$//')"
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
type_owners() { # <app> <err_re>, stdin = typecheck log → " file (last author)" for up to 8 files (+N more)
  local d f who files total shown=0; d="$(app_dir "$1")"
  files="$(type_sigs "$2" | sed -E 's/: .*$//' | sort -u)"
  total="$(printf '%s\n' "$files" | grep -c . || true)"
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    shown=$((shown + 1))
    [ "$shown" -gt 8 ] && break
    if [ "$d" = "." ]; then who="$(git log -1 --format=%an -- "$f" 2>/dev/null)"; else who="$(git log -1 --format=%an -- "$d/$f" 2>/dev/null)"; fi
    printf ' %s (%s)' "$f" "${who:-?}"
  done <<< "$files"
  [ "${total:-0}" -gt 8 ] && printf ' (+%s more)' "$((total - 8))"
}
base_links() { # <app> → folders linked into the merge-base worktree (APP_<id>_BASE_LINKS, else TYPECHECK_BASE_LINKS, default .venv for python else node_modules)
  local l; l="$(appvar "$1" BASE_LINKS)"; [ -z "$l" ] && l="$(appvar "$1" TYPECHECK_BASE_LINKS)"
  if [ -z "$l" ]; then
    if has_pack "$1" python; then l=".venv"; else l="node_modules"; fi
  fi
  printf '%s' "$l"
}
strip_dir() { # <dir> — removes "<dir>/" (logical and physical path) from stdin, so logs from different checkouts compare; empty dir = no change
  local p c; [ -n "$1" ] || { cat; return; }
  p="$(cd "$1" 2>/dev/null && pwd -P)"
  # macOS: /var, /tmp and /etc are links into /private — a tool may print either spelling of the same directory
  case "$p" in /private/*) c="${p#/private}/" ;; *) c="" ;; esac
  awk -v a="$1/" -v b="$p/" -v c="$c" '{ if (b != "/") while ((i = index($0, b)) > 0) $0 = substr($0, 1, i - 1) substr($0, i + length(b))
                               if (c != "") while ((i = index($0, c)) > 0) $0 = substr($0, 1, i - 1) substr($0, i + length(c))
                               while ((i = index($0, a)) > 0) $0 = substr($0, 1, i - 1) substr($0, i + length(a)); print }'
}
run_at_base() { # <app> <cmd> <log> → runs <cmd> inside the app dir of a throw-away worktree of the merge base; 1 = could not
  # The app's installed dependencies are linked in (base_links). Paths of the worktree are stripped from the log.
  local app="$1" cmd="$2" log="$3" d tmp wt l juncs="" j py_env="" py_path="" wt_app="" wt_py="" py_sep=":"
  [ -n "$MERGE_BASE" ] || return 1
  d="$(app_dir "$app")"
  tmp="$(mktemp -d)" || return 1; wt="$tmp/base"
  git worktree add --detach -q "$wt" "$MERGE_BASE" >/dev/null 2>&1 || { rm -rf "$tmp"; return 1; }
  for l in $(base_links "$app"); do
    if [ -e "$ROOT/$d/$l" ] && [ ! -e "$wt/$d/$l" ]; then
      if ! ln -s "$ROOT/$d/$l" "$wt/$d/$l" 2>/dev/null; then
        # Windows without Developer Mode cannot create symlinks: fall back to an NTFS directory junction and unlink it safely before cleanup.
        if [ -d "$ROOT/$d/$l" ] && command -v cmd.exe >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1; then
          cmd.exe //c mklink //J "$(cygpath -w "$wt/$d/$l")" "$(cygpath -w "$ROOT/$d/$l")" >/dev/null 2>&1 \
            && juncs="$juncs"$'\n'"$wt/$d/$l"
        fi
      fi
    fi
  done
  wt_app="$(cd "$wt/$d" && pwd)"
  if has_pack "$app" python; then
    # Support both app-local .venv and uv-workspace monorepo root .venv ($ROOT/.venv when $d != ".")
    if [ -d "$ROOT/$d/.venv" ]; then
      py_env="$ROOT/$d/.venv"
    elif [ -d "$ROOT/.venv" ]; then
      py_env="$ROOT/.venv"
      if [ ! -e "$wt/.venv" ]; then
        if ! ln -s "$ROOT/.venv" "$wt/.venv" 2>/dev/null; then
          if command -v cmd.exe >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1; then
            cmd.exe //c mklink //J "$(cygpath -w "$wt/.venv")" "$(cygpath -w "$ROOT/.venv")" >/dev/null 2>&1 \
              && juncs="$juncs"$'\n'"$wt/.venv"
          fi
        fi
      fi
    fi
    # Prepend worktree src/ and app root to PYTHONPATH so editable installs (.pth pointing to the working tree's src/)
    # import the merge-base code rather than the feature branch's code.
    wt_py="$wt_app"
    if [ -n "${MSYSTEM:-}" ] && command -v cygpath >/dev/null 2>&1; then
      wt_py="$(cygpath -w "$wt_app")"; py_sep=";"
    fi
    if [ -d "$wt_app/src" ]; then
      if [ "$py_sep" = ";" ]; then py_path="${wt_py}\\src;${wt_py}"; else py_path="${wt_py}/src:${wt_py}"; fi
    else
      py_path="$wt_py"
    fi
    [ -n "${PYTHONPATH:-}" ] && py_path="${py_path}${py_sep}${PYTHONPATH}"
  fi
  (cd "$wt/$d" && {
    if [ -n "$py_path" ]; then
      PYTHONPATH="$py_path" VIRTUAL_ENV="${py_env:-${VIRTUAL_ENV:-}}" UV_PROJECT_ENVIRONMENT="${py_env:-${UV_PROJECT_ENVIRONMENT:-}}" eval "$cmd"
    else
      eval "$cmd"
    fi
  }) 2>&1 | strip_dir "$wt_app" > "$log"
  if [ -n "$juncs" ] && command -v cmd.exe >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1; then
    while IFS= read -r j; do [ -n "$j" ] && cmd.exe //c rmdir "$(cygpath -w "$j")" >/dev/null 2>&1 || true; done <<< "$juncs"
  fi
  git worktree remove --force "$wt" >/dev/null 2>&1; rm -rf "$tmp"
  return 0
}
base_type_sigs() { # <app> <cmd> <err_re> → prints the path of the error signatures measured at the merge base; 1 = could not measure
  # Cached per merge base + command, so the typecheck runs once per base commit.
  local app="$1" cmd="$2" re="$3" key out
  [ -n "$MERGE_BASE" ] || return 1
  key="$(printf 'v2|%s|%s|%s|%s' "$MERGE_BASE" "$cmd" "$re" "$(base_links "$app")" | sdlc_sha1 | cut -c1-12)"
  out="$ROOT/$STATE_DIR/g4-base-$app-$key.sigs"
  [ -f "$out.done" ] && { printf '%s' "$out"; return 0; }
  mkdir -p "$ROOT/$STATE_DIR" || return 1
  run_at_base "$app" "$cmd" "$out.log" || return 1
  type_sigs "$re" < "$out.log" > "$out"; rm -f "$out.log"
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
if [ "$G0_BAD" = 1 ]; then
  # Errors measured on a broken environment (packages missing, generated code stale) are the environment's, not the code's: nothing below runs.
  printf '        ↳ G0 is red: G1–G12 were not run — on this environment their errors would not be the code’s. Fix it, then re-run.\n'
  printf '\n── SUMMARY: ran %s · FAIL %s · WARN %s\n' "$RAN" "$FAILS" "$WARNS"
  mkdir -p "$STATE_DIR" 2>/dev/null && printf '%s %s %s\n' "$(date +%s)" "$MODE" "$FAILS" > "$STATE_DIR/last-gate"
  [ "$MODE" = "--full" ] && rm -f "$STATE_DIR/last-green-tree"
  echo "🔴 GATE RED ($FAILS): the environment (G0). Fix it and re-run."
  exit 1
fi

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

# ── G1 TESTS ───────────────────────────────────────────────────────────────────
# The lines the branch adds to its test files (unit, integration, e2e): a focused test (.only, fit, fdescribe) runs alone and silently drops every
# other test ⇒ FAIL; a skip put on a declared test (it.skip('…'), xit, skip: true, @Disabled, XCTSkip …) hides a behavior ⇒ WARN, the reviewer decides
# (a known bug stays as test.failing with its id). A runtime skip with a condition (test.skip(browserName === …)) is fine.
# The trace tag is off by default (0.22: it repeated what git log already says, and a missing one caused one red gate run in four on real projects);
# SDLC_TRACE_TAG=warn|fail turns it on: changed test files carry @<branch without prefix> (or, off a prefixed branch, some @tag-like).
TRACE="${SDLC_TRACE_TAG:-off}"
hdr "G1 TESTS — no focused test, skips named$([ "$TRACE" = off ] || printf ', the trace tag (SDLC_TRACE_TAG=%s)' "$TRACE")"
added_lines() { # <repo path> → the lines the branch adds to it (every line of a file new to the branch)
  if [ -n "$MERGE_BASE" ] && git cat-file -e "$MERGE_BASE:$1" 2>/dev/null; then git diff "$MERGE_BASE" -- "$1" 2>/dev/null | grep '^+' | grep -v '^+++' | cut -c2-
  else cat "$1" 2>/dev/null; fi
}
Q="'"
FOCUS_RE='(^|[^A-Za-z0-9_$.])((it|test|describe|context|suite)(\.(describe|serial|parallel|concurrent))*\.only|fit|fdescribe)[[:space:]]*\('
SKIP_RE='(^|[^A-Za-z0-9_$.])((it|test|describe|context|suite)(\.(describe|serial|parallel|concurrent))*\.(skip|todo)[[:space:]]*\([[:space:]]*["`'"$Q"']|(xit|xtest|xdescribe|xcontext|pytest\.(skip|xfail))[[:space:]]*\(|skip:[[:space:]]*(true|["'"$Q"']))|@(Ignore|Disabled|pytest\.mark\.(skip|xfail)|unittest\.skip)([^A-Za-z0-9_]|$)|XCTSkip'
TESTS=""; TTAG=""
for app in ${SDLC_APPS:-}; do
  for k in TEST_RE INT_RE E2E_RE; do
    re="$(appvar "$app" "$k")"; [ -n "$re" ] || continue
    TESTS="$TESTS"$'\n'"$(files_in "$app" "$re")"
    [ "$k" = E2E_RE ] || TTAG="$TTAG"$'\n'"$(files_in "$app" "$re")"
  done
done
TESTS="$(printf '%s\n' "$TESTS" | grep -v '^$' | sort -u || true)"
TTAG="$(printf '%s\n' "$TTAG" | grep -v '^$' | sort -u || true)"
if [ -z "$TESTS" ]; then skip "G1: no test files in the diff"
else
  FOC=""; SKP=""
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    while IFS= read -r l; do
      [ -n "$l" ] || continue
      n="$(grep -nF -- "$l" "$f" | head -1 | cut -d: -f1)"; t="$(printf '%s' "$l" | sed 's/^[[:space:]]*//' | cut -c1-90)"
      if printf '%s\n' "$l" | grep -qE "$FOCUS_RE"; then FOC="$FOC"$'\n'"        ↳ $f:$n  $t"; else SKP="$SKP"$'\n'"        ↳ $f:$n  $t"; fi
    done <<< "$(added_lines "$f" | grep -E "$FOCUS_RE|$SKIP_RE")"
  done <<< "$TESTS"
  [ -n "$FOC" ] && bad "G1: a focused test runs alone and silently drops every other test — remove the .only/fit:$FOC"
  [ -n "$SKP" ] && warn "G1: test(s) skipped by this change — a skip hides a behavior (a known bug stays as test.failing with its id); the reviewer decides:$SKP"
  [ -z "$FOC$SKP" ] && ok "G1: no focused or newly skipped test in $(printf '%s\n' "$TESTS" | grep -c .) test file(s)"
fi
if [ "$TRACE" = off ]; then :
elif [ -z "$TTAG" ]; then skip "G1: no unit or integration test file in the diff (trace tag)"
else
  TESTS="$TTAG"
  PREFIX="${SDLC_BRANCH_PREFIX:-feat/}"; EXPECT=""
  case "$BRANCH" in "$PREFIX"*) EXPECT="@${BRANCH#"$PREFIX"}" ;; esac
  BADF=""
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    if [ -n "$EXPECT" ]; then grep -qF -- "$EXPECT" "$f" || BADF="$BADF $f"
    else grep -qE '@[A-Za-z][A-Za-z0-9._-]*-[A-Za-z0-9]' "$f" || BADF="$BADF $f"; fi
  done <<< "$TESTS"
  if [ -z "$BADF" ]; then ok "G1: all test files in the diff carry ${EXPECT:-a trace tag}"
  elif [ "$TRACE" = warn ]; then warn "G1: test files missing tag ${EXPECT:-@<task>}:$BADF"
  else bad "G1: test files missing tag ${EXPECT:-@<task>}:$BADF"; fi
fi

# ── G2 SECRET ──────────────────────────────────────────────────────────────────
hdr "G2 SECRET — includes .md files"
# sk- needs a non-alphanumeric before it: "task-list-visible-columns" is not a key (sk-ant- keys match the sk- branch).
SECRET_RE='(-----BEGIN [A-Z ]*PRIVATE KEY-----|"private_key"[[:space:]]*:|(^|[^A-Za-z0-9])sk-[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{30,}|xox[baprs]-[A-Za-z0-9-]{10,}|gh[pousr]_[A-Za-z0-9]{30,}|glpat-[A-Za-z0-9_-]{20,}|pypi-[A-Za-z0-9_-]{32,}|hf_[A-Za-z0-9]{30,}|ATBB[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|(https?|opensearch|postgres(ql)?|mysql|mariadb|mongodb(\+srv)?|redis(s)?|amqp(s)?)://[^/:@[:space:]"'"$Q"'<>]+:[^@[:space:]"'"$Q"'<>${}*]{12,}@[A-Za-z0-9._-]+)'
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

# ── failing-test helpers: G5 and G11 use them; defined here because the cached block below is skipped when G3/G4/G5 come from the cache ──
test_sigs() { # <parser> <run dir> [single test file], stdin = test log → sorted "test-file > test name", one line per failing test
  # jest: "FAIL <file>" then "  ● <name>" · vitest: " FAIL  <file> > <name>" · flutter: "<time> +n -m: [<file>: ]<name> [E]"
  # (flutter omits the file when it runs one file — the third argument names it then)
  strip_ansi | strip_dir "$2" | case "$1" in
    jest) awk '/^ *(FAIL|PASS) +[^ ]/ { f = $2; next }
               /^  ● / && f != "" { n = $0; sub(/^  ● /, "", n); if (n == "Console") next
                                    if (n ~ /^Test suite failed to run/) n = "(suite failed to run)"; print f " > " n }' ;;
    vitest) awk '/^ *FAIL +[^ ]/ { l = $0; sub(/^ *FAIL +/, "", l); i = index(l, " > ")
                                  if (i > 0) print substr(l, 1, i - 1) " > " substr(l, i + 3)
                                  else { sub(/ .*$/, "", l); print l " > (suite failed to run)" } }' ;;
    flutter) awk -v one="${3:-?}" '/ \[E\]$/ { l = $0; sub(/ \[E\]$/, "", l); sub(/^[0-9]+:[0-9]+ \+[0-9]+( ~[0-9]+)?( -[0-9]+)?: /, "", l)
                                  if (l ~ /^loading /) { sub(/^loading /, "", l); print l " > (failed to load)"; next }
                                  i = index(l, ": "); if (i > 0 && substr(l, 1, i - 1) ~ /\.dart$/) print substr(l, 1, i - 1) " > " substr(l, i + 2)
                                  else print one " > " l }' ;;
    pytest) awk '/^(FAILED|ERROR) +[^ ]/ { l = $0; sub(/^(FAILED|ERROR) +/, "", l); sub(/ - .*$/, "", l); gsub(/\\/, "/", l)
                                  i = index(l, "::")
                                  if (i > 0) print substr(l, 1, i - 1) " > " substr(l, i + 2)
                                  else print l " > (collection error)" }' ;;
    *) cat >/dev/null ;;
  esac | LC_ALL=C sort -u
}
test_owners() { # <app>, stdin = failing test signatures → " file (last author)" for up to 8 test files (+N more)
  local d f who files total shown=0; d="$(app_dir "$1")"
  files="$(sed 's/ > .*$//' | sort -u)"
  total="$(printf '%s\n' "$files" | grep -c . || true)"
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    shown=$((shown + 1))
    [ "$shown" -gt 8 ] && break
    if [ "$d" = "." ]; then who="$(git log -1 --format=%an -- "$f" 2>/dev/null)"; else who="$(git log -1 --format=%an -- "$d/$f" 2>/dev/null)"; fi
    printf ' %s (%s)' "$f" "${who:-?}"
  done <<< "$files"
  [ "${total:-0}" -gt 8 ] && printf ' (+%s more)' "$((total - 8))"
}
test_files_cmd() { # <app> → command that runs given test files ({tests}): TEST_FILES, else TEST_SCOPED when it takes {tests}, else TEST + " {tests}"
  local c; c="$(appvar "$1" TEST_FILES)"
  [ -z "$c" ] && case "$(appvar "$1" TEST_SCOPED)" in *"{tests}"*) c="$(appvar "$1" TEST_SCOPED)" ;; esac
  [ -z "$c" ] && [ -n "$(appvar "$1" TEST)" ] && c="$(appvar "$1" TEST) {tests}"
  printf '%s' "$c"
}
base_test_sigs() { # <app> <parser> <failing test files, app-relative> [cmd with {tests}] → path of the failing-test signatures of those files at the merge base; 1 = could not measure
  # Only the files that fail now are run at the base, once per merge base + file set. A file that does not exist there fails only with new tests.
  # The command defaults to the unit suite's (test_files_cmd); G11 passes the integration suite's.
  local app="$1" parser="$2" cmd d f p exist="" one="" key out bf bp
  [ -n "$MERGE_BASE" ] || return 1
  cmd="${4:-$(test_files_cmd "$app")}"; [ -n "$cmd" ] || return 1
  d="$(app_dir "$app")"
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    if [ "$d" = "." ]; then p="$f"; else p="$d/$f"; fi
    git cat-file -e "$MERGE_BASE:$p" 2>/dev/null && exist="$exist $f"
  done <<< "$3"
  key="$(printf 'v1|%s|%s|%s|%s|%s' "$MERGE_BASE" "$cmd" "$parser" "$exist" "$(base_links "$app")" | sdlc_sha1 | cut -c1-12)"
  out="$ROOT/$STATE_DIR/g5-base-$app-$key.sigs"
  [ -f "$out.done" ] && { printf '%s' "$out"; return 0; }
  mkdir -p "$ROOT/$STATE_DIR" || return 1
  if [ -z "$exist" ]; then : > "$out"
  else
    run_at_base "$app" "${cmd//\{tests\}/${exist# }}" "$out.log" || return 1
    case "$exist" in *" "*" "*) ;; *) one="${exist# }" ;; esac
    test_sigs "$parser" "" "$one" < "$out.log" > "$out"
    read -r bf bp <<< "$(parse_tests "$parser" "$out.log")"
    rm -f "$out.log"
    [ ! -s "$out" ] && [ "$bf" = 0 ] && [ "$bp" = "-" ] && { rm -f "$out"; return 1; }   # the runner printed no result at all
  fi
  : > "$out.done"; printf '%s' "$out"
}

# ── result cache: lint + typecheck + tests are the slow gates; identical code that already passed them is not measured twice ──
# shellcheck source=/dev/null
. "$CORE/gate/treehash.sh"
CACHE_FILE="$STATE_DIR/gate-cache"; CACHE_HIT=0; CACHE_KEY=""
G5_RED=""   # apps whose G5 failed in this run (G12 measures only after a green G5); a cached pass means G5 is green everywhere
# rank: 1 fast · 2 prepush · 3 full with related tests · 4 full with whole suites. A remembered pass serves any request of a lower or equal rank.
case "$MODE" in --prepush) RANK=2 ;; --full) RANK=3; [ "$ALL_TESTS" = 1 ] && RANK=4 ;; *) RANK=1 ;; esac
if [ "$RANK" -ge 2 ] && [ "$NO_CACHE" = 0 ] && [ "$UPDATE_BASELINE" = 0 ] && [ "$RESET_BASELINE" = 0 ]; then
  CACHE_KEY="$(printf '%s|%s|%s|%s' "$(tree_hash .)" "$MERGE_BASE" "$(sdlc_sha1 < "$CONFIG" | cut -c1-12)" "$( [ -f "$BASELINE_FILE" ] && sdlc_sha1 < "$BASELINE_FILE" | cut -c1-12 || true )" | sdlc_sha1 | cut -c1-16)"
  # the highest remembered rank for this key: a whole-suite pass may sit after a related-tests one
  read -r CACHE_HIT_RANK CACHE_HIT_INFO <<< "$(awk -F'|' -v k="$CACHE_KEY" -v r="$RANK" '$1==k && $2>=r && $2>m {m=$2; i=$3"|"$4} END{if (m) print m" "i}' "$CACHE_FILE" 2>/dev/null)"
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
  cmd="$(appvar "$app" LINT)"
  fcmd="$(appvar "$app" FORMAT)"
  [ -z "$cmd" ] && [ -z "$fcmd" ] && continue
  LF="$(files_in "$app" "$(appvar "$app" SRC_RE)")"; [ -z "$LF" ] && continue
  if [ -n "$cmd" ]; then
    run=""
    case "$cmd" in
      *"{files}"*) REL="$(printf '%s\n' "$LF" | rel_to_app "$app" | tr '\n' ' ')"; run="${cmd//\{files\}/$REL}" ;;
      *) if [ "$MODE" = "--fast" ]; then skip "G3 ($app): whole-project lint skipped in --fast"; else run="$cmd"; fi ;;
    esac
    if [ -n "$run" ]; then
      G3_RAN=1; LOG="/tmp/sdlc-g3-$app.log"
      if (cd "$(app_dir "$app")" && eval "$run" >"$LOG" 2>&1); then ok "G3 ($app): $(printf '%s\n' "$LF" | grep -c .) file(s) lint-clean"
      else
        # Lint errors exist. Fail only for errors this change ADDED: compare each changed file with its version at the merge base.
        # A file that did not exist at the base must be clean. No stdin linter configured / no merge base ⇒ the old strict rule.
        stdin_cmd="$(lint_stdin_cmd "$app" "$cmd")"
        NEWERR=""; OLDERR=""; ADIR="$(app_dir "$app")"
        if [ -n "$stdin_cmd" ] && [ -n "$MERGE_BASE" ] && case "$cmd" in *"{files}"*) true ;; *) false ;; esac; then
          while IFS= read -r rf; do
            [ -z "$rf" ] && continue
            arel="$(printf '%s\n' "$rf" | rel_to_app "$app")"
            out_cur="$( (cd "$ADIR" && eval "${cmd//\{files\}/$arel}") 2>&1 )"; rc_cur=$?; ec="$(printf '%s' "$out_cur" | lint_err_count)"
            if [ "$ec" -eq 0 ]; then
              # exit 0: this file is clean. Failing with no error line G3 can count: an output it cannot read — unknown, so it fails.
              [ "$rc_cur" = 0 ] || NEWERR="${NEWERR} ${rf}(linter exited ${rc_cur} but printed no error line G3 can count — use a format listed at lint_err_count, or make it exit 0 on warnings)"
              continue
            fi
            if git cat-file -e "$MERGE_BASE:$rf" 2>/dev/null; then
              out_base="$(git show "$MERGE_BASE:$rf" | (cd "$ADIR" && eval "${stdin_cmd//\{file\}/$arel}") 2>&1 )"; eb="$(printf '%s' "$out_base" | lint_err_count)"
            else eb=0; fi
            if [ "$ec" -gt "$eb" ]; then NEWERR="${NEWERR} ${rf}(${eb} -> ${ec} errors)"; else OLDERR="${OLDERR} ${rf}(${ec} errors)"; fi
          done <<< "$LF"
        else NEWERR="(cannot compare with the base: set APP_${app}_LINT_STDIN) see $LOG"; fi
        if [ -n "$NEWERR" ]; then bad "G3 ($app): lint errors ADDED by this change:$NEWERR — $LOG"
        else warn "G3 ($app): lint errors in changed files, none added by this change (already at the base):$OLDERR"; fi
      fi
    fi
  fi
  if [ -n "$fcmd" ]; then
    frun=""
    case "$fcmd" in
      *"{files}"*) REL="$(printf '%s\n' "$LF" | rel_to_app "$app" | tr '\n' ' ')"; frun="${fcmd//\{files\}/$REL}" ;;
      *) if [ "$MODE" = "--fast" ]; then skip "G3 format ($app): whole-project format check skipped in --fast"; else frun="$fcmd"; fi ;;
    esac
    if [ -n "$frun" ]; then
      G3_RAN=1; FLOG="/tmp/sdlc-g3-fmt-$app.log"
      if (cd "$(app_dir "$app")" && eval "$frun" >"$FLOG" 2>&1); then
        ok "G3 format ($app): $(printf '%s\n' "$LF" | grep -c .) file(s) format-clean"
      else
        bad "G3 format ($app): formatting required in changed file(s) — $FLOG"
        head -5 "$FLOG" | cut -c1-240 | sed 's/^/        ↳ /'
      fi
    fi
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
    N="$(type_err_count "$ERR_RE" "$LOG" "$RC")"
    B="$(basevar TYPECHECK "$app")"
    if [ -z "$B" ]; then   # a missing baseline is set at 0 by --update-baseline; above 0 it is debt — the user's call, never the ratchet's
      if [ "$N" = 0 ] && [ "$UPDATE_BASELINE" = 1 ]; then warn "G4 ($app): no baseline — measured 0"; set_baseline "BASELINE_TYPECHECK_$app" 0
      elif [ "$RESET_BASELINE" = 1 ]; then warn "G4 ($app): no baseline — $N set by the user's decision"; set_baseline "BASELINE_TYPECHECK_$app" "$N"
      else warn "G4 ($app): no baseline (measured $N) ⇒ bash ai-sdlc/bin/sdlc baseline init$([ "$N" = 0 ] || printf ' (above 0 it records the debt only with --accept: the user decides)')"; fi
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
py_import_tests() { # <app_dir> <changed_src_files_nl> <all_test_files_nl> → repo-relative test files directly importing a changed Python module
  local py="" p pp max_imp="${SDLC_PYTHON_TEST_IMPORT_MAX:-25}"
  case "$max_imp" in 0|off) return 0 ;; esac
  for p in "${SDLC_PYTHON:-}" python3 python; do
    [ -n "$p" ] || continue
    pp="$(command -v "$p" 2>/dev/null || true)"
    [ -n "$pp" ] || continue
    case "$pp" in *WindowsApps*) continue ;; esac
    py="$pp"; break
  done
  [ -n "$py" ] || return 0
  "$py" - "$1" "$max_imp" "$2" "$3" <<'PY'
import os, re, sys

adir, max_s, changed_nl, tests_nl = sys.argv[1:5]
cap = None if max_s == "all" else (int(max_s) if max_s.isdigit() else 25)
changed = [c.strip() for c in changed_nl.splitlines() if c.strip().endswith(".py")]
tests = [t.strip() for t in tests_nl.splitlines() if t.strip().endswith(".py")]
if not changed or not tests:
    sys.exit(0)

# Build import regexes for each changed Python module (handling both src/<pkg>/... and flat layouts)
patterns = []
for f in changed:
    rel = f
    if adir != "." and rel.startswith(adir + "/"):
        rel = rel[len(adir) + 1:]
    for prefix in ("src/", "lib/"):
        if rel.startswith(prefix):
            rel = rel[len(prefix):]
            break
    mod = rel[:-3]
    if mod.endswith("/__init__"):
        mod = mod[:-9]
    if not mod or mod.endswith("__main__"):
        continue
    dotted = mod.replace("/", ".")
    parts = dotted.split(".")
    leaf = parts[-1]
    parent = ".".join(parts[:-1])
    # Matches: "from pkg.mod import ...", "import pkg.mod", "from pkg import ..., mod"
    p_list = [
        rf"(?:^|\n)[ \t]*from[ \t]+{re.escape(dotted)}(?:\.[A-Za-z0-9_]+)?[ \t]+import\b",
        rf"(?:^|\n)[ \t]*import[ \t]+[^\n#]*\b{re.escape(dotted)}\b",
    ]
    if parent:
        p_list.append(rf"(?:^|\n)[ \t]*from[ \t]+{re.escape(parent)}[ \t]+import[ \t]+[^\n#]*\b{re.escape(leaf)}\b")
    patterns.append(re.compile("|".join(p_list)))

if not patterns:
    sys.exit(0)

hits = []
for t in tests:
    try:
        txt = open(t, encoding="utf-8", errors="replace").read()
    except OSError:
        continue
    if any(p.search(txt) for p in patterns):
        hits.append(t)

if cap is not None and len(hits) > cap:
    sys.stderr.write(f"        ↳ G5 python import scan: matched {len(hits)} test file(s), running first {cap} (SDLC_PYTHON_TEST_IMPORT_MAX={cap}; use --all-tests for all)\n")
    hits = hits[:cap]
for h in hits:
    print(h)
PY
}
tests_named_for() { # <app> <test_re> <changed_src_nl> <all_tests_nl> → repo-relative changed or name-matched test files
  local app="$1" re="$2" ch_src="$3" all="$4" f t b stem sfx
  { files_in "$app" "$re"
    printf '%s\n' "$ch_src" | while IFS= read -r f; do
      [ -z "$f" ] && continue
      stem="$(basename "$f")"; stem="${stem%.*}"
      printf '%s\n' "$all" | while IFS= read -r t; do
        [ -z "$t" ] && continue
        b="$(basename "$t")"
        for sfx in .spec. .test. _test. -test. Test. Tests.; do case "$b" in "$stem$sfx"*) printf '%s\n' "$t"; break ;; esac; done
        case "$b" in "test_${stem}."*|"test_${stem}_"*) printf '%s\n' "$t" ;; esac
      done
    done
  } | grep -v '^$' | sort -u || true
}
tests_for() { # <app> → app-relative test files for the change: changed test files + tests named after a changed source file
  # (orders.service.ts → orders.service.spec.ts / .test.ts, bar.dart → bar_test.dart, Foo.kt → FooTest.kt)
  # Python apps also include test files that directly import a changed Python module (capped by SDLC_PYTHON_TEST_IMPORT_MAX, default 25).
  # Integration specs (INT_RE) are G11's: they need their own DB and command, so they never go to the unit runner.
  local app="$1" re src all ch_src named cand extra
  re="$(appvar "$app" TEST_RE)"; [ -n "$re" ] || return 0
  src="$(appvar "$app" SRC_RE)"
  all="$(git ls-files -co --exclude-standard -- "$(app_dir "$app")" 2>/dev/null | grep -E "$re" || true)"
  ch_src="$(files_in "$app" "${src:-.}" | grep -vE "$re" || true)"
  named="$(tests_named_for "$app" "$re" "$ch_src" "$all")"
  extra=""
  if has_pack "$app" python && [ -n "$ch_src" ] && [ -n "$all" ]; then
    # Only pass non-already-named tests into the cap so direct name matches and edited tests are never crowded out
    cand="$(printf '%s\n' "$all" | awk 'NR==FNR{seen[$0]=1; next} !seen[$0]' <(printf '%s\n' "$named") -)"
    [ -n "$cand" ] && extra="$(py_import_tests "$(app_dir "$app")" "$ch_src" "$cand")"
  fi
  printf '%s\n%s\n' "$named" "$extra" | grep -v '^$' | INT="$(appvar "$app" INT_RE)" awk 'ENVIRON["INT"] == "" || $0 !~ ENVIRON["INT"]' | sort -u | rel_to_app "$app"
}
whole_suite_reason() { # <app> → why this change needs the app's whole suite; empty = the scoped run is enough
  local app="$1" re hit d src tre
  [ "$ALL_TESTS" = 1 ] && { printf -- '--all-tests'; return; }
  re="$(appvar "$app" TEST_ALL_RE)"
  if [ -n "$re" ]; then hit="$(printf '%s\n' "$FILES" | grep -E "$re" | head -1)"; [ -n "$hit" ] && { printf '%s changed' "$hit"; return; }; fi
  d="$(app_dir "$app")"; src="$(appvar "$app" SRC_RE)"; tre="$(appvar "$app" TEST_RE)"
  hit="$(printf '%s\n' "$DELETED" | grep -v '^$' | { if [ "$d" = . ]; then cat; else grep -E "^$d/"; fi; } \
         | grep -E "${src:-.}" | { if [ -n "$tre" ]; then grep -vE "$tre"; else cat; fi; } | head -1)"
  [ -n "$hit" ] && { printf '%s deleted' "$hit"; return; }
  # Suite time: a suite that fits the budget runs whole at every --full (related tests cannot see indirect effects); never measured ⇒ run it once to measure it.
  if [ "$SUITE_BUDGET" != off ]; then
    st="$(suite_time "$app")"
    if [ -z "$st" ]; then printf 'suite time not measured yet'; return
    elif [ "$st" -le "$SUITE_BUDGET" ]; then printf 'suite takes %ss, budget %ss' "$st" "$SUITE_BUDGET"; return; fi
  fi
  # A slow suite still runs whole when a confirmed spec covers the change: the project has said that behavior matters.
  # captured, not piped into grep -q (pipefail + an early grep exit reads as a miss)
  if [ -d ai-sdlc/specs ]; then
    # shellcheck disable=SC2046
    hit="$(bash "$CORE/bin/sdlc" specs $(files_in "$app" '.' | tr '\n' ' ') 2>/dev/null | grep -F '[confirmed]' | head -1 | sed 's/ .*//')"
    [ -n "$hit" ] && printf 'confirmed spec %s covers the change' "$hit"
  fi
}
suite_time() { [ -f "$STATE_DIR/suite-time-$1" ] && awk '{print $1; exit}' "$STATE_DIR/suite-time-$1"; }   # <app> → seconds the whole suite took last time
SUITE_BUDGET="${SDLC_SUITE_BUDGET:-300}"
if [ "$MODE" != "--full" ]; then skip "G5: runs in --full only"
else
  hdr "G5 TEST — no failing test added (failures already on the base branch WARN); whole suites also keep the passed-test floor"
  G5_RAN=0
  # Source files deleted by the branch: their importers are not "related" to any changed file any more, so the whole suite runs.
  DELETED="$( { [ -n "$MERGE_BASE" ] && git diff --name-only --diff-filter=D "$MERGE_BASE"...HEAD; git diff --name-only --diff-filter=D; git diff --cached --name-only --diff-filter=D; } 2>/dev/null \
              | sort -u | while IFS= read -r f; do [ -n "$f" ] && [ ! -e "$f" ] && printf '%s\n' "$f"; done)"
  g5_prev=""; g5_f0=0
  for app in ${SDLC_APPS:-}; do
    # the previous app's G5 is over (every `continue` lands here): a FAIL it added marks it red for G12
    [ -n "$g5_prev" ] && [ "$FAILS" -gt "$g5_f0" ] && G5_RED="$G5_RED $g5_prev"; g5_prev="$app"; g5_f0="$FAILS"
    cmd="$(appvar "$app" TEST)"; [ -z "$cmd" ] && continue
    touched "$app" || { skip "G5 ($app): not touched"; continue; }
    G5_RAN=1; LOG="/tmp/sdlc-g5-$app.log"; PARSER="$(appvar "$app" TEST_PARSER)"
    SCOPE=all; ONE=""; TAG="$app"; scoped="$(appvar "$app" TEST_SCOPED)"
    if [ -n "$scoped" ]; then
      why="$(whole_suite_reason "$app")"
      if [ -n "$why" ]; then TAG="$app · whole suite: $why"
      else
        SCOPE=related; TAG="$app · related tests"
        st="$(suite_time "$app")"; [ "$SUITE_BUDGET" != off ] && [ -n "$st" ] && TAG="$TAG — whole suite ${st}s > budget ${SUITE_BUDGET}s; --all-tests when this change needs it"
        case "$scoped" in *"{tests}"*)
          TL="$(tests_for "$app")"
          if [ -z "$TL" ]; then warn "G5 ($TAG): no test file belongs to the changed files — nothing ran (add a test, or run the whole suite: --all-tests)"; continue; fi
          [ "$(printf '%s\n' "$TL" | grep -c .)" = 1 ] && ONE="$TL"
          scoped="${scoped//\{tests\}/$(printf '%s\n' "$TL" | tr '\n' ' ')}" ;;
        esac
        case "$scoped" in *"{files}"*) scoped="${scoped//\{files\}/$(files_in "$app" '.' | rel_to_app "$app" | tr '\n' ' ')}" ;; esac
        cmd="$scoped"
      fi
    fi
    [ "$SCOPE" = related ] && G5_SCOPED=1
    T0="$(date +%s)"
    (cd "$(app_dir "$app")" && eval "$cmd" >"$LOG" 2>&1); RC=$?
    # remember how long the whole suite takes (whole_suite_reason compares it with SDLC_SUITE_BUDGET); a crash that ends early only means it is measured again
    [ "$SCOPE" = all ] && mkdir -p "$STATE_DIR" && printf '%s %s\n' "$(( $(date +%s) - T0 ))" "$(date +%s)" > "$STATE_DIR/suite-time-$app"
    if [ -z "$PARSER" ] || [ "$PARSER" = "exit" ]; then
      if [ "$RC" = 0 ]; then ok "G5 ($TAG): tests pass (exit 0)"
      else bad "G5 ($TAG): tests failed (exit $RC) — $LOG ⇒ TEST_PARSER=exit gives no test names, so failures already on $BASE_BRANCH cannot be told from new ones"; fi
      note="$(appvar "$app" TEST_NOTE)"; [ -n "$note" ] && printf '        ↳ %s\n' "$note"
      continue
    fi
    if [ "$SCOPE" = related ] && [ "$(strip_ansi < "$LOG" | grep -ciE 'no tests? found|no test files found|no tests ran')" -gt 0 ]; then   # -c, not -q: an early exit SIGPIPEs sed under pipefail
      warn "G5 ($TAG): no test covers the changed files — $LOG"; continue
    fi
    read -r F P <<< "$(parse_tests "$PARSER" "$LOG")"
    BF="$(basevar TEST_FAILED "$app")"; BF="${BF:-0}"
    BP="$(basevar TEST_PASSED "$app")"
    SIGS="$(test_sigs "$PARSER" "$ROOT/$(app_dir "$app")" "$ONE" < "$LOG")"
    NS="$(printf '%s\n' "$SIGS" | grep -c . || true)"
    G5_BAD=0
    if [ "$F" = 0 ] && [ "$P" = "-" ] && [ "$RC" != 0 ] && [ "$NS" = 0 ]; then
      bad "G5 ($TAG): runner exited $RC and printed no summary — $LOG"; continue
    fi
    UNMEASURED=""
    if [ "$NS" -gt 0 ]; then
      # Failing tests: judge them by name against the merge base. Failing there too = someone else's debt (WARN); passing there or new = this change (FAIL).
      if BSIGS="$(base_test_sigs "$app" "$PARSER" "$(printf '%s\n' "$SIGS" | sed 's/ > .*$//' | sort -u)")"; then
        NEWSIGS="$(printf '%s\n' "$SIGS" | LC_ALL=C comm -23 - "$BSIGS")"
        # A file the base could not even load (generated code or links missing in the worktree) says nothing about its tests: unknown, not new.
        UNK="$(printf '%s\n' "$NEWSIGS" | awk -F' > ' 'NR == FNR { if ($2 ~ /^\((suite failed to run|failed to load|collection error)\)$/) nl[$1] = 1; next }
                                                       ($1 in nl) && $2 !~ /^\((suite failed to run|failed to load|collection error)\)$/' "$BSIGS" -)"
        PROVEN="$(printf '%s\n' "$NEWSIGS" | awk 'NR == FNR { u[$0] = 1; next } $0 != "" && !($0 in u)' <(printf '%s\n' "$UNK") -)"
        if [ -n "$PROVEN" ]; then
          bad "G5 ($TAG): $(printf '%s\n' "$PROVEN" | grep -c .) failing test(s) ADDED by this change (they pass on $BASE_BRANCH or are new) — $LOG"
          printf '%s\n' "$PROVEN" | head -5 | cut -c1-240 | sed 's/^/        ↳ /'; G5_BAD=1
        elif [ -n "$UNK" ]; then UNMEASURED="$BASE_BRANCH could not load$(printf '%s\n' "$UNK" | sed 's/ > .*$//' | sort -u | tr '\n' ' ' | sed 's/^/ /; s/ $//') (missing generated code or BASE_LINKS?)"
        else
          warn "G5 ($TAG): $NS failing test(s), none added by this change (they fail on $BASE_BRANCH too) — owners:$(printf '%s\n' "$SIGS" | test_owners "$app") — $LOG"
        fi
      else UNMEASURED="could not run them on $BASE_BRANCH (TEST_FILES?)"; fi
    elif [ "$F" -gt 0 ]; then UNMEASURED="no test names in the output"
    fi
    if [ -n "$UNMEASURED" ]; then
      # Old failures cannot be told from new ones: whole suites fall back to the failure count in baseline.env, which only the user raises.
      if [ "$SCOPE" = related ]; then
        bad "G5 ($TAG): $F failing — $UNMEASURED — $LOG ⇒ the whole suite (--all-tests) falls back to the failure count the user accepted in baseline.env"; G5_BAD=1
      elif [ "$F" -le "$BF" ]; then warn "G5 ($TAG): $F failing ≤ baseline $BF — $UNMEASURED — $LOG"
      elif [ "$RESET_BASELINE" = 1 ]; then warn "G5 ($TAG): $F failing > baseline $BF, accepted by the user's decision — $LOG"; set_baseline "BASELINE_TEST_FAILED_$app" "$F"
      else bad "G5 ($TAG): $F failing > baseline $BF — $UNMEASURED — $LOG ⇒ if they already fail on $BASE_BRANCH the user can accept them with  bash ai-sdlc/bin/sdlc gate --full --all-tests --reset-baseline"; G5_BAD=1; fi
    fi
    if [ "$SCOPE" = all ] && [ "$P" != "-" ] && [ -n "$BP" ] && [ "$P" -lt "$BP" ]; then
      if [ "$RESET_BASELINE" = 1 ]; then warn "G5 ($TAG): $P passed < floor $BP, lowered by the user's decision"; set_baseline "BASELINE_TEST_PASSED_$app" "$P"
      else bad "G5 ($TAG): only $P passed < floor $BP ⇒ tests deleted/skipped? — $LOG"; G5_BAD=1; fi
    fi
    if [ "$G5_BAD" = 0 ] && [ "$NS" = 0 ] && [ -z "$UNMEASURED" ]; then
      if [ "$SCOPE" = all ]; then ok "G5 ($TAG): $F failing ≤ $BF · $P passed ≥ ${BP:-?}"; else ok "G5 ($TAG): $P passed, none failing"; fi
    fi
    if [ "$G5_BAD" = 0 ] && [ "$SCOPE" = all ] && [ "$UPDATE_BASELINE" = 1 ]; then
      [ "$F" -lt "$BF" ] && set_baseline "BASELINE_TEST_FAILED_$app" "$F"
      [ "$P" != "-" ] && { [ -z "$BP" ] || [ "$P" -gt "$BP" ]; } && set_baseline "BASELINE_TEST_PASSED_$app" "$P"
    fi
    note="$(appvar "$app" TEST_NOTE)"; [ -n "$note" ] && printf '        ↳ %s\n' "$note"
  done
  [ -n "$g5_prev" ] && [ "$FAILS" -gt "$g5_f0" ] && G5_RED="$G5_RED $g5_prev"
  [ "$G5_RAN" = 0 ] && skip "G5: no touched app with a test command"
fi

fi   # end of the cached block (G3/G4/G5)

# ── G5 PROOF: the new and changed unit tests fail on the merge base ───────────────
# Test-first, checked by the machine: the branch's own versions of the unit-test files it adds or changes (a test or an assertion among the added
# lines) run against the merge-base code in a throw-away worktree. A file whose tests all pass there cannot fail for this change — expected for a
# refactor or a test-only change (say so), a missed behavior for a fix or a feature: a WARN for the reviewer, never a FAIL. Runners: jest and vitest
# (node_modules linked), flutter when APP_<id>_BASE_LINKS links .dart_tool; APP_<id>_TEST_PROOF=off skips an app. Once per merge base and test-file content.
PROOF_LINE_RE='(^|[^A-Za-z0-9_$.])((it|test|testWidgets|expect|assert[A-Za-z]*)[[:space:]]*[(.]|def[[:space:]]+test_[A-Za-z0-9_]*[[:space:]]*\(|assert[[:space:]]|pytest\.raises[[:space:]]*\()'
proof_files() { # <app> → app-relative unit-test files the branch adds or changes with a test or an assertion among the added lines
  local app="$1" ire ere f
  ire="$(appvar "$app" INT_RE)"; ere="$(appvar "$app" E2E_RE)"
  files_in "$app" "$(appvar "$app" TEST_RE)" | while IFS= read -r f; do
    [ -f "$f" ] || continue
    [ -n "$ire" ] && printf '%s\n' "$f" | grep -qE "$ire" && continue
    [ -n "$ere" ] && printf '%s\n' "$f" | grep -qE "$ere" && continue
    case "$f" in */src/androidTest/*|src/androidTest/*) continue ;; esac
    added_lines "$f" | grep -qE "$PROOF_LINE_RE" && printf '%s\n' "$f"
  done | rel_to_app "$app"
}
if [ "$MODE" != "--full" ]; then skip "G5 proof: runs in --full only"
else
  hdr "G5 PROOF — the new and changed unit tests fail on the merge base (written first, they catch the change)"
  PROOF_ANY=0
  for app in ${SDLC_APPS:-}; do
    parser="$(appvar "$app" TEST_PARSER)"
    case "$parser" in jest|vitest|pytest) ;; flutter) case " $(base_links "$app") " in *" .dart_tool "*) ;; *) continue ;; esac ;; *) continue ;; esac
    [ "$(appvar "$app" TEST_PROOF)" = off ] && continue
    case " $G5_RED " in *" $app "*) continue ;; esac
    PF="$(proof_files "$app")"; [ -n "$PF" ] || continue
    PROOF_ANY=1; list="$(printf '%s\n' "$PF" | tr '\n' ' ' | sed 's/ *$//')"; n="$(printf '%s\n' "$PF" | grep -c .)"
    cmd="$(test_files_cmd "$app")"; [ -n "$cmd" ] || { skip "G5 proof ($app): no command runs given test files (APP_${app}_TEST_FILES)"; continue; }
    d="$(app_dir "$app")"; how=""
    # shellcheck disable=SC2086
    key="$(printf 'proof1|%s|%s|%s|%s|%s' "$MERGE_BASE" "$cmd" "$parser" "$(base_links "$app")" "$(cd "$d" && git hash-object $list 2>/dev/null | tr '\n' ' ')" | sdlc_sha1 | cut -c1-16)"
    cf="$STATE_DIR/g5-proof-$app-$key"
    if [ "$NO_CACHE" = 0 ] && [ -f "$cf" ]; then pass="$(tail -n +2 "$cf")"; how=" — cached: measured at $(hhmm "$(head -1 "$cf")") on these test files"
    else
      cpy=""; for f in $list; do cpy="${cpy}mkdir -p $(printf '%q' "$(dirname "$f")") && cp $(printf '%q' "$ROOT/$d/$f") $(printf '%q' "$f") && "; done
      LOG="/tmp/sdlc-g5-proof-$app.log"; pass="?"
      if run_at_base "$app" "$cpy${cmd//\{tests\}/$list}" "$LOG"; then
        read -r PF_F PF_P <<< "$(parse_tests "$parser" "$LOG")"
        if [ "$PF_F" != 0 ] || [ "$PF_P" != "-" ]; then
          one=""; [ "$n" = 1 ] && one="$list"
          failing="$(test_sigs "$parser" "" "$one" < "$LOG" | sed 's/ > .*$//' | sort -u)"
          pass="$(for f in $list; do printf '%s\n' "$failing" | grep -qxF -- "$f" || printf ' %s' "$f"; done)"
        fi
      fi
      [ "$pass" = "?" ] || { mkdir -p "$STATE_DIR" && { date +%s; printf '%s\n' "$pass"; } > "$cf"; }
    fi
    if [ "$pass" = "?" ]; then skip "G5 proof ($app): the changed tests could not run on $BASE_BRANCH — not proven either way ($LOG)"
    elif [ -n "$pass" ]; then warn "G5 ($app): new or changed test file(s) pass on $BASE_BRANCH too — they cannot fail for this change:$pass (a refactor or a test-only change: say so in the hand-off; a fix or a feature: the test misses the change)$how"
    else ok "G5 ($app): $n new or changed test file(s) fail on $BASE_BRANCH — they catch this change$how"; fi
  done
  [ "$PROOF_ANY" = 0 ] && skip "G5 proof: no unit-test file adds a test or an assertion"
fi

# ── G12 TEST SPEED ─────────────────────────────────────────────────────────────
# The unit-test files the branch adds or changes (TEST_RE without INT_RE, E2E_RE and src/androidTest files) run once more, one file at a time, with
# a duration report. A file whose average per test is above APP_<id>_TEST_SLOW_MS (ms, default 300; off disables) WARNs; a file new on the branch
# above twice that fails. Commands and report formats (jest-json, flutter-json, junit-xml): gate/speed.sh — vitest, jest, flutter and Gradle have a
# default; APP_<id>_TEST_TIMED ({files}, {out}) + APP_<id>_TEST_TIMED_FORMAT serve any runner.
# Identical code, config and file set ⇒ the remembered result (its WARN lines included); a FAIL is never remembered; --no-cache measures again.
# shellcheck source=/dev/null
. "$CORE/gate/speed.sh"
g12_emit() { # <result lines "kind<TAB>text"> [suffix] → prints them through ok/warn/bad (kind note = an indented hint)
  local k t
  while IFS="$(printf '\t')" read -r k t; do
    case "$k" in ok) ok "$t${2:-}" ;; warn) warn "$t${2:-}" ;; bad) bad "$t${2:-}" ;; note) printf '        ↳ %s\n' "$t" ;; esac
  done <<< "$1"
}
G12_TREE=""
if [ "$MODE" != "--full" ]; then skip "G12: runs in --full only"
else
  hdr "G12 TEST SPEED — changed test files stay within the project's time per test (measured locally, one file at a time)"
  G12_ANY=0; TAB="$(printf '\t')"
  for app in ${SDLC_APPS:-}; do
    tre="$(appvar "$app" TEST_RE)"; [ -n "$tre" ] || continue
    [ -n "$(appvar "$app" TEST)$(appvar "$app" TEST_TIMED)" ] || continue
    # instrumented tests (src/androidTest) need a device: never timed, whatever the app's E2E_RE says
    TF="$(files_in "$app" "$tre" | grep -vE '(^|/)src/androidTest/' | RE="$(appvar "$app" INT_RE)" awk 'ENVIRON["RE"] == "" || $0 !~ ENVIRON["RE"]' \
          | RE="$(appvar "$app" E2E_RE)" awk 'ENVIRON["RE"] == "" || $0 !~ ENVIRON["RE"]' | while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done)"
    [ -n "$TF" ] || continue
    G12_ANY=1
    thr="$(appvar "$app" TEST_SLOW_MS)"; thr="${thr:-300}"
    [ "$thr" = off ] && { skip "G12 ($app): off (APP_${app}_TEST_SLOW_MS=off)"; continue; }
    case "$thr" in *[!0-9]*|0) warn "G12 ($app): APP_${app}_TEST_SLOW_MS='$thr' is neither a number of ms nor off — nothing measured"; continue ;; esac
    case " $G5_RED " in *" $app "*) skip "G12 ($app): not measured — G5 is red for $app"; continue ;; esac
    cmd="$(g12_timed_cmd "$app")"
    [ -n "$cmd" ] || { skip "G12 ($app): no duration report for $(appvar "$app" TEST_PARSER | sed 's/^$/exit/') — APP_${app}_TEST_TIMED can name a command that writes one ({files}, {out}; APP_${app}_TEST_TIMED_FORMAT=junit-xml for any tool writing JUnit XML, e.g. xcbeautify --report junit)"; continue; }
    fmt="$(g12_format "$app" "$cmd")"
    case "$fmt" in jest-json|flutter-json|junit-xml) ;; *)
      warn "G12 ($app): APP_${app}_TEST_TIMED_FORMAT='$fmt' is not a report format G12 reads (jest-json, flutter-json, junit-xml) — nothing measured"; continue ;; esac
    ADIR="$(app_dir "$app")"; G12_HOW="local serial measurement; CI is usually several times slower"; G12_NOTES=""
    REL="$(printf '%s\n' "$TF" | rel_to_app "$app" | tr '\n' ' ')"
    case "$cmd" in *"{gradle-tests}"*)
      # Gradle: one --tests <class> per file of a module the task runs (Kotlin: the classes the file declares)
      gtask="$(g12_gradle_task "$cmd")"; GT=""; GMODS=""; TF_RUN=""
      while IFS= read -r f; do
        [ -z "$f" ] && continue
        r="$(printf '%s\n' "$f" | rel_to_app "$app")"; mod="$(g12_gradle_module "$r")"
        cls="$(cd "$ADIR" && g12_jvm_classes "$r")"
        if [ -z "$cls" ]; then G12_NOTES="${G12_NOTES}note${TAB}not timed: $f — not under src/test/java or src/test/kotlin"$'\n'; continue; fi
        if ! g12_gradle_runs_module "$gtask" "$mod"; then G12_NOTES="${G12_NOTES}note${TAB}not timed: $f — $gtask does not run module ${mod:-<root>}"$'\n'; continue; fi
        for c in $cls; do GT="$GT --tests $c"; done
        TF_RUN="$TF_RUN$f"$'\n'; case " $GMODS " in *" ${mod:-.} "*) ;; *) GMODS="$GMODS ${mod:-.}" ;; esac
      done <<< "$TF"
      if [ -z "$GT" ]; then
        skip "G12 ($app): no test class to time in the changed test files"; g12_emit "${G12_NOTES%$'\n'}"; continue
      fi
      G12_HOW="local measurement, $(g12_forks_note "$ADIR"); CI is usually several times slower" ;;
    esac
    [ -n "$G12_TREE" ] || G12_TREE="$(tree_hash .)"
    key="$(printf 'g12v2|%s|%s|%s|%s|%s|%s|%s' "$G12_TREE" "$MERGE_BASE" "$app" "$cmd" "$fmt" "$thr" "$TF" | sdlc_sha1 | cut -c1-16)"
    cf="$STATE_DIR/g12-$app-$key"
    if [ "$NO_CACHE" = 0 ] && [ -f "$cf" ]; then
      g12_emit "$(tail -n +2 "$cf")" " — cached: measured at $(hhmm "$(head -1 "$cf")") on this exact code"; continue
    fi
    LOG="/tmp/sdlc-g12-$app.log"
    if [ "$fmt" = junit-xml ]; then OUT="/tmp/sdlc-g12-$app.d"; rm -rf "$OUT"; mkdir -p "$OUT"; else OUT="/tmp/sdlc-g12-$app.json"; rm -f "$OUT"; fi
    run="${cmd//\{files\}/$REL}"; run="${run//\{out\}/$OUT}"
    case "$run" in *"{gradle-tests}"*) run="${run//\{gradle-tests\}/${GT# }}"; [ "$fmt" = junit-xml ] && : > "$OUT/.started" ;; esac
    (cd "$ADIR" && eval "$run" >"$LOG" 2>&1)
    if [ -f "$OUT/.started" ]; then   # {gradle-tests}: the XML reports this run wrote, from each module's build/test-results/<task>/
      for m in $GMODS; do
        if [ "$m" = . ]; then rd="$ADIR/build/test-results/${gtask##*:}"; else rd="$ADIR/$m/build/test-results/${gtask##*:}"; fi
        find "$rd" -maxdepth 1 -name 'TEST-*.xml' -newer "$OUT/.started" 2>/dev/null | while IFS= read -r x; do cp "$x" "$OUT/$(printf '%s' "$m" | tr '/' '_')-${x##*/}"; done
      done
      rm -f "$OUT/.started"; TF="$TF_RUN"
    fi
    if [ "$fmt" = junit-xml ]; then has_rep="$(find "$OUT" -name '*.xml' 2>/dev/null | head -1)"; else has_rep="$([ -s "$OUT" ] && echo y)"; fi
    if [ -z "$has_rep" ]; then
      why=""; grep -qs 'No tests found for given includes' "$LOG" && why=" — Gradle found no test in the given classes"
      warn "G12 ($app): the timed run wrote no duration report$why — $LOG ($run)"; g12_emit "${G12_NOTES%$'\n'}"; continue
    fi
    # shellcheck disable=SC2086
    ROWS="$(speed_rows "$fmt" "$OUT" "$ROOT" "$ADIR" $TF)"
    if [ -z "$ROWS" ]; then warn "G12 ($app): the $fmt report measured none of the changed test files ($(printf '%s\n' "$TF" | tr '\n' ' ')) — $LOG"; g12_emit "${G12_NOTES%$'\n'}"; continue; fi
    RES=""; NWB=0; NOK=0; HASBAD=0
    while IFS='|' read -r f avg n slow; do
      [ -z "$f" ] && continue
      new=0; [ -n "$MERGE_BASE" ] && ! git cat-file -e "$MERGE_BASE:$f" 2>/dev/null && new=1
      if [ "$new" = 1 ] && [ "$avg" -gt $((thr * 2)) ]; then
        RES="${RES}bad${TAB}G12 ($app): $f is new and averages $avg ms/test over $n test(s) > 2× budget $thr ms — slowest: $slow ($G12_HOW)"$'\n'; NWB=$((NWB+1)); HASBAD=1
      elif [ "$avg" -gt "$thr" ]; then
        RES="${RES}warn${TAB}G12 ($app): $f averages $avg ms/test over $n test(s) > budget $thr ms$([ "$new" = 1 ] && printf ' (new file: FAIL above %s)' $((thr * 2))) — slowest: $slow ($G12_HOW)"$'\n'; NWB=$((NWB+1))
      else NOK=$((NOK+1)); fi
    done <<< "$ROWS"
    if [ "$NWB" = 0 ]; then RES="ok${TAB}G12 ($app): $NOK changed test file(s) within $thr ms/test ($G12_HOW)"$'\n'
    else RES="${RES}note${TAB}find the expensive part before EDGE: $(g12_hint "$fmt") — budget: APP_${app}_TEST_SLOW_MS · $LOG"$'\n'; fi
    RES="${RES}${G12_NOTES}"; RES="${RES%$'\n'}"
    g12_emit "$RES"
    [ "$HASBAD" = 0 ] && mkdir -p "$STATE_DIR" && { date +%s; printf '%s\n' "$RES"; } > "$cf"
  done
  [ "$G12_ANY" = 0 ] && skip "G12: no unit-test file added or changed"
fi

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

# ── G11 INTEGRATION ────────────────────────────────────────────────────────────
# APP_<id>_INT runs the app's integration suite ({tests} = given spec files, empty = all) in-process against a real database; INT_RE names its
# spec files; INT_REQUIRED_RE the boundary files (routes, guards, DTOs, schema …) whose change usually needs one. INT_DB=testdb runs it on the
# app's own integration DB (`sdlc testdb create <app> --int`), applying pending migrations first. Coverage is a WARN: the reviewer decides.
int_cmd() { # <app> <cmd> → <cmd>, wrapped to run on the integration DB in the current directory when INT_DB=testdb
  local q; q="$(printf '%s' "$2" | sed "s/'/'\\\\''/g")"
  if [ "$(appvar "$1" INT_DB)" = testdb ]; then
    # testdb.sh finds the project from its own working directory, so it starts in ROOT and is told where to run (the merge-base worktree too)
    printf 'd="$PWD"; cd %s && bash %s run %s --int --dir "$d" -- sh -c '\''%s'\''' "$(printf '%q' "$ROOT")" "$(printf '%q' "$CORE/gate/testdb.sh")" "$1" "$q"
  else printf '%s' "$2"; fi
}
if [ "$MODE" = "--fast" ]; then skip "G11: runs in --prepush/--full"
else
  hdr "G11 INTEGRATION — boundary changes carry an integration test (WARN, the reviewer decides); no failing integration test added"
  G11_ANY=0
  for app in ${SDLC_APPS:-}; do
    icmd="$(appvar "$app" INT)"; [ -z "$icmd" ] && continue
    touched "$app" || { skip "G11 ($app): not touched"; continue; }
    G11_ANY=1
    ire="$(appvar "$app" INT_RE)"; req="$(appvar "$app" INT_REQUIRED_RE)"; tre="$(appvar "$app" TEST_RE)"
    if [ -n "$req" ]; then
      hits="$(files_in "$app" "$req" | RE="$ire" awk 'ENVIRON["RE"] == "" || $0 !~ ENVIRON["RE"]' | RE="$tre" awk 'ENVIRON["RE"] == "" || $0 !~ ENVIRON["RE"]')"
      ints=""; [ -n "$ire" ] && ints="$(files_in "$app" "$ire")"
      if [ -z "$hits" ]; then ok "G11 ($app): no boundary file changed"
      elif [ -n "$ints" ]; then ok "G11 ($app): boundary change with $(printf '%s\n' "$ints" | grep -c .) integration spec(s) in the diff"
      else warn "G11 ($app): boundary file(s) changed without an integration spec:$(printf '%s\n' "$hits" | head -3 | sed 's/^/ /' | tr -d '\n')$([ "$(printf '%s\n' "$hits" | grep -c .)" -gt 3 ] && printf ' …') — the reviewer decides; none needed ⇒ say why in the hand-off"; fi
    fi
    [ "$MODE" = "--full" ] || continue
    if [ "$(appvar "$app" INT_DB)" = testdb ]; then
      mout="$(bash "$CORE/gate/testdb.sh" migrate "$app" --int 2>&1)"; mrc=$?
      if [ "$mrc" != 0 ]; then bad "G11 ($app): integration test DB not ready — $(printf '%s\n' "$mout" | grep -v '^[[:space:]]*$' | tail -2 | sed 's/^[[:space:]]*//' | tr '\n' ' ' | sed 's/ $//')"; continue; fi
      case "$mout" in *"pending migrations applied"*) printf '        ↳ %s\n' "$mout" ;; esac
    fi
    LOG="/tmp/sdlc-g11-$app.log"; PARSER="$(appvar "$app" INT_PARSER)"; [ -z "$PARSER" ] && PARSER="$(appvar "$app" TEST_PARSER)"
    (cd "$(app_dir "$app")" && eval "$(int_cmd "$app" "${icmd//\{tests\}/}")" >"$LOG" 2>&1); RC=$?
    if [ -z "$PARSER" ] || [ "$PARSER" = exit ]; then
      if [ "$RC" = 0 ]; then ok "G11 ($app): integration tests pass (exit 0)"; else bad "G11 ($app): integration tests failed (exit $RC) — $LOG"; fi
      continue
    fi
    read -r F P <<< "$(parse_tests "$PARSER" "$LOG")"
    SIGS="$(test_sigs "$PARSER" "$ROOT/$(app_dir "$app")" < "$LOG")"
    NS="$(printf '%s\n' "$SIGS" | grep -c . || true)"
    if [ "$NS" = 0 ]; then
      if [ "$RC" = 0 ]; then ok "G11 ($app): integration tests pass ($P passed)"
      else bad "G11 ($app): integration runner exited $RC with no failing test named — $LOG"; fi
      continue
    fi
    if BSIGS="$(base_test_sigs "$app" "$PARSER" "$(printf '%s\n' "$SIGS" | sed 's/ > .*$//' | sort -u)" "$(int_cmd "$app" "$icmd")")"; then
      NEWSIGS="$(printf '%s\n' "$SIGS" | LC_ALL=C comm -23 - "$BSIGS")"
      if [ -n "$NEWSIGS" ]; then
        bad "G11 ($app): $(printf '%s\n' "$NEWSIGS" | grep -c .) failing integration test(s) ADDED by this change (they pass on $BASE_BRANCH or are new) — $LOG"
        printf '%s\n' "$NEWSIGS" | head -5 | cut -c1-240 | sed 's/^/        ↳ /'
      else warn "G11 ($app): $NS failing integration test(s), none added by this change (they fail on $BASE_BRANCH too) — owners:$(printf '%s\n' "$SIGS" | test_owners "$app") — $LOG"; fi
    else bad "G11 ($app): $NS failing integration test(s) — could not run them on $BASE_BRANCH to tell old from new — $LOG"; fi
  done
  [ "$G11_ANY" = 0 ] && skip "G11: no touched app with integration tests (APP_<id>_INT)"
fi

# ── G10 E2E ────────────────────────────────────────────────────────────────────
if [ "$MODE" != "--full" ]; then skip "G10: runs in --full only"
elif [ "${SDLC_E2E:-auto}" = off ]; then skip "G10: SDLC_E2E=off"
else
  hdr "G10 E2E — applicable end-to-end tests must have passed on the current code"
  if [ "$RUN_E2E" = 1 ]; then
    if [ "$FAILS" -eq 0 ]; then
      e_now="$(bash "$CORE/gate/e2e.sh" status --machine 2>/dev/null)"
      if printf '%s\n' "$e_now" | awk -F'|' '$2=="MISSING"||$2=="STALE"||$2=="FAIL"||$2=="NOTREADY"{f=1} END{exit !f}'; then
        bash "$CORE/gate/e2e.sh" run >/tmp/sdlc-e2e-run.log 2>&1
        # the test DB grew far beyond its size after create/refresh (`sdlc testdb rows`): data some spec or seed leaves behind slows every later run
        leak="$(grep -F 'has grown from' /tmp/sdlc-e2e-run.log 2>/dev/null | head -1 | sed -E 's/^([^:]*): WARN /(\1): /')"
        [ -n "$leak" ] && warn "G10 $leak"
        # SDLC_TESTDB_RESET=run, but a test DB could not be reset: the run used it as earlier runs left it
        while IFS= read -r e_nr; do [ -n "$e_nr" ] && warn "G10 $e_nr"
        done <<< "$(grep -F ': WARN the test DB was not reset' /tmp/sdlc-e2e-run.log 2>/dev/null | sort -u | sed -E 's/^([^:]*): WARN /(\1): /')"
      elif printf '%s\n' "$e_now" | awk -F'|' '$2=="PASS"||$2=="FLAKY"||$2=="KNOWNRED"{f=1} END{exit !f}'; then skip "G10: e2e already ran on the current code — not run again"; fi
    else warn "G10: e2e not run — fix the red gates above first (e2e writes to the test database)"; fi
  fi
  G10_ANY=0
  while IFS='|' read -r e_app e_st e_det; do
    [ -z "$e_app" ] && continue; G10_ANY=1
    case "$e_st" in
      PASS)     ok "G10 ($e_app): e2e passed on the current code — $e_det" ;;
      FLAKY)    warn "G10 ($e_app): $e_det" ;;   # never a plain pass: a spec failed in the full run and passed when run alone
      KNOWNRED) warn "G10 ($e_app): $e_det" ;;   # every test that failed is one the user recorded as red on the base branch too
      WAIVED)   warn "G10 ($e_app): e2e waived by the user — $e_det" ;;
      NOSPEC)   warn "G10 ($e_app): $e_det — add an e2e spec if this changes a user flow" ;;
      NA)       skip "G10 ($e_app): $e_det" ;;
      MISSING)  bad "G10 ($e_app): $e_det ⇒ bash ai-sdlc/bin/sdlc gate --full --e2e" ;;
      STALE)    bad "G10 ($e_app): $e_det ⇒ bash ai-sdlc/bin/sdlc gate --full --e2e" ;;
      FAIL)     case "$e_det" in
                  "failed again alone: "*) bad "G10 ($e_app): e2e failed — ${e_det%% · ISOLATION: *} — /tmp/sdlc-e2e-$e_app.log"
                                           case "$e_det" in *" · ISOLATION: "*) warn "G10 ($e_app): ${e_det#* · ISOLATION: }" ;; esac ;;
                  *) bad "G10 ($e_app): e2e failed — /tmp/sdlc-e2e-$e_app.log" ;;
                esac ;;
      NOTREADY) bad "G10 ($e_app): environment not ready — $e_det ${SDLC_E2E_NOTE:+| $SDLC_E2E_NOTE} (details: bash ai-sdlc/bin/sdlc e2e check)" ;;
    esac
  done <<< "$(bash "$CORE/gate/e2e.sh" status --machine 2>/dev/null)"
  [ "$G10_ANY" = 0 ] && skip "G10: no app has e2e configured"
fi

# ── CHECKPOINTS (informational external / manual hand-off steps, SDLC_CHECKPOINTS) ──
if [ "$MODE" = "--full" ] && [ -n "${SDLC_CHECKPOINTS:-}" ] && [ -n "${FILES:-}" ]; then
  CP_HITS="$( ( set -- ; while IFS= read -r _cf; do [ -n "$_cf" ] && set -- "$@" "$_cf"; done <<< "$FILES"; bash "$CORE/bin/sdlc" checkpoints --stage VERIFY,HANDOFF --brief "$@" ) 2>/dev/null || true )"
  if [ -n "$CP_HITS" ] && [ "$CP_HITS" != "none" ]; then
    hdr "CHECKPOINTS — external / manual steps triggered by this diff (informational)"
    while IFS='|' read -r _cst _ctitle _cguide; do
      [ -n "$_ctitle" ] || continue
      _ctitle="$(printf '%s' "$_ctitle" | sed 's/^ //; s/ $//')"
      _cguide="$(printf '%s' "$_cguide" | sed 's/^ //; s/ $//')"
      printf '[ NOTE ] %s (%s) ⇒ bash ai-sdlc/bin/sdlc checkpoints\n' "$_ctitle" "$_cguide"
    done <<< "$CP_HITS"
  fi
fi

# ── summary ────────────────────────────────────────────────────────────────────
printf '\n── SUMMARY: ran %s · FAIL %s · WARN %s\n' "$RAN" "$FAILS" "$WARNS"
if [ "$RESET_BASELINE" = 1 ] && [ -n "$CHANGED_BL" ]; then . "$CORE/gate/decisions.sh"; decision_log user "baseline reset (existing debt accepted):$CHANGED_BL"; fi   # shellcheck source=/dev/null
mkdir -p "$STATE_DIR" 2>/dev/null && printf '%s %s %s\n' "$(date +%s)" "$MODE" "$FAILS" > "$STATE_DIR/last-gate"
if [ "$CACHE_HIT" = 1 ]; then RANK="$CACHE_HIT_RANK"                       # what the remembered pass covered
elif [ "$MODE" = "--full" ] && [ "$G5_SCOPED" = 0 ]; then RANK=4; fi        # every touched suite ran whole: serves --all-tests too
# the exact code the last green --full run measured and how far its tests went — "<tree> <rank> <time>"; sdlc review self and sdlc ready accept only this code
if [ "$MODE" = "--full" ]; then if [ "$FAILS" -eq 0 ]; then printf '%s %s %s\n' "$(tree_hash .)" "$RANK" "$(date +%s)" > "$STATE_DIR/last-green-tree"; else rm -f "$STATE_DIR/last-green-tree"; fi; fi
[ "$FAILS" -eq 0 ] && [ "$CACHE_HIT" = 0 ] && [ -n "$CACHE_KEY" ] && printf '%s|%s|%s|%s\n' "$CACHE_KEY" "$RANK" "$(date +%s)" "$MODE$([ "$G5_SCOPED" = 1 ] && printf ' (related tests)')" >> "$CACHE_FILE"
if [ "$RAN" -eq 0 ] || [ "${FILE_CNT:-0}" -eq 0 ]; then echo "🔴 BLIND GATE: no changed files in scope (empty diff? nothing staged? wrong base branch?) — nothing was verified."; exit 2; fi
if [ "$FAILS" -gt 0 ]; then echo "🔴 GATE RED ($FAILS). Fix and re-run; SKIP_SDLC_GATE=1 only for real emergencies."; exit 1; fi
echo "✅ GATE GREEN ($WARNS warning(s))."
exit 0
