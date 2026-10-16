#!/usr/bin/env bash
# Deterministic checks for the guard hooks, on a throw-away repo (no Claude, no network). Run before committing a change to hooks/.
#   Feeds PreToolUse JSON to guard-bash.sh / guard-edit.sh and checks the decision: deny · ask · allow.
set -uo pipefail
CORE="$(cd "$(dirname "$0")/.." && pwd)"; H="$CORE/hooks/scripts"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
rc=0

cd "$T" && git init -q -b dev . && git config user.email t@t && git config user.name t
mkdir -p ai-sdlc/.state backend config src
cat > ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_BASE_BRANCH=dev
SDLC_PROTECTED_BRANCHES="dev main"
SDLC_BRANCH_PREFIX=feat/
SDLC_APPS=app
APP_app_DIR=.
APP_app_SRC_RE='\.js$'
EOF
printf '.state/\n' > ai-sdlc/.gitignore
printf '.env\nbackend/.env\nconfig/prod.env\n' > .gitignore
echo "API_SECRET=x" > .env; echo "API_SECRET=" > .env.example; echo "DB_URL=x" > backend/.env; echo "K=x" > config/prod.env
echo "BASELINE_TEST_FAILED_app=0" > ai-sdlc/baseline.env
echo "export const a = 1" > src/a.js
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
bash_is deny  "bash ai-sdlc/bin/sdlc e2e waive slow"
bash_is ask   "npm install lodash"
bash_is allow "npm install"

# file tools
edit_is deny  "ai-sdlc/.state/e2e-waiver"
edit_is deny  "ai-sdlc/.state/reviewed-tree"
edit_is deny  "ai-sdlc/baseline.env"
edit_is deny  ".env"
edit_is allow ".env.example"
edit_is allow "src/b.js"

exit $rc
