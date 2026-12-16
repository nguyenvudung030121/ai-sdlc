# Shared helpers for hook scripts. Source it first; it consumes the hook JSON from stdin.
# Kill switches: SDLC_HOOKS=off (all) · SDLC_HOOK_<NAME>=off (one — names in README → Hook switches)
HOOK_INPUT="$(cat)"
PY_BIN=""
for _p in "${SDLC_PYTHON:-}" python3 python; do
  [ -n "$_p" ] || continue
  _pp="$(command -v "$_p" 2>/dev/null || true)"
  [ -n "$_pp" ] || continue
  case "$_pp" in *WindowsApps*) continue ;; esac
  PY_BIN="$_pp"; break
done
[ -n "$PY_BIN" ] || PY_BIN="python3"

sdlc_sha1() {
  if command -v shasum >/dev/null 2>&1; then shasum | awk '{print $1}'
  elif command -v sha1sum >/dev/null 2>&1; then sha1sum | awk '{print $1}'
  else "$PY_BIN" -c 'import hashlib,sys; print(hashlib.sha1(sys.stdin.buffer.read()).hexdigest())'; fi
}

norm_path() { # <path> → forward slashes, no trailing slash (except "/"); converts C:/… → /c/… on Windows Git Bash (MSYS)
  local p="${1//\\//}" drv
  if [ -n "${MSYSTEM:-}" ] && printf '%s' "$p" | grep -qE '^[A-Za-z]:/'; then
    drv="$(printf '%s' "${p%%:*}" | tr 'A-Z' 'a-z')"
    p="/$drv/${p#?:\/}"
  fi
  [ "$p" = "/" ] && { printf '/'; return; }
  printf '%s' "${p%/}"
}

jget() {
  printf '%s' "$HOOK_INPUT" | "$PY_BIN" -c 'import json,sys
try: d=json.load(sys.stdin)
except Exception: d={}
for k in sys.argv[1].split("."): d=d.get(k) if isinstance(d,dict) else None
print("" if d is None else (d if isinstance(d,str) else json.dumps(d)))' "$1" 2>/dev/null
}
hook_off() { [ "${SDLC_HOOKS:-on}" = "off" ] && return 0; eval "[ \"\${SDLC_HOOK_$1:-on}\" = off ]"; }

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
CORE="$(cd "$HOOK_DIR/../.." && pwd -P)"
HOST="${SDLC_HOST:-}"
if [ -z "$HOST" ]; then
  case "$HOOK_INPUT" in
    *'"toolCall"'*|*'"conversationId"'*|*'"continuationActive"'*) HOST=antigravity ;;
    *)
      case "$(jget hook_event_name)|$(jget tool_name)" in
        BeforeTool*|AfterTool*|AfterAgent*|BeforeAgent*|PreCompress*|*"|run_shell_command"|*"|write_file"|*"|replace"|*"|read_file"|*"|grep_search") HOST=gemini ;;
        *) HOST=claude ;;
      esac ;;
  esac
fi
CWD="$(jget cwd)"; [ -z "$CWD" ] && CWD="$PWD"
CWD="$(norm_path "$CWD")"
project_of() { # <dir> → nearest ancestor holding ai-sdlc/sdlc.config.sh (ai-sdlc/ may itself be a nested git repo); none ⇒ exit 1
  local d; d="$(norm_path "$1")"
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    [ -f "$d/ai-sdlc/sdlc.config.sh" ] && { printf '%s' "$d"; return 0; }
    case "$d" in [A-Za-z]:) break ;; */*) d="${d%/*}" ;; *) d="" ;; esac
  done
  return 1
}
# A file tool works in the project holding its file, not the session's: a session opened above two repos edits both.
# guard-edit and post-edit-lint set HOOK_FILE_TOOL=1 before sourcing this; HOOK_FILE is the file, absolute.
ANCHOR="$CWD"; HOOK_FILE=""
if [ "${HOOK_FILE_TOOL:-0}" = 1 ]; then
  HOOK_FILE="$(jget tool_input.file_path)"; [ -z "$HOOK_FILE" ] && HOOK_FILE="$(jget tool_input.path)"; [ -z "$HOOK_FILE" ] && HOOK_FILE="$(jget tool_input.notebook_path)"; [ -z "$HOOK_FILE" ] && HOOK_FILE="$(jget toolCall.args.Path)"
  [ -n "$HOOK_FILE" ] && HOOK_FILE="$(norm_path "$HOOK_FILE")"
  case "$HOOK_FILE" in "") ;; /*|[A-Za-z]:/*) ANCHOR="$(dirname "$HOOK_FILE")" ;; *) HOOK_FILE="$CWD/$HOOK_FILE"; ANCHOR="$(dirname "$HOOK_FILE")" ;; esac
fi
ROOT="$(project_of "$ANCHOR" || true)"
[ -z "$ROOT" ] && ROOT="$(git -C "$ANCHOR" rev-parse --show-toplevel 2>/dev/null || true)"
SDLC_ACTIVE=0
if [ -n "$ROOT" ] && [ -f "$ROOT/ai-sdlc/sdlc.config.sh" ]; then
  # shellcheck source=/dev/null
  . "$ROOT/ai-sdlc/sdlc.config.sh"; SDLC_ACTIVE=1
fi
is_foreign_workspace() { # <dir> — 0 when outside ai-sdlc and inside a foreign DFIR/Valhuntir workspace (never block evidence reads or collide with vhir)
  local d; d="$(norm_path "$1")"
  [ "${SDLC_FOREIGN_WORKSPACE:-0}" = 1 ] && return 0
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    [ "$d" = "$(norm_path "$HOME")" ] && break
    [ -f "$d/ai-sdlc/sdlc.config.sh" ] && return 1
    if [ -f "$d/.claude/hooks/forensic-audit.sh" ] || [ -f "$d/FORENSIC_DISCIPLINE.md" ] \
       || [ -f "$d/CASE.yaml" ] || [ -f "$d/evidence.json" ]; then
      return 0
    fi
    case "$d" in [A-Za-z]:) break ;; */*) d="${d%/*}" ;; *) d="" ;; esac
  done
  return 1
}
FOREIGN_WORKSPACE=0
if [ "$SDLC_ACTIVE" = 0 ]; then
  if is_foreign_workspace "$ANCHOR" || { [ "$ANCHOR" != "$CWD" ] && is_foreign_workspace "$CWD"; }; then
    FOREIGN_WORKSPACE=1
  fi
fi
foreign_global_claude_conflict() { # prints a 1-line warning when global Claude settings carry Valhuntir/foreign hooks or sandbox
  local gs="${SDLC_GLOBAL_CLAUDE_SETTINGS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json}"
  [ -r "$gs" ] || return 1
  if grep -qE 'forensic-audit\.sh|case-data-guard\.sh|/\.vhir/hooks/' "$gs" 2>/dev/null; then
    printf 'Global Claude settings (%s) loads Valhuntir forensic hooks/sandbox — to code cleanly without touching vhir, run dev sessions with: CLAUDE_CONFIG_DIR=~/.claude-dev claude' "$gs"
    return 0
  fi
  return 1
}
night_audit() { # <tool> <target> — lightweight JSONL audit trail during unattended /ai-sdlc:night runs (no-op otherwise)
  [ "${SDLC_NIGHT:-0}" = 1 ] && [ -n "${SDLC_NIGHT_AUDIT_LOG:-}" ] || return 0
  mkdir -p "$(dirname "$SDLC_NIGHT_AUDIT_LOG")" 2>/dev/null || return 0
  SDLC_AUD_TOOL="$1" SDLC_AUD_TGT="$2" SDLC_AUD_BR="${BRANCH:-}" "$PY_BIN" -c '
import datetime, json, os, re
tgt = re.sub(r"\s+", " ", os.environ.get("SDLC_AUD_TGT", "")).strip()
tgt = re.sub(r"(?i)((?:token|password|passphrase|secret|api[_-]?key|authorization)[=:\s]+)\S+", r"\1***", tgt)
rec = {
    "ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "task": os.environ.get("SDLC_NIGHT_TASK", ""),
    "branch": os.environ.get("SDLC_AUD_BR", ""),
    "tool": os.environ.get("SDLC_AUD_TOOL", ""),
    "target": tgt[:200],
}
with open(os.environ["SDLC_NIGHT_AUDIT_LOG"], "a", encoding="utf-8") as f:
    f.write(json.dumps(rec, ensure_ascii=False) + "\n")
' 2>/dev/null || true
}
STATE_DIR="${ROOT:+$ROOT/ai-sdlc/.state}"
BRANCH="$( [ -n "$ROOT" ] && git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
is_protected() { printf ' %s ' "${SDLC_PROTECTED_BRANCHES:-main master}" | grep -qF " $1 "; }

emit() { # <json-python-expr-args...> helper: print JSON built from env vars
  "$PY_BIN" -c 'import json,os,sys; print(json.dumps(eval(sys.argv[1])))' "$1"
}
deny() {
  case "$HOST" in
    gemini|antigravity) R="[ai-sdlc] $1" emit '{"decision":"deny","reason":os.environ["R"]}' ;;
    *) R="[ai-sdlc] $1" emit '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":os.environ["R"]}}' ;;
  esac
  exit 0
}
add_context() { # <event> <text>
  case "$HOST" in
    antigravity) T="$2" emit '{"injectSteps":[{"systemMessage":{"systemMessage":os.environ["T"]}}]}' ;;
    gemini) T="$2" emit '{"hookSpecificOutput":{"additionalContext":os.environ["T"]}}' ;;
    *) E="$1" T="$2" emit '{"hookSpecificOutput":{"hookEventName":os.environ["E"],"additionalContext":os.environ["T"]}}' ;;
  esac
}
ask() {
  case "$HOST" in
    gemini|antigravity) R="[ai-sdlc] $1" emit '{"decision":"ask","reason":os.environ["R"]}' ;;
    *) R="[ai-sdlc] $1" emit '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":os.environ["R"]}}' ;;
  esac
  exit 0
}
allow() { [ "$HOST" = antigravity ] && printf '{"decision":"allow"}\n'; exit 0; }
done_empty() { [ "$HOST" = antigravity ] && printf '{}\n'; exit 0; }
stop_block() {
  case "$HOST" in
    antigravity) R="$1" emit '{"decision":"continue","reason":os.environ["R"]}' ;;
    gemini) R="$1" emit '{"decision":"deny","reason":os.environ["R"]}' ;;
    *) R="$1" emit '{"decision":"block","reason":os.environ["R"]}' ;;
  esac
}
ask_user() { # the user answers yes/no in Claude Code's permission prompt — no command to type.
  # SDLC_ASK_MODE=deny (or the older SDLC_DEPS_MODE=deny) for non-interactive runs (scheduled agents, evals, CI): nobody can answer a prompt there
  [ "${SDLC_ASK_MODE:-${SDLC_DEPS_MODE:-ask}}" = deny ] && deny "$1 (non-interactive run: denied — say in your reply what the user must decide)"
  ask "$1"
}
ASK_R=""
want_ask() { [ -z "$ASK_R" ] && ASK_R="$1"; return 0; }   # remembered, not emitted: every deny rule still gets its say first
finish() { [ -n "$ASK_R" ] && ask_user "$ASK_R"; allow; }   # end of a guard: ask if something asked for it, else allow
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }   # GNU first: GNU `stat -f` prints file-system info
hhmm() { date -r "$1" '+%H:%M' 2>/dev/null || date -d "@$1" '+%H:%M' 2>/dev/null; }   # epoch → HH:MM (BSD date -r, GNU date -d)

# ── did this conversation change any code? The Stop nags are for work it did, not for unfinished work it found (a question about something else) ──
work_sig() { # → fingerprint of ROOT's HEAD and its uncommitted changes outside docs and ai-sdlc/ (path, mtime, size)
  local f
  { git -C "$ROOT" rev-parse HEAD 2>/dev/null
    git -C "$ROOT" status --porcelain --untracked-files=all 2>/dev/null | sed 's/^...//; s/.* -> //' | grep -vE '(\.md$|^ai-sdlc/)' \
      | while IFS= read -r f; do printf '%s %s %s\n' "$f" "$(mtime "$ROOT/$f")" "$(wc -c < "$ROOT/$f" 2>/dev/null | tr -d ' ')"; done
  } | sdlc_sha1 | cut -c1-16
}
session_id_() { local s; s="$(jget session_id)"; [ -z "$s" ] && s="$(jget conversationId)"; printf '%s' "$s" | tr -cd 'A-Za-z0-9_-'; }
session_mark() { # SessionStart of a new conversation (startup, /clear): remember the code it starts from; resume and compact keep the first mark
  local sid; sid="$(session_id_)"
  [ -n "$sid" ] && [ -n "$STATE_DIR" ] || return 0
  case "$(jget source)" in startup|clear|"") ;; *) return 0 ;; esac
  mkdir -p "$STATE_DIR" 2>/dev/null || return 0
  [ -f "$STATE_DIR/session-$sid" ] || work_sig > "$STATE_DIR/session-$sid"
  find "$STATE_DIR" -name 'session-*' -mtime +7 -exec rm -f {} + 2>/dev/null
  return 0
}
session_untouched() { # → 0 when this conversation has changed no code in ROOT since it started (no mark: unknown ⇒ 1)
  local sid; sid="$(session_id_)"
  [ -n "$sid" ] && [ -f "$STATE_DIR/session-$sid" ] && [ "$(cat "$STATE_DIR/session-$sid")" = "$(work_sig)" ]
}

# Path rules for writing a file — used by guard-edit (Edit/Write) and guard-bash (redirects, tee, sed -i, cp/mv/touch targets).
# <path relative to ROOT>. Denies (and exits) on a violation. EDIT_SKIP_BRANCH=1 / EDIT_SKIP_RULES=1 when the same shell command
# first creates the feature branch or runs `sdlc rules` (the hook sees the state before the command runs).
edit_path_checks() {
  local rel="${1#./}" g ref imm="${SDLC_IMMUTABLE_GLOBS:-}" pr
  [ "$SDLC_ACTIVE" = 1 ] || return 0
  [ -n "${PRISMA_MIGRATIONS:-}" ] && imm="$imm $PRISMA_MIGRATIONS/*/migration.sql"
  if [ -n "$imm" ]; then
    # Immutable = already on the base branch; files added on this feature branch stay editable until merged.
    ref="$(git -C "$ROOT" merge-base HEAD "${SDLC_BASE_BRANCH:-main}" 2>/dev/null || echo HEAD)"
    for g in $imm; do
      # shellcheck disable=SC2254
      case "$rel" in $g)
        git -C "$ROOT" cat-file -e "$ref:$rel" 2>/dev/null && deny "$rel is already on ${SDLC_BASE_BRANCH:-main} and immutable. Add a new migration instead." ;;
      esac
    done
  fi
  git -C "$ROOT" check-ignore -q "$rel" 2>/dev/null && return 0
  if [ "${EDIT_SKIP_BRANCH:-0}" != 1 ] && [ -n "$BRANCH" ] && is_protected "$BRANCH"; then
    case "$rel" in *.md) return 0 ;; esac
    pr="$(proj_rel)"; deny "${pr:+$pr: }On protected branch '$BRANCH'. First: ${pr:+cd $pr && }git checkout -b ${SDLC_BRANCH_PREFIX:-feat/}<slug> (from an up-to-date ${SDLC_BASE_BRANCH:-main})."
  fi
  if ! hook_off RULESREAD && [ "${EDIT_SKIP_RULES:-0}" != 1 ] && [ -d "$ROOT/ai-sdlc/rules" ]; then
    case "$rel" in
      *.md|*.txt|ai-sdlc/*|*.json|*.yml|*.yaml|*.lock) ;;
      *)
        if grep -rqE '^status:[[:space:]]*(draft|confirmed)' "$ROOT/ai-sdlc/rules" 2>/dev/null \
           && [ ! -f "$ROOT/ai-sdlc/.state/rules-read.$(printf '%s' "$BRANCH" | tr '/' '_')" ]; then
          pr="$(proj_rel)"; deny "${pr:+$pr: }Read this project's rules before changing code: run  ${pr:+cd $pr && }bash ai-sdlc/bin/sdlc rules $rel  (and  ${pr:+cd $pr && }bash ai-sdlc/bin/sdlc specs $rel ), follow the golden files and conventions it lists, then retry this edit."
        fi ;;
    esac
  fi
  return 0
}

# Re-evaluate project context for the repo a command really runs in (`cd <dir> && …`, `git -C <dir>`).
# Outside any ai-sdlc project the branch/project rules switch off; universal safety rules still apply.
retarget() {
  local r; r="$(project_of "$1" || true)"
  [ "$r" = "$ROOT" ] && return 0
  config_clear
  ROOT="$r"; SDLC_ACTIVE=0; BRANCH=""; SDLC_PROTECTED_BRANCHES=""; SDLC_DENY_BASH=""; STATE_DIR=""
  if [ -n "$r" ]; then
    # shellcheck source=/dev/null
    . "$r/ai-sdlc/sdlc.config.sh"; SDLC_ACTIVE=1
    BRANCH="$(git -C "$r" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"; STATE_DIR="$r/ai-sdlc/.state"
  fi
}
config_clear() { # forget what the loaded project's config set before loading another's; values from the environment stay
  local v ex; ex=" $(compgen -e | tr '\n' ' ') "
  for v in $(compgen -v | grep -E '^(SDLC|APP|PRISMA)_'); do
    case "$ex" in *" $v "*) ;; *) unset "$v" ;; esac
  done
}

# ── a session opened above several projects (e.g. an Android and an iOS repo side by side, the folder itself in none) ──
child_projects() { # the projects one or two levels below the session's folder, one root per line; nothing when the folder is in a project
  project_of "$CWD" >/dev/null && return 0
  case "$CWD" in /|"$HOME") return 0 ;; esac   # never sweep the home folder (macOS asks for Documents, Desktop… access)
  local f
  for f in "$CWD"/*/ai-sdlc/sdlc.config.sh "$CWD"/*/*/ai-sdlc/sdlc.config.sh; do
    [ -f "$f" ] && printf '%s\n' "${f%/ai-sdlc/sdlc.config.sh}"
  done
  return 0
}
proj_rel() { # ROOT as seen from the session's folder: nothing when the session is inside it, else its path (relative when below)
  case "$CWD/" in "$ROOT"/*) return 0 ;; esac
  case "$ROOT" in "$CWD"/*) printf '%s' "${ROOT#"$CWD"/}" ;; *) printf '%s' "$ROOT" ;; esac
}
path_checks_at() { # <absolute path> — the path rules of whichever project holds it (a command may write into another repo than the session's)
  local r out
  r="$(project_of "$(dirname "$1")" || true)"; [ -z "$r" ] && return 0
  [ "$r" = "$ROOT" ] && { edit_path_checks "${1#"$ROOT"/}"; return 0; }
  out="$(retarget "$r"; edit_path_checks "${1#"$r"/}")"   # a subshell: this project's config stays this project's
  [ -z "$out" ] || { printf '%s\n' "$out"; exit 0; }
}
