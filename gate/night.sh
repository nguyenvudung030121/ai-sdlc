#!/usr/bin/env bash
# Night run — tasks the user planned and approved before going to sleep, worked through with nobody at the keyboard; a report for the morning.
#   night.sh new              ai-sdlc/night/plan.md from the template (an existing plan is kept) — /ai-sdlc:night fills it with the user
#   night.sh approve          the user's call (the Bash hook asks them): the plan as it is now may run — logged; any later edit needs a new approve
#   night.sh start            checks, then the run in the background: it outlives the chat, caffeinate keeps the Mac from idle sleep
#   night.sh run              the run itself, in the foreground (what start launches)
#   night.sh status           running or not, the task it is on, the results so far
#   night.sh stop [--now]     no new task after the current one (--now: end the current one too; its work is kept as a WIP commit)
#   night.sh report           the last run's report (ai-sdlc/night/report.md)
# Each task, in plan order: its own branch from an up-to-date base, one fresh `claude -p` with SDLC_ASK_MODE=deny SDLC_NIGHT=1, then the
# runner, not the agent, judges it: done (sdlc ready says yes, committed) · not-ready (work kept as a WIP commit) · stopped (time, turn or
# budget limit) · no-change · failed · skipped. A choice the plan leaves open, the agent takes and logs (sdlc log agent); what only the user
# may decide, it leaves out and logs (sdlc log ask). Nothing is pushed, no PR is opened, nothing is merged; the user's branch is checked out again.
# Config (ai-sdlc/sdlc.config.sh): SDLC_NIGHT_CLI (claude|gemini, default claude) · SDLC_NIGHT_MODEL · SDLC_NIGHT_TASK_MINUTES (120) ·
#   SDLC_NIGHT_TASK_USD (15) · SDLC_NIGHT_TASK_TURNS (400) · SDLC_NIGHT_MAX_MEM_MB (optional hard RAM cap per task via gate/memcap.sh) ·
#   SDLC_NIGHT_TOTAL_USD (60, off: no new task once the night's estimated cost reaches it) ·
#   SDLC_NIGHT_UNTIL (HH:MM: no new task after it; empty: none) · SDLC_NIGHT_TOOLS (the --allowedTools list for claude)
# Per-task overrides in ai-sdlc/night/plan.md: - CLI: · - Model: · - Budget: · - Turns: · - Minutes: · - Memory: (MiB, or off)
# Exit: 0 ok · 1 refused, or (run) a task that did not end done · 2 usage or config error
# Bash 3.2 compatible.
set -uo pipefail
CORE="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
. "$CORE/gate/decisions.sh"
SDLC="$CORE/bin/sdlc"
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not inside a git repo"; exit 2; }
CONFIG="$ROOT/${SDLC_CONFIG:-ai-sdlc/sdlc.config.sh}"
[ -f "$CONFIG" ] || { echo "no ai-sdlc/sdlc.config.sh in $ROOT (run /ai-sdlc:init first)"; exit 2; }
# shellcheck source=/dev/null
set -a; . "$CONFIG"; set +a
cd "$ROOT" || exit 2
PLAN="ai-sdlc/night/plan.md"; REPORT="ai-sdlc/night/report.md"; ST="ai-sdlc/.state/night"
BASE="${SDLC_BASE_BRANCH:-main}"
NCLI="${SDLC_NIGHT_CLI:-claude}"
TOOLS="${SDLC_NIGHT_TOOLS:-Bash Read Write Edit MultiEdit Grep Glob Agent Skill TodoWrite}"

# ── the plan: one "## <ID> <title>" section per task, "- Branch:" / "- Level:" lines inside it ──
task_ids() { [ -f "$PLAN" ] && awk '/^## [A-Za-z][A-Za-z0-9_-]*([[:space:]]|$)/ { print $2 }' "$PLAN"; }
task_title() { awk -v id="$1" '/^## / && $2 == id { sub(/^## [^[:space:]]+[[:space:]]*/, ""); print; exit }' "$PLAN"; }
task_field() { # <id> <field> → the value of "- <Field>:" in that task's section
  awk -v id="$1" -v f="$2" '/^## / { in_ = ($2 == id); next }
    in_ && tolower($0) ~ ("^- " tolower(f) ":") { sub(/^- [^:]*:[[:space:]]*/, ""); print; exit }' "$PLAN"
}
task_branch() { # <id> → the branch named in the plan, or <prefix>night-<id>
  local b; b="$(task_field "$1" branch | tr -d '`' | awk '{print $1}')"
  [ -n "$b" ] && { printf '%s' "$b"; return; }
  printf '%snight-%s' "${SDLC_BRANCH_PREFIX:-feat/}" "$(printf '%s' "$1" | tr 'A-Z' 'a-z')"
}
task_cli() { # <id> → claude | gemini (per-task - CLI: else SDLC_NIGHT_CLI)
  local v; v="$(task_field "$1" cli | tr -d '`' | awk '{print tolower($1)}')"
  printf '%s' "${v:-$NCLI}"
}
task_model() { # <id> → per-task - Model: else SDLC_NIGHT_MODEL
  local v; v="$(task_field "$1" model | tr -d '`' | awk '{print $1}')"
  printf '%s' "${v:-${SDLC_NIGHT_MODEL:-}}"
}
task_budget() { # <id> → per-task - Budget: (USD, optional leading $) else SDLC_NIGHT_TASK_USD
  local v; v="$(task_field "$1" budget | tr -d '`$' | awk '{print $1}')"
  printf '%s' "${v:-${SDLC_NIGHT_TASK_USD:-15}}"
}
task_turns() { # <id> → per-task - Turns: else SDLC_NIGHT_TASK_TURNS
  local v; v="$(task_field "$1" turns | tr -d '`' | awk '{print $1}')"
  printf '%s' "${v:-${SDLC_NIGHT_TASK_TURNS:-400}}"
}
task_minutes() { # <id> → per-task - Minutes: else SDLC_NIGHT_TASK_MINUTES
  local v; v="$(task_field "$1" minutes | tr -d '`' | awk '{print $1}')"
  printf '%s' "${v:-${SDLC_NIGHT_TASK_MINUTES:-120}}"
}
task_mem_mb() { # <id> → per-task - Memory: (MiB, optional M/MB suffix; "off" disables) else SDLC_NIGHT_MAX_MEM_MB
  local v; v="$(task_field "$1" memory | tr -d '`' | awk '{print tolower($1)}' | sed -E 's/(mib|mb|m)$//')"
  [ "$v" = off ] && return 0
  [ -n "$v" ] && { printf '%s' "$v"; return 0; }
  v="$(printf '%s' "${SDLC_NIGHT_MAX_MEM_MB:-}" | tr 'A-Z' 'a-z' | sed -E 's/(mib|mb|m)$//')"
  [ "$v" = off ] || [ "$v" = 0 ] || printf '%s' "$v"
}
validate_task_overrides() { # <id> → 0 ok, 1 bad (prints reasons)
  local id="$1" v bad=0
  v="$(task_cli "$id")"
  case "$v" in claude|gemini) ;; *) echo "$id: unknown CLI '$v' (expected claude or gemini)"; bad=1 ;; esac
  v="$(task_budget "$id")"
  printf '%s' "$v" | grep -qE '^[0-9]+(\.[0-9]+)?$' || { echo "$id: invalid Budget '$v' (expected number in USD)"; bad=1; }
  v="$(task_turns "$id")"
  case "$v" in ""|*[!0-9]*|0) echo "$id: invalid Turns '$v' (expected positive integer)"; bad=1 ;; esac
  v="$(task_minutes "$id")"
  case "$v" in ""|*[!0-9]*|0) echo "$id: invalid Minutes '$v' (expected positive integer)"; bad=1 ;; esac
  v="$(task_mem_mb "$id")"
  if [ -n "$v" ]; then case "$v" in *[!0-9]*|0) echo "$id: invalid Memory '$v' (expected positive MiB integer or off)"; bad=1 ;; esac; fi
  return $bad
}
PY_BIN=""
for _p in "${SDLC_PYTHON:-}" python3 python; do
  [ -n "$_p" ] || continue
  _pp="$(command -v "$_p" 2>/dev/null || true)"
  [ -n "$_pp" ] || continue
  case "$_pp" in *WindowsApps*) continue ;; esac
  PY_BIN="$_pp"; break
done
[ -n "$PY_BIN" ] || PY_BIN="python3"
is_protected() { printf ' %s ' "${SDLC_PROTECTED_BRANCHES:-main master}" | grep -qF " $1 "; }
plan_hash() { git hash-object "$PLAN" 2>/dev/null; }
approved_ok() { [ -f "$ST/approved" ] && [ "$(cut -d' ' -f1 "$ST/approved")" = "$(plan_hash)" ]; }

# ── one run at a time ──
running_pid() { local p; p="$(cat "$ST/lock/pid" 2>/dev/null)"; [ -n "$p" ] && kill -0 "$p" 2>/dev/null && { printf '%s' "$p"; return 0; }; return 1; }
lock() {
  mkdir -p "$ST"
  if ! mkdir "$ST/lock" 2>/dev/null; then
    running_pid >/dev/null && return 1
    rm -rf "$ST/lock"; mkdir "$ST/lock" 2>/dev/null || return 1   # a run that died without unlocking
  fi
  echo $$ > "$ST/lock/pid"
}
dirty() { [ -n "$(git status --porcelain -- . ':(exclude)ai-sdlc' 2>/dev/null)" ]; }   # ai-sdlc/ is local: never part of a task's work

preflight() { # → 0 when a run may start; prints each problem
  local bad=0 id b tcli seen_clis=""
  [ -f "$PLAN" ] || { echo "no plan ($PLAN): plan the night first with /ai-sdlc:night"; return 1; }
  [ -n "$(task_ids)" ] || { echo "the plan has no task: one '## <ID> <title>' section per task"; bad=1; }
  approved_ok || { echo "the plan is not approved as it is now: after the user's ok, bash ai-sdlc/bin/sdlc night approve"; bad=1; }
  for id in $(task_ids); do
    b="$(task_branch "$id")"; is_protected "$b" && { echo "$id: branch $b is protected"; bad=1; }
    validate_task_overrides "$id" || bad=1
    tcli="$(task_cli "$id")"
    case " $seen_clis " in *" $tcli "*) ;; *) seen_clis="$seen_clis $tcli" ;; esac
  done
  dirty && { echo "uncommitted changes in the working tree: commit or stash them first (the run checks out a branch per task)"; bad=1; }
  [ -n "$seen_clis" ] || seen_clis="$NCLI"
  for tcli in $seen_clis; do
    case "$tcli" in
      claude|gemini) command -v "$tcli" >/dev/null || { echo "$tcli is not on PATH"; bad=1; } ;;
      *) echo "unknown CLI=$tcli (expected claude or gemini)"; bad=1 ;;
    esac
  done
  git rev-parse -q --verify "refs/heads/$BASE" >/dev/null || { echo "base branch $BASE not found"; bad=1; }
  return $bad
}

# ── what claude -p / gemini -p said: its result JSON ──
read_result() { # <json file> → reason|is_error|turns|cost|session|denials|SDLC_RESULT line|Not checked line|first line of the text
  "$PY_BIN" - "$1" <<'PY' 2>/dev/null || echo "no-result|1|0|0.00||0|||"
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    d = {}
if isinstance(d, list):
    d = next((x for x in reversed(d) if isinstance(x, dict) and x.get("type") == "result"), {})
if isinstance(d, dict) and ("response" in d or "stats" in d or isinstance(d.get("error"), dict)) and "result" not in d:
    err = d.get("error")
    err_msg = err.get("message", "") if isinstance(err, dict) else (str(err) if err else "")
    text = str(d.get("response") or err_msg or "")
    models = ((d.get("stats") or {}).get("models") or {})
    turns = d.get("num_turns") or sum((m.get("api") or {}).get("totalRequests", 0) for m in models.values() if isinstance(m, dict))
    reason = d.get("terminal_reason") or ("api_error" if err else ("completed" if d else "no-result"))
    is_err = bool(err) or not d
else:
    text = str(d.get("result") or "")
    turns = d.get("num_turns") or 0
    reason = d.get("terminal_reason") or ("no-result" if not d else "")
    is_err = bool(d.get("is_error")) or not d
said = [l.strip()[len("SDLC_RESULT:"):].strip() for l in text.splitlines() if l.strip().startswith("SDLC_RESULT:")]
unchecked = [l.strip()[len("Not checked:"):].strip() for l in text.splitlines() if l.strip().startswith("Not checked:")]
first = next((l.strip() for l in text.splitlines() if l.strip()), "")
clean = lambda s: str(s).replace("|", "/").replace("\n", " ")[:200]
print("|".join([clean(reason), "1" if is_err else "0",
                str(turns), "%.2f" % float(d.get("total_cost_usd") or 0), clean(d.get("session_id") or ""),
                str(len(d.get("permission_denials") or [])), clean(said[-1] if said else ""),
                clean(unchecked[-1] if unchecked else ""), clean(first)]))
PY
}
record() { # id status branch commit cost turns minutes session note said unchecked
  local a; a="$1"; shift
  for x in "$@"; do a="$a|$(printf '%s' "$x" | tr '|\n' '/ ')"; done
  printf '%s\n' "$a" >> "$RD/results"
}
add() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.2f", a + b }'; }
over_budget() { awk -v s="$1" -v t="${SDLC_NIGHT_TOTAL_USD:-60}" 'BEGIN { exit !(t != "off" && s + 0 >= t + 0) }'; }
past_until() { # → 0 once SDLC_NIGHT_UNTIL has passed; a time earlier than the run's start is the next morning
  local u="${SDLC_NIGHT_UNTIL:-}" now
  case "$u" in [0-2][0-9]:[0-5][0-9]) ;; *) return 1 ;; esac
  u="1${u%%:*}${u##*:}"; now="1$(date +%H%M)"   # the leading 1 keeps 0600 a decimal number
  if [ "$u" -gt "$RUN_HM" ]; then [ "$now" -ge "$u" ] || [ "$now" -lt "$RUN_HM" ]
  else [ "$now" -ge "$u" ] && [ "$now" -lt "$RUN_HM" ]; fi
}
prompt_for() { # <id> <branch>
  cat <<EOF
Night run, task $1. Nobody can answer you until the morning: do not ask, work alone.
Your instructions are the section "## $1" of ai-sdlc/night/plan.md: the user approved its goal, acceptance criteria, plan and the
decisions written there before going to sleep. Do it with the ai-sdlc:run workflow on branch $2, already checked out from $BASE: stay on it.
- The approved plan is the plan gate of a FULL task: do not stop for it.
- A choice the plan leaves open (an approach, a name, a detail of scope): take the option you would recommend, go on, and log it:
  bash ai-sdlc/bin/sdlc log agent "<chose X over Y>" "<why>"
- What only the user may decide (a hook denies it as the user's call, a business rule the plan does not settle, a new dependency, a looser
  baseline, skipping e2e): do not do it and do not work around it. Leave that part out, log it, and finish the rest:
  bash ai-sdlc/bin/sdlc log ask "<what the user must decide>" "<what you did instead>"
- Never push, open a PR or merge. When bash ai-sdlc/bin/sdlc ready says yes, commit on this branch.
- End with the status card.
EOF
}

run_task() { # <id> — sets TASK_COST, and HALT_NIGHT when the night must end
  local id="$1" title branch note="" secs t0 ec mins reason iserr turns cost sid denials said unchecked text status="" commit why
  local t_cli t_model t_budget t_turns t_mins t_mem
  TASK_COST=0; HALT_NIGHT=""
  title="$(task_title "$id")"; branch="$(task_branch "$id")"
  t_cli="$(task_cli "$id")"; t_model="$(task_model "$id")"; t_budget="$(task_budget "$id")"
  t_turns="$(task_turns "$id")"; t_mins="$(task_minutes "$id")"; t_mem="$(task_mem_mb "$id")"
  printf '%s|%s|%s\n' "$id" "$(date +%s)" "$title" > "$ST/task"
  echo "── $id $title ($branch · $t_cli${t_model:+/$t_model}${t_mem:+ · mem ${t_mem}M}) $(date '+%H:%M')"
  if dirty; then HALT_NIGHT="uncommitted changes appeared in the working tree (someone working in this checkout?)"
    record "$id" failed "$branch" "" 0 0 0 "" "$HALT_NIGHT" "" "" "$t_cli" "$t_model"; return; fi
  if git rev-parse -q --verify "refs/heads/$branch" >/dev/null; then
    git checkout -q "$branch" || { record "$id" failed "$branch" "" 0 0 0 "" "could not check out $branch" "" "" "$t_cli" "$t_model"; return; }
    note="branch existed: continued on it"
  else
    git checkout -q "$BASE" || { HALT_NIGHT="could not check out $BASE"; record "$id" failed "$branch" "" 0 0 0 "" "$HALT_NIGHT" "" "" "$t_cli" "$t_model"; return; }
    GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes}" git pull -q --ff-only >/dev/null 2>&1 \
      || note="$BASE not updated (no remote, offline or diverged)"
    git checkout -q -b "$branch" || { record "$id" failed "$branch" "" 0 0 0 "" "could not create $branch" "" "" "$t_cli" "$t_model"; return; }
  fi

  secs="${SDLC_NIGHT_TASK_SECONDS:-$(( t_mins * 60 ))}"   # seconds: for the checks
  rm -f "$RD/$id.timeout"; t0="$(date +%s)"
  set -m   # claude/gemini and the watchdog each get their own process group: a time limit ends the agent with everything it started
  ( unset CLAUDECODE CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_SESSION_ID CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_SESSION_ATTENDED \
          CLAUDE_CODE_MESSAGING_SOCKET CLAUDE_CODE_MESSAGING_TOKEN CLAUDE_CODE_EXECPATH CLAUDE_PID CLAUDE_EFFORT CLAUDE_AGENT_SDK_VERSION
    export SDLC_ASK_MODE=deny SDLC_NIGHT=1 SDLC_NIGHT_TASK="$id" SDLC_NIGHT_AUDIT_LOG="$RD/audit.jsonl"
    [ -n "$t_mem" ] && export SDLC_NIGHT_MAX_MEM_MB="$t_mem"
    if [ "$t_cli" = gemini ]; then
      if [ -n "$t_mem" ]; then
        exec bash "$CORE/gate/memcap.sh" "$t_mem" -- gemini -p "$(prompt_for "$id" "$branch")" --output-format json --approval-mode auto_edit ${t_model:+--model "$t_model"}
      fi
      exec gemini -p "$(prompt_for "$id" "$branch")" --output-format json --approval-mode auto_edit ${t_model:+--model "$t_model"}
    fi
    # shellcheck disable=SC2086
    if [ -n "$t_mem" ]; then
      exec bash "$CORE/gate/memcap.sh" "$t_mem" -- claude -p "$(prompt_for "$id" "$branch")" --output-format json --permission-mode acceptEdits --allowedTools "$TOOLS" \
        --max-turns "$t_turns" --max-budget-usd "$t_budget" ${t_model:+--model "$t_model"}
    fi
    # shellcheck disable=SC2086
    exec claude -p "$(prompt_for "$id" "$branch")" --output-format json --permission-mode acceptEdits --allowedTools "$TOOLS" \
      --max-turns "$t_turns" --max-budget-usd "$t_budget" ${t_model:+--model "$t_model"}
  ) > "$RD/$id.json" 2> "$RD/$id.log" < /dev/null &
  CPID=$!
  ( sleep "$secs"; : > "$RD/$id.timeout"; kill -TERM -- "-$CPID" 2>/dev/null; sleep 20; kill -KILL -- "-$CPID" 2>/dev/null ) > /dev/null 2>&1 &
  WPID=$!
  set +m
  echo "$CPID" > "$ST/claude.pid"
  wait "$CPID"; ec=$?
  kill -TERM -- "-$WPID" 2>/dev/null; wait "$WPID" 2>/dev/null
  CPID=""; rm -f "$ST/claude.pid"
  mins=$(( ($(date +%s) - t0 + 59) / 60 ))
  IFS='|' read -r reason iserr turns cost sid denials said unchecked text <<< "$(read_result "$RD/$id.json")"
  TASK_COST="${cost:-0}"
  bash "$SDLC" e2e down >/dev/null 2>&1   # servers the agent started for e2e (sdlc e2e up) do not outlive its task

  if [ "$(git rev-parse --abbrev-ref HEAD)" != "$branch" ]; then
    HALT_NIGHT="the agent left $branch for $(git rev-parse --abbrev-ref HEAD); the working tree is as it left it"
    record "$id" failed "$branch" "" "$cost" "$turns" "$mins" "$sid" "$HALT_NIGHT" "$said" "$unchecked" "$t_cli" "$t_model"; return
  fi
  if [ -f "$RD/$id.timeout" ]; then status=stopped; note="time limit: ${t_mins} min"
  elif [ -f "$ST/stop" ] && [ "$ec" -ge 128 ]; then status=stopped; note="stopped by the user (night stop --now)"
  elif [ "$ec" = 137 ] && [ -n "$t_mem" ]; then status=stopped; note="oom-exceeded: killed at ${t_mem} MB memory cap (exit 137)"
  else
    case "$reason" in
      max_turns) status=stopped; note="turn limit: ${t_turns}" ;;
      budget_exhausted) status=stopped; note="budget limit: \$${t_budget}" ;;
      completed) ;;
      *) if [ "$iserr" = 1 ]; then status=failed; note="$t_cli ended with ${reason:-an error}: ${text:-see $RD/$id.log}"
           # nothing done at all (not logged in, usage limit, no network): the next task would fail the same way
           [ "${turns:-0}" -le 1 ] && HALT_NIGHT="$t_cli could not work: ${text:-$reason}"
         fi ;;
    esac
  fi
  [ "${denials:-0}" -gt 0 ] && note="${note:+$note; }$denials tool call(s) denied"

  if dirty; then   # leave a clean tree for the next task: ready code is committed as it is, anything else as a WIP commit
    if git check-ignore -q ai-sdlc/ 2>/dev/null; then git add -A -- .
    else git add -A -- . ':(exclude)ai-sdlc'; fi
    if [ -z "$status" ] && bash "$SDLC" ready >/dev/null 2>&1 && git commit -q -m "night $id: $title" >/dev/null 2>&1; then :
    else
      git commit -q --no-verify -m "night $id: WIP, not ready - $title" >/dev/null 2>&1 || {
        HALT_NIGHT="could not commit the work of $id; the working tree is as the agent left it"
        record "$id" failed "$branch" "" "$cost" "$turns" "$mins" "$sid" "$HALT_NIGHT" "$said" "$unchecked" "$t_cli" "$t_model"; return; }
      note="${note:+$note; }work kept as a WIP commit"
    fi
  fi
  commit="$(git rev-parse --short HEAD)"
  if [ -z "$status" ]; then
    if [ "$(git rev-list --count "$BASE..HEAD" 2>/dev/null)" = 0 ]; then status=no-change
    elif bash "$SDLC" ready --head >/dev/null 2>&1; then status=done
    else status=not-ready
      why="$(bash "$SDLC" ready --head 2>/dev/null | grep -E '^(tests|review):' | grep '⇒' | sed 's/ ⇒.*//; s/^\([a-z]*\): */\1: /' | tr '\n' ';' | sed 's/;$//; s/;/; /g')"
      note="${note:+$note; }${why:-sdlc ready says no}"
    fi
  fi
  record "$id" "$status" "$branch" "$commit" "$cost" "$turns" "$mins" "$sid" "$note" "$said" "$unchecked" "$t_cli" "$t_model"
  echo "   $status · $mins min · \$$cost${note:+ · $note}"
}

decisions_of() { # <branch> <agent|ask> → this run's log lines for that branch, as markdown list items
  awk -F'|' -v b="$1" -v w="$2" -v s="$START_TS" '$2 == b && $3 == w && $1 >= s { printf "  - %s%s\n", $4, ($5 != "" ? " — " $5 : "") }' ai-sdlc/decisions.log 2>/dev/null
}
checkpoints_of() { # <branch> → brief "STAGE | title | guide" lines for files changed on $BASE...<branch>
  local br="$1" files
  [ -n "${SDLC_CHECKPOINTS:-}" ] || return 0
  files="$(git diff --name-only "$BASE...$br" 2>/dev/null | grep -vE '^ai-sdlc/' || true)"
  [ -n "$files" ] || return 0
  ( set -- ; while IFS= read -r _f; do [ -n "$_f" ] && set -- "$@" "$_f"; done <<< "$files"
    [ $# -gt 0 ] && bash "$SDLC" checkpoints --stage VERIFY,HANDOFF --brief "$@" 2>/dev/null ) | grep -v '^none$' || true
}
write_report() {
  local f="$RD/report.md" ended counts id st br cm cost turns mins sid note said unchecked tcli tmod asks agent cps n=0 stat
  ended="$(date '+%Y-%m-%d %H:%M')"
  counts="$(awk -F'|' '{ n[$2]++ } END { for (s in n) printf "%s%d %s", (c++ ? " · " : ""), n[s], s }' "$RD/results")"
  {
    printf '# Night run %s\n\n' "$RUN"
    printf -- '- %s to %s · %s · estimated cost $%s (list price; on a subscription this is usage, not a bill)\n' "$START_TS" "$ended" "${counts:-no task}" "$SPENT"
    printf -- '- Plan as approved: `%s/plan.md` · logs: `%s/`%s\n' "$RD" "$RD" "$([ -f "$RD/audit.jsonl" ] && printf ' · audit: `%s/audit.jsonl`' "$RD")"
    [ -n "$HALT" ] && printf -- '- Ended early: %s\n' "$HALT"
    printf '\n## Needs you\n\n'
    while IFS='|' read -r id st br cm cost turns mins sid note said unchecked tcli tmod; do
      asks="$(decisions_of "$br" ask)"
      case "$st" in done|no-change|skipped) ;; *) printf -- '- **%s** %s: %s\n' "$id" "$st" "$note"; n=$((n + 1)) ;; esac
      [ -n "$asks" ] && { printf -- '- **%s** decide:\n%s\n' "$id" "$asks"; n=$((n + 1)); }
      case "$st" in skipped|no-change) ;; *)
        cps="$(checkpoints_of "$br")"
        if [ -n "$cps" ]; then
          while IFS='|' read -r _cst _ct _cg; do
            [ -n "$_ct" ] || continue
            printf -- '- **%s** external checkpoint: %s (`%s`)\n' "$id" "$(printf '%s' "$_ct" | sed 's/^ //; s/ $//')" "$(printf '%s' "$_cg" | sed 's/^ //; s/ $//')"
            n=$((n + 1))
          done <<< "$cps"
        fi ;;
      esac
    done < "$RD/results"
    [ "$n" = 0 ] && printf 'Nothing.\n'
    printf '\n| Task | Result | Branch | Commit | Min | Cost | Turns |\n|---|---|---|---|---|---|---|\n'
    while IFS='|' read -r id st br cm cost turns mins sid note said unchecked tcli tmod; do
      printf '| %s | %s | %s | %s | %s | $%s | %s |\n' "$id" "$st" "$br" "${cm:--}" "$mins" "$cost" "$turns"
    done < "$RD/results"
    while IFS='|' read -r id st br cm cost turns mins sid note said unchecked tcli tmod; do
      printf '\n## %s %s\n\n' "$id" "$(task_title "$id")"
      printf -- '- Result: **%s**%s\n' "$st" "${note:+ · $note}"
      [ -n "$tmod" ] && printf -- '- Runner: `%s` · model `%s`\n' "${tcli:-$NCLI}" "$tmod"
      [ -n "$said" ] && printf -- '- Agent: %s\n' "$said"
      [ -n "$unchecked" ] && printf -- '- Not checked: %s\n' "$unchecked"
      [ "$st" = skipped ] && continue
      agent="$(decisions_of "$br" agent)"; asks="$(decisions_of "$br" ask)"; cps="$(checkpoints_of "$br")"
      [ -n "$agent" ] && printf -- '- Decided alone:\n%s\n' "$agent"
      [ -n "$asks" ] && printf -- '- Left for you:\n%s\n' "$asks"
      if [ -n "$cps" ]; then
        printf -- '- External checkpoint(s) before merge:\n'
        while IFS='|' read -r _cst _ct _cg; do
          [ -n "$_ct" ] || continue
          printf -- '  - %s (`%s`)\n' "$(printf '%s' "$_ct" | sed 's/^ //; s/ $//')" "$(printf '%s' "$_cg" | sed 's/^ //; s/ $//')"
        done <<< "$cps"
      fi
      stat="$(git diff --shortstat "$BASE...$br" 2>/dev/null | sed 's/^ *//')"
      [ -n "$cm" ] && printf -- '- Branch `%s` at `%s`: %s · see it: `git diff %s...%s`\n' "$br" "$cm" "${stat:-no change}" "$BASE" "$br"
      [ -n "$sid" ] && printf -- '- That conversation: `%s --resume %s`\n' "${tcli:-$NCLI}" "$sid"
    done < "$RD/results"
  } > "$f"
  mkdir -p "$(dirname "$REPORT")"; cp "$f" "$REPORT"
}

cmd_run() {
  local id
  lock || { echo "a night run is already running (pid $(running_pid))"; exit 1; }
  trap 'rm -rf "$ST/lock" "$ST/task"' EXIT
  trap ': > "$ST/stop"; [ -n "${CPID:-}" ] && kill -TERM -- "-$CPID" 2>/dev/null' INT TERM
  rm -f "$ST/stop"
  preflight || exit 1
  ORIG="$(git rev-parse --abbrev-ref HEAD)"
  RUN="$(date +%Y%m%d-%H%M%S)"; RUN_HM="1$(date +%H%M)"; START_TS="$(date '+%Y-%m-%d %H:%M')"
  RD="$ST/runs/$RUN"; mkdir -p "$RD"; : > "$RD/results"; cp "$PLAN" "$RD/plan.md"; printf '%s\n' "$RUN" > "$ST/current"
  PH="$(plan_hash)"; SPENT=0.00; HALT=""
  echo "night run $RUN: $(task_ids | tr '\n' ' ')from $ORIG, base $BASE"
  for id in $(task_ids); do
    if [ -z "$HALT" ]; then
      if [ -f "$ST/stop" ]; then HALT="stopped by the user (night stop)"
      elif past_until; then HALT="past $SDLC_NIGHT_UNTIL (SDLC_NIGHT_UNTIL)"
      elif over_budget "$SPENT"; then HALT="the night's estimated cost reached \$${SDLC_NIGHT_TOTAL_USD:-60} (SDLC_NIGHT_TOTAL_USD)"
      elif [ "$(plan_hash)" != "$PH" ]; then HALT="the plan changed during the run: approve it again"; fi
    fi
    if [ -n "$HALT" ]; then record "$id" skipped "$(task_branch "$id")" "" 0 0 0 "" "$HALT" ""; continue; fi
    run_task "$id"
    SPENT="$(add "$SPENT" "$TASK_COST")"
    [ -n "$HALT_NIGHT" ] && HALT="$HALT_NIGHT"
  done
  dirty || git checkout -q "$ORIG" 2>/dev/null
  write_report
  echo "report: $REPORT"
  command -v osascript >/dev/null && osascript -e "display notification \"$(awk -F'|' '{ n[$2]++ } END { for (s in n) printf "%s%d %s", (c++ ? ", " : ""), n[s], s }' "$RD/results")\" with title \"ai-sdlc night run\"" >/dev/null 2>&1
  ! grep -qvE '^[^|]*\|done\|' "$RD/results"
}

cmd_start() {
  local pid id
  pid="$(running_pid)" && { echo "a night run is already running (pid $pid): bash ai-sdlc/bin/sdlc night status"; exit 1; }
  preflight || exit 1
  mkdir -p "$ST"; rm -f "$ST/stop"
  echo "tasks, in order:"
  for id in $(task_ids); do
    local tm tcli tmem meta
    tcli="$(task_cli "$id")"; tm="$(task_model "$id")"; tmem="$(task_mem_mb "$id")"
    meta="${tcli}${tm:+/$tm}${tmem:+ · ${tmem}M}"
    printf '  %-8s %-6s %-36s [%-18s] %s\n' "$id" "$(task_field "$id" level | awk '{print toupper($1)}')" "$(task_branch "$id")" "$meta" "$(task_title "$id")"
  done
  echo "limits per task (defaults): ${SDLC_NIGHT_TASK_MINUTES:-120} min · ${SDLC_NIGHT_TASK_TURNS:-400} turns · \$${SDLC_NIGHT_TASK_USD:-15}${SDLC_NIGHT_MAX_MEM_MB:+ · mem ${SDLC_NIGHT_MAX_MEM_MB}M} · night: \$${SDLC_NIGHT_TOTAL_USD:-60}${SDLC_NIGHT_UNTIL:+ · no new task after $SDLC_NIGHT_UNTIL}"
  set -m   # its own process group: closing the chat that started it does not end it
  if command -v caffeinate >/dev/null; then nohup caffeinate -i bash "$0" run > "$ST/night.out" 2>&1 < /dev/null &
  else nohup bash "$0" run > "$ST/night.out" 2>&1 < /dev/null & fi
  pid=$!; set +m
  sleep 2
  if ! kill -0 "$pid" 2>/dev/null; then
    grep -q '^report: ' "$ST/night.out" 2>/dev/null && { echo "the run already finished:"; sed 's/^/  /' "$ST/night.out"; exit 0; }
    echo "the run ended at once:"; sed 's/^/  /' "$ST/night.out"; exit 1
  fi
  echo "started (pid $pid) · progress: bash ai-sdlc/bin/sdlc night status · stop: bash ai-sdlc/bin/sdlc night stop"
  echo "keep the Mac on power with the lid open: caffeinate prevents idle sleep, not lid-close sleep"
}

cmd_status() {
  local pid cur id t title st br cm cost turns mins sid note said unchecked
  if pid="$(running_pid)"; then
    IFS='|' read -r id t title < "$ST/task" 2>/dev/null
    echo "running (pid $pid)${id:+ · on $id $title since $(date -r "$t" '+%H:%M' 2>/dev/null || date -d "@$t" '+%H:%M' 2>/dev/null)}$([ -f "$ST/stop" ] && echo ' · stop requested')"
  else echo "not running"; fi
  cur="$(cat "$ST/current" 2>/dev/null)"
  [ -n "$cur" ] && [ -f "$ST/runs/$cur/results" ] || { echo "no run yet"; exit 0; }
  echo "run $cur:"
  while IFS='|' read -r id st br cm cost turns mins sid note said unchecked; do
    printf '  %-8s %-10s %-36s %4s min  $%-6s %s\n' "$id" "$st" "$br" "$mins" "$cost" "$note"
  done < "$ST/runs/$cur/results"
  [ -z "$pid" ] && [ -f "$REPORT" ] && echo "report: $REPORT"
  exit 0
}

cmd="${1:-}"; shift || true
case "$cmd" in
  new)
    mkdir -p ai-sdlc/night
    if [ -f "$PLAN" ]; then echo "keep    $PLAN"; else cp "$CORE/templates/night/plan.md" "$PLAN"; echo "created $PLAN"; fi ;;
  approve)
    [ -f "$PLAN" ] || { echo "no plan ($PLAN): plan the night first with /ai-sdlc:night"; exit 1; }
    pid="$(running_pid)" && { echo "a night run is in progress (pid $pid): approve after it ends"; exit 1; }
    ids="$(task_ids | tr '\n' ' ')"; [ -n "$ids" ] || { echo "the plan has no task: one '## <ID> <title>' section per task"; exit 1; }
    bad=0
    for id in $ids; do
      case "$(task_title "$id")" in ""|*"<"*) echo "$id has no title yet"; bad=1 ;; esac
      b="$(task_branch "$id")"; is_protected "$b" && { echo "$id: branch $b is protected"; bad=1; }
      validate_task_overrides "$id" || bad=1
    done
    dup="$(task_ids | sort | uniq -d | tr '\n' ' ')"; [ -n "$dup" ] && { echo "task ids used twice: $dup"; bad=1; }
    [ "$bad" = 0 ] || exit 1
    mkdir -p "$ST"; printf '%s %s\n' "$(plan_hash)" "$(date +%s)" > "$ST/approved"
    decision_log user "night plan approved: $ids"
    echo "approved: $(printf '%s' "$ids" | wc -w | tr -d ' ') task(s): $ids - start: bash ai-sdlc/bin/sdlc night start" ;;
  start) cmd_start ;;
  run) cmd_run ;;
  status) cmd_status ;;
  stop)
    pid="$(running_pid)" || { echo "no night run is running"; exit 0; }
    : > "$ST/stop"; echo "no new task will start"
    if [ "${1:-}" = --now ] && p="$(cat "$ST/claude.pid" 2>/dev/null)" && [ -n "$p" ]; then
      kill -TERM -- "-$p" 2>/dev/null && echo "the current task is being stopped; its work is kept as a WIP commit"
    fi ;;
  report)
    [ -f "$REPORT" ] && cat "$REPORT" || echo "no report yet" ;;
  *) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; [ -z "$cmd" ] || [ "$cmd" = help ] || exit 2 ;;
esac
