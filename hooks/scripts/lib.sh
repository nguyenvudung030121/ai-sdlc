# Shared helpers for hook scripts. Source it first; it consumes the hook JSON from stdin.
# Kill switches: SDLC_HOOKS=off (all) · SDLC_HOOK_<NAME>=off (one: BASH, EDIT, POSTLINT, SESSION, COMPACT, STOPGATE)
HOOK_INPUT="$(cat)"
jget() {
  printf '%s' "$HOOK_INPUT" | python3 -c 'import json,sys
try: d=json.load(sys.stdin)
except Exception: d={}
for k in sys.argv[1].split("."): d=d.get(k) if isinstance(d,dict) else None
print("" if d is None else (d if isinstance(d,str) else json.dumps(d)))' "$1" 2>/dev/null
}
hook_off() { [ "${SDLC_HOOKS:-on}" = "off" ] && return 0; eval "[ \"\${SDLC_HOOK_$1:-on}\" = off ]"; }

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE="$(cd "$HOOK_DIR/../.." && pwd)"
CWD="$(jget cwd)"; [ -z "$CWD" ] && CWD="$PWD"
ROOT=""; _d="$CWD"   # nearest ancestor holding ai-sdlc/sdlc.config.sh (ai-sdlc/ may itself be a nested git repo)
while [ -n "$_d" ] && [ "$_d" != "/" ]; do [ -f "$_d/ai-sdlc/sdlc.config.sh" ] && { ROOT="$_d"; break; }; _d="$(dirname "$_d")"; done
[ -z "$ROOT" ] && ROOT="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null || true)"
SDLC_ACTIVE=0
if [ -n "$ROOT" ] && [ -f "$ROOT/ai-sdlc/sdlc.config.sh" ]; then
  # shellcheck source=/dev/null
  . "$ROOT/ai-sdlc/sdlc.config.sh"; SDLC_ACTIVE=1
fi
STATE_DIR="${ROOT:+$ROOT/ai-sdlc/.state}"
BRANCH="$( [ -n "$ROOT" ] && git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
is_protected() { printf ' %s ' "${SDLC_PROTECTED_BRANCHES:-main master}" | grep -qF " $1 "; }

emit() { # <json-python-expr-args...> helper: print JSON built from env vars
  python3 -c 'import json,os,sys; print(json.dumps(eval(sys.argv[1])))' "$1"
}
deny() { R="[ai-sdlc] $1" emit '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":os.environ["R"]}}'; exit 0; }
add_context() { # <event> <text>
  E="$1" T="$2" emit '{"hookSpecificOutput":{"hookEventName":os.environ["E"],"additionalContext":os.environ["T"]}}'
}
ask() { R="[ai-sdlc] $1" emit '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":os.environ["R"]}}'; exit 0; }
ask_dep() { # SDLC_DEPS_MODE=deny for non-interactive runs (scheduled agents, evals, CI): nobody can answer a prompt there
  [ "${SDLC_DEPS_MODE:-ask}" = deny ] && deny "$1 (non-interactive run: denied — report the need for this dependency to the user instead)"
  ask "$1"
}
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }   # GNU first: GNU `stat -f` prints file-system info
hhmm() { date -r "$1" '+%H:%M' 2>/dev/null || date -d "@$1" '+%H:%M' 2>/dev/null; }   # epoch → HH:MM (BSD date -r, GNU date -d)

# Re-evaluate project context for the repo a command really runs in (`cd <dir> && …`, `git -C <dir>`).
# Outside any ai-sdlc project the branch/project rules switch off; universal safety rules still apply.
retarget() {
  local d="$1" r=""
  while [ -n "$d" ] && [ "$d" != "/" ]; do [ -f "$d/ai-sdlc/sdlc.config.sh" ] && { r="$d"; break; }; d="$(dirname "$d")"; done
  [ "$r" = "$ROOT" ] && return 0
  ROOT="$r"; SDLC_ACTIVE=0; BRANCH=""; SDLC_PROTECTED_BRANCHES=""; SDLC_DENY_BASH=""; STATE_DIR=""
  if [ -n "$r" ]; then
    # shellcheck source=/dev/null
    . "$r/ai-sdlc/sdlc.config.sh"; SDLC_ACTIVE=1
    BRANCH="$(git -C "$r" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"; STATE_DIR="$r/ai-sdlc/.state"
  fi
}
