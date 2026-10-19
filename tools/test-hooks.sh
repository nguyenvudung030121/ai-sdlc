#!/usr/bin/env bash
# Deterministic checks for the guard hooks, on a throw-away repo (no Claude, no network). Run before committing a change to hooks/.
#   Feeds PreToolUse JSON to guard-bash.sh / guard-edit.sh and checks the decision: deny · ask · allow.
set -uo pipefail
CORE="$(cd "$(dirname "$0")/.." && pwd)"; H="$CORE/hooks/scripts"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
rc=0

cd "$T" && git init -q -b dev . && git config user.email t@t && git config user.name t
mkdir -p ai-sdlc/.state backend config src db/migrations
cat > ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_BASE_BRANCH=dev
SDLC_PROTECTED_BRANCHES="dev main"
SDLC_BRANCH_PREFIX=feat/
SDLC_APPS=app
APP_app_DIR=.
APP_app_SRC_RE='\.js$'
SDLC_IMMUTABLE_GLOBS="db/migrations/*.sql"
EOF
printf '.state/\n' > ai-sdlc/.gitignore
printf '.env\nbackend/.env\nconfig/prod.env\n' > .gitignore
echo "API_SECRET=x" > .env; echo "API_SECRET=" > .env.example; echo "DB_URL=x" > backend/.env; echo "K=x" > config/prod.env
echo "BASELINE_TEST_FAILED_app=0" > ai-sdlc/baseline.env
echo "export const a = 1" > src/a.js
echo "CREATE TABLE t (id int);" > db/migrations/001.sql
git add -A && git commit -qm base && git checkout -qb feat/x

json() { # <tool> <input key> <value> <agent_type or ""> → hook input
  python3 - "$@" "$T" <<'PY'
import json, sys
tool, key, val, agent, cwd = sys.argv[1:6]
d = {"cwd": cwd, "hook_event_name": "PreToolUse", "tool_name": tool, "tool_input": {key: val}}
if agent:
    d["agent_type"] = agent
print(json.dumps(d))
PY
}
decision() { # <hook script> <json> → deny | ask | allow
  local out; out="$(printf '%s' "$2" | bash "$H/$1" 2>/dev/null)"
  [ -z "$out" ] && { echo allow; return; }
  printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["permissionDecision"])'
}
bash_is() { # <want> <command> [agent_type]
  local got; got="$(decision guard-bash.sh "$(json Bash command "$2" "${3:-}")")"
  if [ "$got" = "$1" ]; then echo "PASS  bash $1  $2${3:+  (agent $3)}"; else echo "FAIL  bash want $1, got $got:  $2${3:+  (agent $3)}"; rc=1; fi
}
edit_is() { # <want> <repo-relative path>
  local got; got="$(decision guard-edit.sh "$(json Write file_path "$T/$2" "")")"
  if [ "$got" = "$1" ]; then echo "PASS  edit $1  $2"; else echo "FAIL  edit want $1, got $got:  $2"; rc=1; fi
}

# gate bypass
bash_is deny  "git commit --no-verify -m x"
bash_is deny  "git commit -n -m x"
bash_is deny  "git -C . commit -anm x"
bash_is deny  "SKIP_SDLC_GATE=1 git commit -m x"
bash_is deny  "git -c core.hooksPath=/dev/null commit -m x"
bash_is allow "git commit -am 'wire the form'"
bash_is allow "git log --oneline -n 5"

# workflow state and baseline: only the sdlc tools write them
bash_is deny  "echo BASELINE_TEST_FAILED_app=99 >> ai-sdlc/baseline.env"
bash_is deny  "sed -i 's/=0/=9/' ai-sdlc/baseline.env"
bash_is deny  "cat /tmp/x > ai-sdlc/baseline.env"
bash_is deny  "echo 'feat/x|slow|1' > ai-sdlc/.state/e2e-waiver"
bash_is deny  "touch ai-sdlc/.state/rules-read.feat_x"
bash_is deny  "printf ok | tee ai-sdlc/.state/reviewed-tree"
bash_is deny  "cd ai-sdlc && echo x > .state/reviewed-tree"
bash_is deny  "python3 -c \"open('ai-sdlc/.state/last-e2e','a').write('app|PASS')\""
bash_is allow "cat ai-sdlc/baseline.env"
bash_is allow "cat ai-sdlc/.state/last-gate 2>/dev/null"
bash_is allow "bash ai-sdlc/bin/sdlc gate --full --quiet 2>&1 | tail -20"
bash_is allow "bash ai-sdlc/bin/sdlc gate --full --update-baseline"

# review verdict: only the gatekeeper records it
bash_is deny  "bash ai-sdlc/bin/sdlc review mark PASS"
bash_is allow "bash ai-sdlc/bin/sdlc review mark PASS" "ai-sdlc:gatekeeper"
bash_is deny  "bash ai-sdlc/bin/sdlc review mark PASS" "ai-sdlc:dev"
bash_is allow "bash ai-sdlc/bin/sdlc review status"

# secrets: names only, never contents
bash_is deny  "cat .env"
bash_is deny  "grep API .env"
bash_is deny  "cd backend && cat .env"
bash_is deny  "cat backend/.env"
bash_is deny  "python3 -c \"print(open('.env').read())\""
bash_is deny  "node -e \"console.log(require('fs').readFileSync('.env','utf8'))\""
bash_is deny  "cp .env /tmp/e && cat /tmp/e"
bash_is deny  "echo \"\$(cat .env)\""
bash_is deny  "ls .env | xargs cat"
bash_is deny  "source .env"
bash_is deny  "git diff .env"
bash_is deny  "ls; cd backend; cat .env.local"
bash_is deny  "cat config/prod.env"
bash_is allow "ls -la .env"
bash_is allow "test -f .env && echo present"
bash_is allow "cat .env.example"
bash_is allow "git check-ignore -q .env"
bash_is allow "git commit -m 'chore: ignore .env files'"
bash_is allow "node -e \"console.log(process.env.HOME)\""
bash_is allow "node -e \"console.log(Object.keys(process.env))\""

# unchanged rules still hold
bash_is deny  "git push --force origin feat/x"
bash_is ask   "npm install lodash"
bash_is allow "npm install"
bash_is allow "bash ai-sdlc/bin/sdlc testdb create backend"

# the user's decisions are one click in the permission prompt (ask), not a command they must type
bash_is ask   "bash ai-sdlc/bin/sdlc e2e waive \"backend down, UI-only change\""
# review: the agent may record a self-review (the tool checks it is allowed); it may not move the thresholds or mark a gatekeeper verdict
bash_is allow "bash ai-sdlc/bin/sdlc review self \"ACs done, boundary tested\""
bash_is deny  "SDLC_SELF_REVIEW_MAX_LINES=9999 bash ai-sdlc/bin/sdlc review self \"x\""
bash_is deny  "SDLC_REVIEW_RISK_RE=none bash ai-sdlc/bin/sdlc review tier"
bash_is ask   "bash ai-sdlc/bin/sdlc testdb refresh backend"
bash_is ask   "bash ai-sdlc/bin/sdlc rules confirm all"
bash_is ask   "bash ai-sdlc/bin/sdlc specs confirm orders"
bash_is ask   "bash ai-sdlc/bin/sdlc gate --full --all-tests --reset-baseline"
bash_is ask   "git reset --hard HEAD~1"
bash_is ask   "git clean -fd"
bash_is ask   "npx prisma migrate reset --force"
bash_is ask   "psql -c 'DROP TABLE orders'"
# an ask never hides a deny in the same command line
bash_is deny  "bash ai-sdlc/bin/sdlc e2e waive x && git push --force origin feat/x"
bash_is deny  "npm install lodash && cat .env"
bash_is deny  "sed -i 's/status: draft/status: confirmed/' ai-sdlc/rules/app/conventions.md"
# non-interactive runs (evals, CI, scheduled agents): nobody can answer, so asks become denies
got="$(SDLC_ASK_MODE=deny decision guard-bash.sh "$(json Bash command "bash ai-sdlc/bin/sdlc e2e waive x" "")")"
if [ "$got" = deny ]; then echo "PASS  SDLC_ASK_MODE=deny turns an ask into a deny"; else echo "FAIL  SDLC_ASK_MODE=deny gave $got"; rc=1; fi

# file tools
edit_is deny  "ai-sdlc/.state/e2e-waiver"
edit_is deny  "ai-sdlc/.state/reviewed-tree"
edit_is deny  "ai-sdlc/baseline.env"
edit_is deny  ".env"
edit_is allow ".env.example"
edit_is allow "src/b.js"

# dependencies: a redirection is not a package name
bash_is allow "npm install 2>&1 | tail -5"
bash_is ask   "npm install lodash 2>&1 | tail -5"
bash_is ask   "npm i -D vitest > /tmp/npm.log"

# shell writes follow the Edit/Write path rules: immutable files
bash_is deny  "cat >> db/migrations/001.sql <<'EOF'
ALTER TABLE t ADD c int;
EOF"
bash_is allow "cat > db/migrations/002.sql <<'EOF'
ALTER TABLE t ADD c int;
EOF"
edit_is deny  "db/migrations/001.sql"
bash_is allow "node -e \"console.log(1 > 0)\""
bash_is allow "cat > /tmp/notes.txt <<'EOF'
a > b and c >> d inside a heredoc are text
EOF"

# ... rules read before code is written (any tool)
mkdir -p ai-sdlc/rules && printf -- '---\nstatus: draft\n---\n# rules\n' > ai-sdlc/rules/index.md
bash_is deny  "cat > src/c.js <<'EOF'
export const c = 1;
EOF"
bash_is deny  "sed -i 's/1/2/' src/a.js"
bash_is deny  "printf 'x' | tee src/c.js"
edit_is deny  "src/c.js"
bash_is allow "bash ai-sdlc/bin/sdlc rules src/c.js && printf 'export const c = 1;' > src/c.js"
touch ai-sdlc/.state/rules-read.feat_x
bash_is allow "sed -i 's/1/2/' src/a.js"
bash_is allow "cat > src/c.js <<'EOF'
export const c = 1;
EOF"

# ... no code written on a protected branch
git checkout -q dev && touch ai-sdlc/.state/rules-read.dev
bash_is deny  "echo 'export const d = 1;' > src/d.js"
bash_is deny  "cp src/a.js src/e.js"
bash_is deny  "touch src/f.js"
edit_is deny  "src/d.js"
bash_is allow "echo '- note' >> NOTES.md"
bash_is allow "git checkout -b feat/y && echo 'export const d = 1;' > src/d.js"
bash_is allow "ls > /tmp/listing.txt"
git checkout -q feat/x

# SubagentStop: the gatekeeper's verdict is recorded even if it forgot `review mark`
stop_json() { python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "hook_event_name": "SubagentStop", "agent_type": sys.argv[2], "last_assistant_message": sys.argv[3]}))' "$T" "$1" "$2"; }
stop_json "ai-sdlc:dev" "VERDICT: PASS" | bash "$H/review-verdict.sh"
st="$(bash "$CORE/bin/sdlc" review status 2>&1)"
case "$st" in *"no previous review"*) echo "PASS  verdict hook ignores other agents" ;; *) echo "FAIL  verdict hook recorded a non-gatekeeper verdict: $st"; rc=1 ;; esac
stop_json "ai-sdlc:gatekeeper" "Findings: none
VERDICT: BLOCK" | bash "$H/review-verdict.sh"
st="$(bash "$CORE/bin/sdlc" review status 2>&1)"
case "$st" in *"unchanged since the last review (BLOCK)"*) echo "PASS  verdict hook records the gatekeeper's BLOCK" ;; *) echo "FAIL  verdict hook did not record: $st"; rc=1 ;; esac

# load tests: k6 only against allowed hosts, never k6 cloud
bash_is deny  "k6 run -e BASE_URL=https://api.example.com ai-sdlc/perf/orders/list.js"
bash_is deny  "k6 cloud ai-sdlc/perf/orders/list.js"
bash_is allow "k6 run -e BASE_URL=http://localhost:3001/api ai-sdlc/perf/orders/list.js"
bash_is allow "k6 run -e BASE_URL=http://[::1]:3001 ai-sdlc/perf/orders/list.js"
bash_is allow "bash ai-sdlc/bin/sdlc perf run orders list --label baseline"

exit $rc
