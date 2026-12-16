#!/usr/bin/env bash
# Checks for the night run (gate/night.sh via sdlc night) on a throw-away repo, with a fake `claude` on PATH: no model calls, no network.
set -uo pipefail
CORE="$(cd "$(dirname "$0")/.." && pwd)"; SDLC="$CORE/bin/sdlc"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
rc=0
check() { # <name> <exit status of the test: 0 holds> [output to show when it does not]
  if [ "$2" = 0 ]; then echo "PASS  $1"; else echo "FAIL  $1"; [ -n "${3:-}" ] && printf '%s\n' "$3" | sed 's/^/      /'; rc=1; fi
}
has() { printf '%s\n' "$1" | grep -qE -- "$2"; }
night() { out="$(bash "$SDLC" night "$@" 2>&1)"; ec=$?; }
results() { cat ai-sdlc/.state/night/runs/"$(cat ai-sdlc/.state/night/current)"/results; }
plan() { mkdir -p ai-sdlc/night; cat > ai-sdlc/night/plan.md; bash "$SDLC" night approve >/dev/null; }

# fake `claude -p`: records its arguments and environment, runs the task's script, prints the task's result JSON (default: a success)
mkdir -p "$T/bin" "$T/fake" "$T/repo"
cat > "$T/bin/claude" <<'EOF'
#!/usr/bin/env bash
t="${SDLC_NIGHT_TASK:-none}"
printf '%s\n' "$@" > "$FAKE/$t.args"; env > "$FAKE/$t.env"
[ -f "$FAKE/$t.sh" ] && bash "$FAKE/$t.sh" > /dev/null   # stdout is the result JSON
if [ -f "$FAKE/$t.json" ]; then cat "$FAKE/$t.json"
else printf '{"type":"result","subtype":"success","is_error":false,"num_turns":12,"total_cost_usd":1.25,"session_id":"s-%s","terminal_reason":"completed","permission_denials":[],"result":"done\\nSDLC_RESULT: DONE feat/x abc"}\n' "$t"; fi
EOF
chmod +x "$T/bin/claude"
export PATH="$T/bin:$PATH" FAKE="$T/fake"

cd "$T/repo" && git init -q -b main . && git config user.email t@t && git config user.name t
mkdir -p ai-sdlc src docs
cat > ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_BRANCH_PREFIX=feat/
SDLC_APPS=app
APP_app_DIR=.
APP_app_SRC_RE='\.js$'
EOF
printf 'ai-sdlc/\n' >> .git/info/exclude
echo "export const a = 1" > src/a.js; echo "# readme" > docs/readme.md
git add -A && git commit -qm base

# ── before the night: a plan, the user's approval, a clean tree ──
night start
check "start without a plan is refused" "$( [ "$ec" = 1 ] && has "$out" 'no plan'; echo $?)" "$out"
night new; check "new writes the plan template" "$( has "$out" 'created ai-sdlc/night/plan.md'; echo $?)" "$out"
night new; check "new keeps an existing plan" "$( has "$out" '^keep'; echo $?)" "$out"
night approve
check "the template's example task is not approvable" "$( [ "$ec" = 1 ] && has "$out" 'N1 has no title yet'; echo $?)" "$out"
cat > ai-sdlc/night/plan.md <<'EOF'
# Night run plan

## N1 Document the setup
- Branch: feat/n1-docs
- Level: LIGHT
- Goal: a setup section in the readme

## N2 Add the b helper
- Branch: `feat/n2-helper`
- Level: LIGHT
- Goal: a helper
EOF
night run
check "a plan nobody approved does not run" "$( [ "$ec" = 1 ] && has "$out" 'not approved'; echo $?)" "$out"
night approve
check "approve lists the tasks and logs the user's ok" "$( has "$out" 'approved: 2 task' && grep -q '|user|night plan approved: N1 N2' ai-sdlc/decisions.log; echo $?)" "$out"
echo "x" > src/tmp.js; night start
check "uncommitted changes stop the start" "$( [ "$ec" = 1 ] && has "$out" 'uncommitted changes'; echo $?)" "$out"
rm src/tmp.js
printf '\nedited after the ok\n' >> ai-sdlc/night/plan.md; night start
check "a plan edited after its approval is refused" "$( [ "$ec" = 1 ] && has "$out" 'not approved as it is now'; echo $?)" "$out"
night approve
mkdir -p ai-sdlc/.state/night/lock; echo $$ > ai-sdlc/.state/night/lock/pid; night start
check "a second run is refused while one runs" "$( [ "$ec" = 1 ] && has "$out" 'already running'; echo $?)" "$out"
rm -rf ai-sdlc/.state/night/lock
sed 's/feat\/n2-helper/main/' ai-sdlc/night/plan.md > "$T/p" && cp "$T/p" ai-sdlc/night/plan.md; night approve
check "a task on a protected branch is refused" "$( [ "$ec" = 1 ] && has "$out" 'N2: branch main is protected'; echo $?)" "$out"
sed 's/`main`/`feat\/n2-helper`/' ai-sdlc/night/plan.md > "$T/p" && cp "$T/p" ai-sdlc/night/plan.md; night approve

# ── the night: N1 changes docs only (ready ⇒ done), N2 changes code with no gate (not ready ⇒ WIP) and logs its own choice and a question ──
echo 'echo "## Setup" >> docs/readme.md' > "$FAKE/N1.sh"
cat > "$FAKE/N2.sh" <<EOF
echo "export const b = 2" > src/b.js
bash "$SDLC" log agent "named it b" "matches a.js"
bash "$SDLC" log ask "add left-pad as a dependency?" "padded by hand"
EOF
printf '{"type":"result","subtype":"success","is_error":false,"num_turns":9,"total_cost_usd":0.75,"session_id":"s-N2","terminal_reason":"completed","permission_denials":[],"result":"%s"}\n' \
  'not ready\nNot checked: iOS build (no simulator here) - the prompt may not show\nSDLC_RESULT: NEEDS_HUMAN decision left-pad' > "$FAKE/N2.json"
CLAUDECODE=1 night run
check "a run with a task not done exits 1" "$( [ "$ec" = 1 ]; echo $?)" "$out"
r="$(results)"
check "N1 (docs only, ready) is done" "$( has "$r" '^N1\|done\|feat/n1-docs\|'; echo $?)" "$r"
check "N2 (code, no gate, no review) is not-ready, with why" "$( has "$r" '^N2\|not-ready\|feat/n2-helper\|.*WIP commit; tests: no green gate --full on this code; review: none on this code'; echo $?)" "$r"
check "ready work is committed as it is" "$( [ "$(git log -1 --format=%s feat/n1-docs)" = "night N1: Document the setup" ]; echo $?)" "$(git log -1 --format=%s feat/n1-docs)"
check "other work is kept as a WIP commit" "$( git log -1 --format=%s feat/n2-helper | grep -q '^night N2: WIP, not ready'; echo $?)" "$(git log -1 --format=%s feat/n2-helper)"
check "the user's branch is back, the tree clean" "$( [ "$(git rev-parse --abbrev-ref HEAD)" = main ] && [ -z "$(git status --porcelain -- . ':(exclude)ai-sdlc')" ]; echo $?)" "$(git status --short)"
check "each task runs in a branch of its own from the base" "$( [ "$(git merge-base feat/n2-helper main)" = "$(git rev-parse main)" ] && [ "$(git show feat/n2-helper:docs/readme.md)" = "# readme" ]; echo $?)"
e="$(cat "$FAKE/N1.env")"
check "the agent runs with SDLC_ASK_MODE=deny and SDLC_NIGHT=1" "$( has "$e" '^SDLC_ASK_MODE=deny$' && has "$e" '^SDLC_NIGHT=1$'; echo $?)"
check "a run started from a Claude Code session does not pass its session on" "$( ! has "$e" '^CLAUDECODE='; echo $?)"
a="$(cat "$FAKE/N1.args")"
check "claude -p with JSON output, acceptEdits and the per-task limits" "$( has "$a" '^-p$' && has "$a" '^--output-format$' && has "$a" '^acceptEdits$' && has "$a" '^--max-budget-usd$' && has "$a" '^15$' && has "$a" '^--max-turns$' && has "$a" '^400$'; echo $?)" "$a"
check "the prompt names the task, its plan section and its branch" "$( has "$a" 'Night run, task N1' && has "$a" '"## N1" of ai-sdlc/night/plan.md' && has "$a" 'on branch feat/n1-docs'; echo $?)" "$a"
rep="$(cat ai-sdlc/night/report.md)"
check "the report starts with what needs the user" "$( has "$rep" '^## Needs you' && has "$rep" '\*\*N2\*\* not-ready' && has "$rep" 'add left-pad as a dependency\? — padded by hand'; echo $?)" "$rep"
check "the report lists what the agent decided alone" "$( has "$rep" 'Decided alone:' && has "$rep" 'named it b — matches a\.js'; echo $?)" "$rep"
check "the report gives the conversation to resume and the agent's last line" "$( has "$rep" 'claude --resume s-N1' && has "$rep" 'Agent: DONE feat/x abc'; echo $?)" "$rep"
check "the report shows what the agent could not check, only where it said so" "$( has "$rep" '^- Not checked: iOS build \(no simulator here\) - the prompt may not show$' && [ "$(printf '%s\n' "$rep" | grep -c 'Not checked:')" = 1 ] \
  && [ "$(printf '%s\n' "$rep" | sed -n '/^## N2 /,$p' | grep -c 'Not checked:')" = 1 ]; echo $?)" "$rep"
night status
check "status after the run: not running, the results" "$( has "$out" '^not running' && has "$out" 'N1 +done'; echo $?)" "$out"
night report; check "report prints the last report" "$( has "$out" '^# Night run '; echo $?)"
lg="$(bash "$SDLC" log --all)"; check "sdlc log shows the questions left for the user" "$( has "$lg" 'ask +feat/n2-helper: add left-pad'; echo $?)" "$lg"

# ── claude cannot work at all (not logged in, usage limit): the night ends instead of failing every task ──
printf '{"type":"result","subtype":"success","is_error":true,"num_turns":1,"total_cost_usd":0,"terminal_reason":"api_error","result":"Not logged in · Please run /login"}\n' > "$FAKE/N3.json"
plan <<'EOF'
## N3 First
- Branch: feat/n3
## N4 Second
- Branch: feat/n4
EOF
night run; r="$(results)"
check "a task claude could not start fails, the night ends" "$( has "$r" '^N3\|failed\|.*api_error: Not logged in' && has "$r" '^N4\|skipped\|.*claude could not work: Not logged in' && [ ! -f "$FAKE/N4.args" ]; echo $?)" "$r"

# ── limits: the time limit ends claude and everything it started; an empty result is no-change ──
cat > "$FAKE/N5.sh" <<'EOF'
sleep 60 & echo $! > "$FAKE/N5.child"
sleep 30
EOF
plan <<'EOF'
## N5 Slow
- Branch: feat/n5
## N6 Nothing to do
- Branch: feat/n6
EOF
SDLC_NIGHT_TASK_SECONDS=2 night run; r="$(results)"
check "the time limit stops a task" "$( has "$r" '^N5\|stopped\|.*time limit'; echo $?)" "$r"
check "what the agent started dies with it" "$( ! kill -0 "$(cat "$FAKE/N5.child")" 2>/dev/null; echo $?)"
check "a task that changes nothing is no-change, and the night goes on" "$( has "$r" '^N6\|no-change\|'; echo $?)" "$r"

# ── the user stops the night; the night's cost cap ──
echo "bash \"$SDLC\" night stop" > "$FAKE/N7.sh"
plan <<'EOF'
## N7 Stops the night
- Branch: feat/n7
## N8 Never starts
- Branch: feat/n8
EOF
night run; r="$(results)"
check "night stop: no new task after the current one" "$( has "$r" '^N8\|skipped\|.*stopped by the user'; echo $?)" "$r"
plan <<'EOF'
## N9 Costs 1.25
- Branch: feat/n9
## N10 Over the cap
- Branch: feat/n10
EOF
SDLC_NIGHT_TOTAL_USD=1 night run; r="$(results)"
check "no new task once the night's cost reaches SDLC_NIGHT_TOTAL_USD" "$( has "$r" '^N10\|skipped\|.*estimated cost reached \$1'; echo $?)" "$r"

# ── start: in the background, outliving the command that started it ──
plan <<'EOF'
## N11 In the background
- Branch: feat/n11
EOF
night start
check "start launches the run in the background" "$( [ "$ec" = 0 ] && has "$out" '^(started \(pid|the run already finished)'; echo $?)" "$out"
i=0; while [ -d ai-sdlc/.state/night/lock ] && [ "$i" -lt 30 ]; do sleep 1; i=$((i + 1)); done
r="$(results)"; check "the background run finishes its task and unlocks" "$( [ ! -d ai-sdlc/.state/night/lock ] && has "$r" '^N11\|no-change\|'; echo $?)" "$r$(cat ai-sdlc/.state/night/night.out)"

# ── Gemini CLI night mode (SDLC_NIGHT_CLI=gemini): spawns `gemini -p --output-format json --approval-mode auto_edit` ──
cat > "$T/bin/gemini" <<'EOF'
#!/usr/bin/env bash
t="${SDLC_NIGHT_TASK:-none}"
printf '%s\n' "$@" > "$FAKE/$t.gargs"; env > "$FAKE/$t.genv"
[ -f "$FAKE/$t.sh" ] && bash "$FAKE/$t.sh" > /dev/null
printf '{"session_id":"g-%s","response":"finished\\nSDLC_RESULT: DONE feat/n12-gem def","stats":{"models":{"gemini-pro":{"api":{"totalRequests":4}}}}}\n' "$t"
EOF
chmod +x "$T/bin/gemini"
echo 'echo "## Gemini night" >> docs/readme.md' > "$FAKE/N12.sh"
plan <<'EOF'
## N12 Gemini night task
- Branch: feat/n12-gem
EOF
SDLC_NIGHT_CLI=gemini night run
r="$(results)"; ga="$(cat "$FAKE/N12.gargs")"; rep="$(cat ai-sdlc/night/report.md)"
check "SDLC_NIGHT_CLI=gemini runs gemini -p with auto_edit and marks ready work done" \
  "$( [ "$ec" = 0 ] && has "$r" '^N12\|done\|feat/n12-gem\|.*\|4\|' && has "$ga" '^--approval-mode$' && has "$ga" '^auto_edit$' && has "$rep" 'gemini --resume g-N12'; echo $?)" "$r
$ga
$rep"

# ── Per-task model / CLI / budget / turns / memory routing + OOM exit 137 containment (0.35.0) ──
plan_raw() { mkdir -p ai-sdlc/night; cat > ai-sdlc/night/plan.md; }
plan_raw <<'EOF'
## N13 Bad override
- Branch: feat/n13-bad
- Budget: notanumber
- Memory: 0
EOF
night approve
check "approve rejects invalid per-task Budget and Memory overrides" "$( [ "$ec" = 1 ] && has "$out" 'invalid Budget' && has "$out" 'invalid Memory'; echo $?)" "$out"

echo 'echo "## Opus task" >> docs/readme.md' > "$FAKE/N14.sh"
echo 'echo "## Gemini mixed task" >> docs/readme.md' > "$FAKE/N15.sh"
cat > "$FAKE/N16.sh" <<'EOF'
echo "partial" >> docs/readme.md
exit 137
EOF
echo 'echo "## After OOM" >> docs/readme.md' > "$FAKE/N17.sh"
plan <<'EOF'
## N14 Per-task Claude Opus with tighter budget and turns
- Branch: feat/n14-opus
- CLI: claude
- Model: opus
- Budget: $2.50
- Turns: 45
- Minutes: 20

## N15 Mixed plan Gemini Flash task
- Branch: feat/n15-gem
- CLI: gemini
- Model: gemini-2.5-flash

## N16 OOM killed under memcap
- Branch: feat/n16-oom
- Memory: 512M

## N17 Continues cleanly after OOM
- Branch: feat/n17-after
EOF
# Fake claude exits 137 when N16.sh exits 137 (simulating cgroup/Job Object OOM kill)
cat > "$T/bin/claude" <<'EOF'
#!/usr/bin/env bash
t="${SDLC_NIGHT_TASK:-none}"
printf '%s\n' "$@" > "$FAKE/$t.args"; env > "$FAKE/$t.env"
if [ -f "$FAKE/$t.sh" ]; then bash "$FAKE/$t.sh" > /dev/null; src=$?; [ "$src" = 137 ] && exit 137; fi
if [ -f "$FAKE/$t.json" ]; then cat "$FAKE/$t.json"
else printf '{"type":"result","subtype":"success","is_error":false,"num_turns":5,"total_cost_usd":0.50,"session_id":"s-%s","terminal_reason":"completed","permission_denials":[],"result":"done\\nSDLC_RESULT: DONE feat/x abc"}\n' "$t"; fi
EOF
chmod +x "$T/bin/claude"
SDLC_MEMCAP_BACKEND=advisory night run
r="$(results)"; rep="$(cat ai-sdlc/night/report.md)"
a14="$(cat "$FAKE/N14.args")"; ga15="$(cat "$FAKE/N15.gargs")"; e16="$(cat "$FAKE/N16.env")"
check "per-task Model/Budget/Turns pass through to claude -p" "$( has "$a14" '^--model$' && has "$a14" '^opus$' && has "$a14" '^--max-budget-usd$' && has "$a14" '^2\.50$' && has "$a14" '^--max-turns$' && has "$a14" '^45$'; echo $?)" "$a14"
check "per-task CLI=gemini + Model passes through in a mixed night plan" "$( has "$r" '^N15\|done\|feat/n15-gem\|' && has "$ga15" '^--model$' && has "$ga15" '^gemini-2\.5-flash$' && has "$rep" 'gemini --resume g-N15'; echo $?)" "$r
$ga15
$rep"
check "per-task Memory exports SDLC_MEMCAP_MB via memcap.sh" "$( has "$e16" '^SDLC_MEMCAP_MB=512$'; echo $?)" "$e16"
check "exit 137 under Memory cap records stopped (oom-exceeded) with WIP commit and continues night" "$( has "$r" '^N16\|stopped\|feat/n16-oom\|.*oom-exceeded: killed at 512 MB.*WIP commit' && has "$r" '^N17\|done\|feat/n17-after\|'; echo $?)" "$r"
check "report records per-task runner/model and OOM in Needs you" "$( has "$rep" '\*\*N16\*\* stopped: oom-exceeded' && has "$rep" 'Runner: `claude` · model `opus`' && has "$rep" 'Runner: `gemini` · model `gemini-2\.5-flash`'; echo $?)" "$rep"

# sdlc memcap: check, WSL2 OOMPolicy=stop warning, strict advisory refusal, linux-cgroup-v2 args, and Windows helper selftest
printf 'Linux version 6.6.0-microsoft-standard-WSL2\n' > "$T/proc_version"
out="$(SDLC_MEMCAP_BACKEND=advisory SDLC_PROC_VERSION_FILE="$T/proc_version" SDLC_WSL_OOM_POLICY=stop bash "$SDLC" memcap check 2>&1)"; ec=$?
check "sdlc memcap check warns on WSL2 init.scope OOMPolicy=stop" "$( [ "$ec" = 0 ] && has "$out" 'WARN WSL2 init\.scope has OOMPolicy=stop'; echo $?)" "$out"
out="$(SDLC_MEMCAP_BACKEND=advisory bash "$SDLC" memcap 256 --strict -- true 2>&1)"; ec=$?
check "sdlc memcap --strict exits 3 when no OS hard cap is available" "$( [ "$ec" = 3 ] && has "$out" 'strict mode refused'; echo $?)" "$out"
cat > "$T/bin/systemd-run" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$FAKE/systemd.args"
exit 0
EOF
chmod +x "$T/bin/systemd-run"
out="$(SDLC_MEMCAP_BACKEND=linux-cgroup-v2 bash "$SDLC" memcap 1024 -- echo hi 2>&1)"; ec=$?
sa="$(cat "$FAKE/systemd.args" 2>/dev/null || true)"
check "sdlc memcap linux-cgroup-v2 configures MemoryHigh=870M, MemoryMax=1024M, MemorySwapMax=0, OOMPolicy=kill" \
  "$( [ "$ec" = 0 ] && has "$sa" '^MemoryHigh=870M$' && has "$sa" '^MemoryMax=1024M$' && has "$sa" '^MemorySwapMax=0$' && has "$sa" '^OOMPolicy=kill$'; echo $?)" "$sa"
out="$(python3 "$CORE/tools/run_capped_win.py" --selftest 2>&1)"; ec=$?
check "tools/run_capped_win.py --selftest succeeds cleanly" "$( [ "$ec" = 0 ] && has "$out" 'run_capped_win ok .* oom_exit=137'; echo $?)" "$out"

# ── Night audit log & SDLC_CHECKPOINTS surfaced in morning report (0.38.0) ──
cat >> ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_CHECKPOINTS='
VERIFY,HANDOFF|^n18\.txt$|vhir SIFT smoke test|ai-sdlc/checkpoints/vhir-smoke.md
'
EOF
cat > ai-sdlc/night/plan.md <<'EOF'
# Night plan

## N18 Checkpoint and audit trail task
- Branch: feat/n18-checkpoint
- Level: LIGHT
- Goal: touch a checkpoint-covered file during night run
EOF
cat > "$FAKE/N18.sh" <<'EOF'
echo hi > n18.txt
[ -n "${SDLC_NIGHT_AUDIT_LOG:-}" ] && printf '{"tool":"Bash","target":"pytest"}\n' >> "$SDLC_NIGHT_AUDIT_LOG"
EOF
night approve
night run
rep="$(cat ai-sdlc/night/report.md)"
e18="$(cat "$FAKE/N18.env")"
check "night exports SDLC_NIGHT_AUDIT_LOG and links audit.jsonl in report.md" "$( has "$e18" '^SDLC_NIGHT_AUDIT_LOG=.*audit\.jsonl$' && has "$rep" 'audit: `.*audit\.jsonl`'; echo $?)" "$rep"
check "night surfaces triggered SDLC_CHECKPOINTS under Needs you in report.md" "$( has "$rep" '\*\*N18\*\* external checkpoint: vhir SIFT smoke test \(`ai-sdlc/checkpoints/vhir-smoke\.md`\)' && has "$rep" 'External checkpoint\(s\) before merge:'; echo $?)" "$rep"

exit $rc
