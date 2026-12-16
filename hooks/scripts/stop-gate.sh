#!/usr/bin/env bash
# Stop: (1) applicable e2e never attempted on the current code ⇒ block once; (1b) source changed with no review of this code ⇒ block once;
# (2) code changed after the last gate run ⇒ ask once to run the gate; (3) a finished task in a long conversation ⇒ a /clear note for the user.
. "$(dirname "$0")/lib.sh"
[ "$FOREIGN_WORKSPACE" = 1 ] && done_empty
hook_off STOPGATE && done_empty
{ [ "$(jget stop_hook_active)" = "true" ] || [ "$(jget continuationActive)" = "true" ]; } && done_empty

stop_checks() { # for the project in ROOT: print the block decision when the agent must not stop yet
  [ -n "$BRANCH" ] && is_protected "$BRANCH" && return 0
  session_untouched && return 0   # this conversation changed no code here: what it found unfinished is not its hand-off (a question, a look around)
  mkdir -p "$STATE_DIR" 2>/dev/null
  local pr; pr="$(proj_rel)"; P="${pr:+$pr: }"; IN="${pr:+cd $pr && }"   # a session above several projects: say which, and how to reach it

  # (1) e2e — judged against the branch diff, so it also fires after the agent has committed.
  # MISSING/STALE = never attempted on this code. NOTREADY/FAIL are valid places to stop (they were attempted and recorded).
  if [ "${SDLC_E2E:-auto}" != off ] && [ -f "$CORE/gate/e2e.sh" ]; then
    es="$( (set -a; . "$ROOT/ai-sdlc/sdlc.config.sh"; set +a; cd "$ROOT" && bash "$CORE/gate/e2e.sh" status --machine) 2>/dev/null | awk -F'|' '$2=="MISSING"||$2=="STALE"{printf "%s(%s) ", $1, $2}')"
    if [ -n "$es" ]; then
      esig="$(printf '%s %s' "$es" "$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)$(git -C "$ROOT" status --porcelain 2>/dev/null | sdlc_sha1 | cut -c1-8)" | sdlc_sha1 | cut -c1-16)"
      if [ "$(cat "$STATE_DIR/stop-nag-e2e" 2>/dev/null)" != "$esig" ]; then
        printf '%s' "$esig" > "$STATE_DIR/stop-nag-e2e"
        stop_block "[ai-sdlc] ${P}End-to-end tests apply to this change but were not run on the current code: $es. Run: ${IN}bash ai-sdlc/bin/sdlc gate --full --e2e --quiet . If the environment is not ready and nothing can be started (sdlc e2e up), tell the user what to start or offer the waiver (sdlc e2e waive — the user approves it in a prompt). Never skip e2e silently."
        return 0
      fi
    fi
  fi

  # (1b) review — a source file changed and the gatekeeper has not reviewed exactly this code ⇒ block once. (MICRO = no source file touched, so it never gets here.)
  if ! hook_off REVIEWNAG && [ -f "$CORE/bin/sdlc" ]; then
    if rn="$( (set -a; . "$ROOT/ai-sdlc/sdlc.config.sh"; set +a; cd "$ROOT" && bash "$CORE/bin/sdlc" review needed) 2>/dev/null)"; then
      rsig="$(printf '%s %s' "$rn" "$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)$(git -C "$ROOT" status --porcelain 2>/dev/null | sdlc_sha1 | cut -c1-8)" | sdlc_sha1 | cut -c1-16)"
      if [ "$(cat "$STATE_DIR/stop-nag-review" 2>/dev/null)" != "$rsig" ]; then
        printf '%s' "$rsig" > "$STATE_DIR/stop-nag-review"
        stop_block "[ai-sdlc] ${P}$rn. Every source change gets one review before hand-off: run  ${IN}bash ai-sdlc/bin/sdlc review tier  — 'self' (small, low-risk diff, or a small change after the gatekeeper's PASS): check it against  sdlc checklist self-review  and record  sdlc review self \"<what you checked>\" ; 'gatekeeper': spawn a new ai-sdlc:gatekeeper agent in the foreground${pr:+ with the project folder $pr} and wait for its reply (it records its verdict; never SendMessage to an earlier one, never poll review status). Changing a source file is never MICRO. After a BLOCK and a fix, the re-review covers only the delta."
        return 0
      fi
    fi
  fi

  # (2) gate staleness for uncommitted code
  changed="$(git -C "$ROOT" status --porcelain --untracked-files=all 2>/dev/null | sed 's/^...//; s/.* -> //' | grep -vE '\.md$' || true)"
  [ -z "$changed" ] && return 0
  newest=0
  while IFS= read -r f; do t="$(mtime "$ROOT/$f")"; [ "$t" -gt "$newest" ] && newest="$t"; done <<< "$changed"
  last=0; [ -f "$STATE_DIR/last-gate" ] && read -r last _ < "$STATE_DIR/last-gate"
  [ "$newest" -le "${last:-0}" ] && return 0
  sig="$(printf '%s %s' "$changed" "$newest" | sdlc_sha1 | cut -c1-16)"
  [ "$(cat "$STATE_DIR/stop-nag" 2>/dev/null)" = "$sig" ] && return 0
  printf '%s' "$sig" > "$STATE_DIR/stop-nag"
  n="$(printf '%s\n' "$changed" | grep -c .)"
  stop_block "[ai-sdlc] ${P}$n code file(s) changed after the last gate run. If this unit of work is finished, run: ${IN}bash ai-sdlc/bin/sdlc gate --fast --quiet (or --full before hand-off) and report the result. If work is still in progress, say so in one line and stop."
}

# (3) a finished task in a long conversation ⇒ a note for the user, not the model (systemMessage: no turn, nothing added to the context):
# /clear before the next task. Every turn re-reads the whole conversation; in real sessions 90 % of the cache reads happened above 150k tokens,
# mostly in conversations that carried task after task. The workflow's state lives in ai-sdlc/ and git, so a new conversation loses nothing.
work_dirty() { [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=all 2>/dev/null | sed 's/^...//; s/.* -> //' | grep -vE '(\.md$|^ai-sdlc/)')" ]; }
task_done() { # the project in ROOT: on a feature branch, committed, and `sdlc ready` says yes for code it reviewed (not "no source file changed")
  [ -n "$BRANCH" ] && is_protected "$BRANCH" && return 1
  work_dirty && return 1
  [ "$( (set -a; . "$ROOT/ai-sdlc/sdlc.config.sh"; set +a; cd "$ROOT" && bash "$CORE/bin/sdlc" ready) 2>/dev/null | tail -1)" = "ready:   yes" ]
}
context_tokens() { # → the context of the conversation's last model turn (input + cache read + cache write, from its transcript); 0 = unknown
  local tp; tp="$(jget transcript_path)"; case "$tp" in "~"*) tp="$HOME${tp#\~}" ;; esac
  [ -f "$tp" ] || { echo 0; return; }
  "$PY_BIN" -c 'import json, os, sys
p = sys.argv[1]; n = 0
with open(p, "rb") as f:
    size = os.path.getsize(p)
    if size > 4000000: f.seek(size - 4000000)
    data = f.read().decode("utf-8", "replace")
for line in data.splitlines():
    try: m = json.loads(line)
    except Exception: continue
    if m.get("type") != "assistant" or m.get("isSidechain"): continue
    u = (m.get("message") or {}).get("usage") or {}
    c = u.get("input_tokens", 0) + u.get("cache_read_input_tokens", 0) + u.get("cache_creation_input_tokens", 0)
    if c: n = c
print(n)' "$tp" 2>/dev/null || echo 0
}
clear_hint() { # once per conversation and commit, when the context is above SDLC_CLEAR_HINT tokens (default 150000; off: never)
  local lim="${SDLC_CLEAR_HINT:-150000}" n sig
  case "$lim" in ""|off|*[!0-9]*) return 0 ;; esac
  n="$(context_tokens)"; [ "${n:-0}" -gt "$lim" ] || return 0
  mkdir -p "$STATE_DIR" 2>/dev/null
  sig="$(session_id_) $(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"
  [ "$(cat "$STATE_DIR/clear-hint" 2>/dev/null)" = "$sig" ] && return 0
  printf '%s' "$sig" > "$STATE_DIR/clear-hint"
  R="[ai-sdlc] The task is finished (committed, gate green, reviewed) and this conversation holds about $((n / 1000))k tokens of context — every further turn re-reads all of it. Start the next task with /clear: the workflow keeps its state in ai-sdlc/ and git, so nothing is lost." \
    emit '{"systemMessage":os.environ["R"]}'
}

if [ "$SDLC_ACTIVE" = 1 ]; then
  out="$(stop_checks)"; [ -n "$out" ] && { printf '%s\n' "$out"; exit 0; }
  [ "$HOST" = antigravity ] || { task_done && clear_hint; }
  done_empty
fi
# A session opened above several projects: each one is checked in its own subshell (its config stays its own); the first with unfinished work speaks.
# The /clear note needs one project finished and none with uncommitted code.
done_r=""; dirty=0
while IFS= read -r r; do
  [ -n "$r" ] || continue
  out="$(retarget "$r"; stop_checks)"
  [ -n "$out" ] && { printf '%s\n' "$out"; exit 0; }
  case "$(retarget "$r"; if task_done; then echo done; elif work_dirty; then echo dirty; fi)" in
    done) [ -n "$done_r" ] || done_r="$r" ;;
    dirty) dirty=1 ;;
  esac
done <<< "$(child_projects)"
[ "$HOST" = antigravity ] || { [ -n "$done_r" ] && [ "$dirty" = 0 ] && { retarget "$done_r"; clear_hint; }; }
done_empty
