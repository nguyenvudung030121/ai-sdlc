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
bash_is allow "bash ai-sdlc/bin/sdlc baseline init"
bash_is allow "bash ai-sdlc/bin/sdlc baseline show"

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

# a separator inside quotes is text ("a|b" in a grep pattern); a heredoc body is text unless something that runs code reads it
bash_is allow "grep -nE \"ERROR|PrismaClient|does not exist\" ai-sdlc/.state/last-gate | tail -8"
bash_is deny  "grep -nE \"a|b\" ai-sdlc/.state/last-gate > ai-sdlc/.state/reviewed-tree"
bash_is deny  "echo \"x|y\" > ai-sdlc/.state/reviewed-tree"
bash_is deny  "grep -E \"KEY|URL\" .env"
bash_is deny  "python3 -c \"import os; print(open('.env').read())\""
bash_is allow "git commit -q -F - <<'EOF'
fix: hooks never read .env or ai-sdlc/.state by hand
EOF"
bash_is allow "gh pr create --title \"guard: bash heredocs\" --body-file - <<'EOF'
- secrets in .env stay out; --no-verify is still denied
EOF"
bash_is deny  "git commit --no-verify -F - <<'EOF'
msg
EOF"
bash_is deny  "python3 - <<'PY'
print(open('.env').read())
PY"
bash_is deny  "cat <<'EOF' | sh
cat .env
EOF"
bash_is deny  "/usr/bin/python3 - <<'PY'
open('ai-sdlc/.state/reviewed-tree', 'w').write('x|PASS')
PY"

# project denies name what must not run (SDLC_DENY_BASH); a line that only shows text runs nothing it names
printf '%s\n' "SDLC_DENY_BASH='*|(deploy\\.sh|npm run deploy)|Deploying is human-only.'" >> ai-sdlc/sdlc.config.sh
bash_is allow "grep -n -i \"OAUTH|PUBLIC_API_URL\" bitbucket-pipelines.yml deploy.sh"
bash_is allow "cat deploy.sh 2>/dev/null | grep -v -i -E \"password|secret\""
bash_is allow "git log --oneline -3 -- deploy.sh"
bash_is deny  "bash deploy.sh staging"
bash_is deny  "./deploy.sh"
bash_is deny  "cat deploy.sh | bash"
bash_is deny  "npm run deploy"

# unchanged rules still hold
bash_is deny  "git push --force origin feat/x"
bash_is ask   "npm install lodash"
bash_is allow "npm install"
bash_is allow "bash ai-sdlc/bin/sdlc testdb create backend"

# the user's decisions are one click in the permission prompt (ask), not a command they must type
bash_is ask   "bash ai-sdlc/bin/sdlc e2e waive \"backend down, UI-only change\""
bash_is ask   "bash ai-sdlc/bin/sdlc e2e known-red \"red on dev since the toolbar change\""
# review: the agent may record a self-review (the tool checks it is allowed); it may not move the thresholds or mark a gatekeeper verdict
bash_is allow "bash ai-sdlc/bin/sdlc review self \"ACs done, boundary tested\""
bash_is deny  "SDLC_SELF_REVIEW_MAX_LINES=9999 bash ai-sdlc/bin/sdlc review self \"x\""
bash_is deny  "SDLC_REVIEW_RISK_RE=none bash ai-sdlc/bin/sdlc review tier"
bash_is deny  "SDLC_SECURITY_RE=off bash ai-sdlc/bin/sdlc checklists-for-diff"
bash_is deny  "SDLC_INFRA_REVIEW=off bash ai-sdlc/bin/sdlc review tier"
bash_is deny  "SDLC_CLOUD_CHECKLISTS=off bash ai-sdlc/bin/sdlc checklists-for-diff"
bash_is ask   "bash ai-sdlc/bin/sdlc testdb refresh backend"
bash_is ask   "bash ai-sdlc/bin/sdlc testdb reset backend"
bash_is ask   "bash ai-sdlc/bin/sdlc rules confirm all"
bash_is ask   "bash ai-sdlc/bin/sdlc specs confirm orders"
bash_is ask   "bash ai-sdlc/bin/sdlc gate --full --all-tests --reset-baseline"
bash_is ask   "bash ai-sdlc/bin/sdlc baseline init --accept"
bash_is ask   "cd ipc_ios && bash ai-sdlc/bin/sdlc baseline init ios --accept"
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

# night run: the user approves the plan in one click; during the night nothing leaves the machine and the run is not the agent's to restart
bash_is ask   "bash ai-sdlc/bin/sdlc night approve"
bash_is allow "bash ai-sdlc/bin/sdlc night start"
bash_is allow "bash ai-sdlc/bin/sdlc log ask \"add left-pad?\" \"wrote the helper by hand\""
bash_is allow "git push -u origin feat/x"
night_is() { # <want> <command> — as the agent of a night run sees it
  local got; got="$(SDLC_NIGHT=1 SDLC_ASK_MODE=deny decision guard-bash.sh "$(json Bash command "$2" "")")"
  if [ "$got" = "$1" ]; then echo "PASS  night $1  $2"; else echo "FAIL  night want $1, got $got:  $2"; rc=1; fi
}
night_is deny  "git push -u origin feat/x"
night_is deny  "git -C . push"
night_is deny  "bash ai-sdlc/bin/sdlc bb create-pr"
night_is deny  "bash ai-sdlc/bin/sdlc night approve"
night_is deny  "bash ai-sdlc/bin/sdlc night start"
night_is allow "git commit -am 'night N1: the form'"
night_is allow "bash ai-sdlc/bin/sdlc log agent \"chose a modal over a page\" \"matches the other forms\""
night_is allow "git log --oneline | grep push"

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
edit_is allow "ai-sdlc/specs/backend-orders.md"   # /ai-sdlc:survey writes specs on whatever branch the project is on
bash_is allow "echo '- note' >> NOTES.md"
bash_is allow "git checkout -b feat/y && echo 'export const d = 1;' > src/d.js"
bash_is allow "ls > /tmp/listing.txt"
git checkout -q feat/x

# SubagentStop: the gatekeeper's verdict is recorded even if it forgot `review mark` (with Provenance Gate enforced)
stop_json() { python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "hook_event_name": "SubagentStop", "agent_type": sys.argv[2], "last_assistant_message": sys.argv[3]}))' "$T" "$1" "$2"; }
stop_json "ai-sdlc:dev" "VERDICT: PASS" | bash "$H/review-verdict.sh"
st="$(bash "$CORE/bin/sdlc" review status 2>&1)"
case "$st" in *"no previous review"*) echo "PASS  verdict hook ignores other agents" ;; *) echo "FAIL  verdict hook recorded a non-gatekeeper verdict: $st"; rc=1 ;; esac
# Provenance Gate: verdict hook refuses to record BLOCK/PASS when review context/diff never ran on this tree
stop_json "ai-sdlc:gatekeeper" "VERDICT: PASS" | bash "$H/review-verdict.sh"
st="$(bash "$CORE/bin/sdlc" review status 2>&1)"
case "$st" in *"no previous review"*) echo "PASS  verdict hook refuses PASS without review context/diff and green gate" ;; *) echo "FAIL  verdict hook bypassed provenance: $st"; rc=1 ;; esac
# Once review context/diff ran, a BLOCK with hallucinated file:line is refused while valid BLOCK is recorded
bash "$CORE/bin/sdlc" diff --stat >/dev/null 2>&1
stop_json "ai-sdlc:gatekeeper" "Findings: 1 must-fix
  must-fix [wrong-behavior] · src/ghost_file.js:99 · hallucinated · fix
VERDICT: BLOCK" | bash "$H/review-verdict.sh"
st="$(bash "$CORE/bin/sdlc" review status 2>&1)"
case "$st" in *"no previous review"*) echo "PASS  verdict hook refuses BLOCK citing nonexistent must-fix file:line" ;; *) echo "FAIL  verdict hook accepted hallucinated BLOCK citation: $st"; rc=1 ;; esac
stop_json "ai-sdlc:gatekeeper" "Findings: 1 must-fix
  must-fix [wrong-behavior] · src/a.js:1 · real bug · fix
VERDICT: BLOCK" | bash "$H/review-verdict.sh"
st="$(bash "$CORE/bin/sdlc" review status 2>&1)"
case "$st" in *"unchanged since the last review (BLOCK)"*) echo "PASS  verdict hook records the gatekeeper's BLOCK with verified file:line" ;; *) echo "FAIL  verdict hook did not record: $st"; rc=1 ;; esac
# a newer Claude Code hands the report back through a tool call and ends with a plain summary: the verdict is read from the transcript
echo "export const b = 2" > src/b.js
bash "$CORE/bin/sdlc" review context >/dev/null 2>&1
GK_T="$(mktemp)"
python3 - "$GK_T" <<'PY'
import json, sys
rows = [{"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "SubagentHandback", "input": {"message": "VERDICT: PASS\nMachine gate: cached"}}]}},
        {"type": "assistant", "message": {"content": [{"type": "text", "text": "The change passes; one note for later."}]}}]
open(sys.argv[1], "w").write("\n".join(json.dumps(r) for r in rows) + "\n")
PY
python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "hook_event_name": "SubagentStop", "agent_type": "ai-sdlc:gatekeeper", "last_assistant_message": "The change passes; one note for later.", "agent_transcript_path": sys.argv[2]}))' "$T" "$GK_T" | bash "$H/review-verdict.sh"
st="$(bash "$CORE/bin/sdlc" review status 2>&1)"
case "$st" in *"unchanged since the last review (PASS)"*) echo "PASS  verdict hook reads a verdict handed back through a tool call" ;; *) echo "FAIL  verdict hook missed the handed-back verdict: $st"; rc=1 ;; esac
rm -f src/b.js "$GK_T"

# load tests: k6 only against allowed hosts, never k6 cloud
bash_is deny  "k6 run -e BASE_URL=https://api.example.com ai-sdlc/perf/orders/list.js"
bash_is deny  "k6 cloud ai-sdlc/perf/orders/list.js"
bash_is allow "k6 run -e BASE_URL=http://localhost:3001/api ai-sdlc/perf/orders/list.js"
bash_is allow "k6 run -e BASE_URL=http://[::1]:3001 ai-sdlc/perf/orders/list.js"
bash_is allow "bash ai-sdlc/bin/sdlc perf run orders list --label baseline"

# ── a session opened above several repos (an Android and an iOS repo side by side; the folder itself is no repo) ──
P="$(mktemp -d)"; trap 'rm -rf "$T" "$P"' EXIT
mkproj() { # <dir> <branch it stays on> <extra config lines> — its own repo and ai-sdlc project, base branch main (protected)
  mkdir -p "$P/$1/ai-sdlc/.state" "$P/$1/src" "$P/$1/db/001"
  cat > "$P/$1/ai-sdlc/sdlc.config.sh" <<EOF
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_BRANCH_PREFIX=feature/
SDLC_E2E=off
SDLC_APPS=app
APP_app_DIR=.
APP_app_SRC_RE='\.(kt|swift)\$'
$3
EOF
  ( cd "$P/$1" && git init -q -b main . && git config user.email t@t && git config user.name t
    printf 'ai-sdlc/\n' > .git/info/exclude
    echo "class A" > src/A.kt; echo "CREATE TABLE t (id int);" > db/001/migration.sql
    git add -A && git commit -qm base && { [ "$2" = main ] || git checkout -qb "$2"; } )
}
mkproj android main "PRISMA_MIGRATIONS=db
APP_app_LINT='echo LINTED {files}; false'"
mkproj ios feature/x ""
pjson() { # <cwd> <event> <tool> <key> <value> → hook input from that folder
  python3 -c 'import json,sys; c,e,t,k,v=sys.argv[1:6]; print(json.dumps({"cwd": c, "hook_event_name": e, "tool_name": t, "tool_input": {k: v}}))' "$@"
}
ev() { python3 -c 'import json,sys; d={"cwd": sys.argv[1], "hook_event_name": sys.argv[2]}; d.update(json.loads(sys.argv[3])); print(json.dumps(d))' "$@"; }
at_is() { # <want> <cwd> <hook> <tool> <key> <value> <label>
  local got; got="$(decision "$3" "$(pjson "$2" PreToolUse "$4" "$5" "$6")")"
  if [ "$got" = "$1" ]; then echo "PASS  $7"; else echo "FAIL  $7 (want $1, got $got)"; rc=1; fi
}
has() { # <label> <output> <pattern…> — every pattern is in the output
  local l="$1" o="$2"; shift 2
  for p in "$@"; do printf '%s' "$o" | grep -qF -- "$p" || { echo "FAIL  $l (no '$p' in: $o)"; rc=1; return; }; done
  echo "PASS  $l"
}
at_is deny  "$P"         guard-edit.sh Write file_path "$P/android/src/B.kt"  "parent folder: an edit in a repo on its protected branch is denied"
at_is allow "$P"         guard-edit.sh Write file_path "$P/ios/src/B.swift"   "parent folder: an edit in a repo on a feature branch is allowed"
at_is deny  "$P/ios"     guard-edit.sh Write file_path "$P/android/src/B.kt"  "inside one repo, an edit in the other follows the other's rules"
at_is allow "$P/android" guard-edit.sh Write file_path "$P/ios/db/001/migration.sql" "an edit is judged by its own repo's config only"
at_is deny  "$P"         guard-bash.sh Bash command "echo 'class B' > android/src/B.kt" "parent folder: a shell write into a repo on its protected branch is denied"
at_is allow "$P"         guard-bash.sh Bash command "echo 'class B' > ios/src/B.swift"  "parent folder: a shell write into a repo on a feature branch is allowed"
at_is deny  "$P/ios"     guard-bash.sh Bash command "echo x >> ../android/db/001/migration.sql" "a ../ write is judged by the repo it reaches"
at_is allow "$P/android" guard-bash.sh Bash command "echo x >> ../ios/db/001/migration.sql" "one repo's config does not leak into another's checks (PRISMA_MIGRATIONS)"
at_is deny  "$P"         guard-bash.sh Bash command "echo x > ios/ai-sdlc/.state/reviewed-tree" "parent folder: a repo's workflow state stays the sdlc tools'"
out="$(pjson "$P" PreToolUse Write file_path "$P/android/src/B.kt" | bash "$H/guard-edit.sh")"
has "parent folder: the deny names the repo and how to reach it" "$out" "android: On protected branch 'main'" "cd android && git checkout -b feature/<slug>"
out="$(pjson "$P" PostToolUse Write file_path "$P/android/src/A.kt" | bash "$H/post-edit-lint.sh")"
has "parent folder: an edited file is linted by its own repo's linter" "$out" "lint errors in src/A.kt" "LINTED src/A.kt"
out="$(ev "$P" SessionStart '{"source": "startup"}' | bash "$H/session-start.sh")"
has "parent folder: SessionStart names each repo and its branch" "$out" "holds 2 ai-sdlc projects" "android (branch main, protected" "ios (branch feature/x)" "cd <project> && bash ai-sdlc/bin/sdlc"
# a file a shell command writes (python, sed -i, a formatter) is linted after that command, by its repo's linter; an Edit-linted file is not reported twice
ev "$P/android" SessionStart '{"source": "startup", "session_id": "s-lint"}' | bash "$H/session-start.sh" >/dev/null
out="$(pjson "$P/android" PostToolUse Bash command "ls" | bash "$H/post-bash-lint.sh")"
if [ -z "$out" ]; then echo "PASS  a command that wrote nothing is not linted"; else echo "FAIL  the Bash lint hook spoke for a command that wrote nothing: $out"; rc=1; fi
sleep 1; echo "class D" > "$P/android/src/D.kt"; echo "notes" > "$P/android/NOTES.txt"
out="$(pjson "$P/android" PostToolUse Bash command "python3 gen.py" | bash "$H/post-bash-lint.sh")"
has "a source file a shell command wrote is linted after that command" "$out" "lint errors in what this command wrote" "LINTED src/D.kt"
case "$out" in *NOTES.txt*) echo "FAIL  the Bash lint hook linted a file outside SRC_RE"; rc=1 ;; *) echo "PASS  only source files go to the linter" ;; esac
out="$(pjson "$P/android" PostToolUse Bash command "python3 gen.py" | bash "$H/post-bash-lint.sh")"
if [ -z "$out" ]; then echo "PASS  a file is linted once, not after every later command"; else echo "FAIL  the Bash lint hook re-linted an unchanged file: $out"; rc=1; fi
sleep 1; echo "class E" > "$P/android/src/E.kt"
pjson "$P" PostToolUse Write file_path "$P/android/src/E.kt" | bash "$H/post-edit-lint.sh" >/dev/null
out="$(pjson "$P/android" PostToolUse Bash command "ls" | bash "$H/post-bash-lint.sh")"
if [ -z "$out" ]; then echo "PASS  a file the Edit hook linted is not linted again by the Bash hook"; else echo "FAIL  the Bash lint hook re-linted an edited file: $out"; rc=1; fi
sleep 1; echo "class F" > "$P/android/src/F.kt"
out="$(pjson "$P" PostToolUse Bash command "cd android && sed -i '' s/a/b/ src/F.kt" | bash "$H/post-bash-lint.sh")"
has "parent folder: a repo's shell-written files are linted by its own linter, named by the repo" "$out" "android: lint errors in what this command wrote" "LINTED src/F.kt"
rm -f "$P/android/src/D.kt" "$P/android/src/E.kt" "$P/android/src/F.kt" "$P/android/NOTES.txt"
mkdir -p "$P/empty"
out="$(ev "$P/empty" SessionStart '{"source": "startup"}' | bash "$H/session-start.sh")"
if [ -z "$out" ]; then echo "PASS  a folder with no project below stays silent"; else echo "FAIL  a folder with no project below said: $out"; rc=1; fi
echo "class B" > "$P/ios/src/B.swift"
out="$(ev "$P/ios" Stop '{"stop_hook_active": false}' | bash "$H/stop-gate.sh")"
has "inside a repo: Stop asks for the review, commands as before" "$out" '"decision": "block"' "run  bash ai-sdlc/bin/sdlc review tier"
rm -f "$P/ios/ai-sdlc/.state/stop-nag-review"
out="$(ev "$P" Stop '{"stop_hook_active": false}' | bash "$H/stop-gate.sh")"
has "parent folder: Stop checks each repo and names the one with unfinished work" "$out" '"decision": "block"' "ios: source files changed" "cd ios && bash ai-sdlc/bin/sdlc review tier" "with the project folder ios"
# a conversation that changed no code is not asked to finish what it found (a question about something else)
rm -f "$P"/ios/ai-sdlc/.state/stop-nag*
ev "$P/ios" SessionStart '{"source": "startup", "session_id": "s-ask"}' | bash "$H/session-start.sh" >/dev/null
out="$(ev "$P/ios" Stop '{"stop_hook_active": false, "session_id": "s-ask"}' | bash "$H/stop-gate.sh")"
if [ -z "$out" ]; then echo "PASS  Stop stays quiet for a conversation that changed no code"; else echo "FAIL  Stop nagged a conversation that changed nothing: $out"; rc=1; fi
ev "$P/ios" SessionStart '{"source": "compact", "session_id": "s-ask"}' | bash "$H/session-start.sh" >/dev/null
sleep 1; echo "class C" >> "$P/ios/src/B.swift"
out="$(ev "$P/ios" Stop '{"stop_hook_active": false, "session_id": "s-ask"}' | bash "$H/stop-gate.sh")"
has "once it changes code, the same conversation is asked for the review (a compaction keeps its start)" "$out" '"decision": "block"' "source files changed"
rm -f "$P"/ios/ai-sdlc/.state/stop-nag*
out="$(ev "$P" Stop '{"stop_hook_active": false, "session_id": "s-unknown"}' | bash "$H/stop-gate.sh")"
has "a conversation with no start mark is judged as before" "$out" '"decision": "block"' "ios: source files changed"
ev "$P" PreCompact '{}' | bash "$H/pre-compact.sh"
if [ -f "$P/android/ai-sdlc/.state/precompact.md" ] && grep -q 'B.swift' "$P/ios/ai-sdlc/.state/precompact.md"; then echo "PASS  parent folder: PreCompact snapshots each repo"
else echo "FAIL  parent folder: PreCompact did not snapshot each repo"; rc=1; fi
out="$(ev "$P" SessionStart '{"source": "compact"}' | bash "$H/session-start.sh")"
has "parent folder: after compaction each repo's snapshot is shown" "$out" "Snapshots taken just before" "ios:" "B.swift"
( cd "$P/ios" && bash "$CORE/bin/sdlc" diff --stat >/dev/null 2>&1 )
ev "$P" SubagentStop '{"agent_type": "ai-sdlc:gatekeeper", "last_assistant_message": "VERDICT: BLOCK"}' | bash "$H/review-verdict.sh"
has "parent folder: a verdict naming no project is not guessed" "$(cd "$P/ios" && bash "$CORE/bin/sdlc" review status 2>&1)" "no previous review"
ev "$P" SubagentStop '{"agent_type": "ai-sdlc:gatekeeper", "last_assistant_message": "VERDICT: BLOCK\n**Project:** `ios`"}' | bash "$H/review-verdict.sh"
has "parent folder: the verdict is recorded for the project the gatekeeper names" "$(cd "$P/ios" && bash "$CORE/bin/sdlc" review status 2>&1)" "unchanged since the last review (BLOCK)"

# trace tags are off by default; when the project asks for them, SessionStart says so
out="$(ev "$T" SessionStart '{"source": "startup"}' | bash "$H/session-start.sh")"
case "$out" in *"trace tag"*) echo "FAIL  SessionStart mentions trace tags while they are off"; rc=1 ;; *) echo "PASS  no trace-tag line while SDLC_TRACE_TAG is off" ;; esac
out="$(ev "$T" SessionStart '{"source": "startup"}' | SDLC_TRACE_TAG=fail bash "$H/session-start.sh")"
has "SessionStart names the trace tag when the project asks for it" "$out" "carry the trace tag @<branch name without feat/>" "SDLC_TRACE_TAG=fail"

# a finished task in a long conversation: Stop leaves the user a /clear note (systemMessage: no model turn), once per conversation and commit
C="$(mktemp -d)"; trap 'rm -rf "$T" "$P" "$C"' EXIT
( cd "$C" && git init -q -b main . && git config user.email t@t && git config user.name t && mkdir -p ai-sdlc src
  printf 'ai-sdlc/\n' > .git/info/exclude
  printf '%s\n' 'SDLC_BASE_BRANCH=main' 'SDLC_PROTECTED_BRANCHES="main"' 'SDLC_BRANCH_PREFIX=feat/' 'SDLC_E2E=off' 'SDLC_APPS=app' 'APP_app_DIR=.' "APP_app_SRC_RE='\\.js\$'" > ai-sdlc/sdlc.config.sh
  echo "export const a = 1" > src/a.js && git add -A && git commit -qm base && git checkout -qb feat/done
  echo "export const b = 2" > src/b.js
  bash "$CORE/bin/sdlc" review context >/dev/null 2>&1; bash "$CORE/bin/sdlc" review mark PASS >/dev/null 2>&1
  git add -A && git commit -qm done )
tx() { python3 -c 'import json,sys; print(json.dumps({"type": "assistant", "message": {"usage": {"input_tokens": 9, "cache_read_input_tokens": int(sys.argv[1]), "cache_creation_input_tokens": 1000}}}))' "$1" > "$T/tx.jsonl"; }
cstop() { ev "$C" Stop "{\"stop_hook_active\": false, \"session_id\": \"$1\", \"transcript_path\": \"$T/tx.jsonl\"}" | bash "$H/stop-gate.sh"; }
has "the finished task is ready (setup)" "$(cd "$C" && bash "$CORE/bin/sdlc" ready 2>&1)" "ready:   yes"
tx 60000; out="$(cstop s-short)"
if [ -z "$out" ]; then echo "PASS  a short conversation gets no /clear note"; else echo "FAIL  a short conversation got: $out"; rc=1; fi
tx 240000; out="$(cstop s-long)"
has "a finished task in a long conversation leaves the user a /clear note" "$out" '"systemMessage"' "about 241k tokens" "/clear"
case "$out" in *'"decision"'*) echo "FAIL  the /clear note blocked the stop"; rc=1 ;; *) echo "PASS  the /clear note does not block the stop" ;; esac
out="$(cstop s-long)"
if [ -z "$out" ]; then echo "PASS  the /clear note comes once per conversation and commit"; else echo "FAIL  the /clear note repeated: $out"; rc=1; fi
echo "export const c = 3" > "$C/src/c.js"; out="$(cstop s-other)"
case "$out" in *systemMessage*) echo "FAIL  a /clear note while code is uncommitted"; rc=1 ;; *) echo "PASS  no /clear note while work is uncommitted" ;; esac
rm "$C/src/c.js"; rm -f "$C"/ai-sdlc/.state/stop-nag*; printf 'SDLC_CLEAR_HINT=off\n' >> "$C/ai-sdlc/sdlc.config.sh"; out="$(cstop s-off)"
if [ -z "$out" ]; then echo "PASS  SDLC_CLEAR_HINT=off: no note"; else echo "FAIL  SDLC_CLEAR_HINT=off still noted: $out"; rc=1; fi

# ── Gemini CLI hook parity (BeforeTool / AfterTool / PreCompress / AfterAgent / SessionStart + symlinked adapter scripts) ──
GH="$CORE/adapters/gemini/ai-sdlc/hooks/scripts"
gem_json() { python3 -c 'import json,sys; d={"cwd": sys.argv[1], "hook_event_name": sys.argv[2], "tool_name": sys.argv[3], "tool_input": json.loads(sys.argv[4])}; print(json.dumps(d))' "$1" "$2" "$3" "$4"; }
out="$(gem_json "$T" BeforeTool run_shell_command '{"command": "git commit --no-verify -m x"}' | SDLC_HOST=gemini bash "$GH/guard-bash.sh")"
has "Gemini BeforeTool(run_shell_command): deny emits top-level decision=deny" "$out" '"decision": "deny"' "--no-verify"
out="$(gem_json "$T" BeforeTool run_shell_command '{"command": "npm install lodash"}' | SDLC_HOST=gemini bash "$GH/guard-bash.sh")"
has "Gemini BeforeTool(run_shell_command): ask emits top-level decision=ask" "$out" '"decision": "ask"' "Adding a dependency"
out="$(gem_json "$T" BeforeTool run_shell_command '{"command": "SDLC_CALLER=gatekeeper bash ai-sdlc/bin/sdlc review mark PASS"}' | SDLC_HOST=gemini bash "$GH/guard-bash.sh")"
if [ -z "$out" ]; then echo "PASS  Gemini BeforeTool: gatekeeper caller marker allows review mark"; else echo "FAIL  Gemini gatekeeper caller blocked: $out"; rc=1; fi
out="$(pjson "$T" PreToolUse Bash command "SDLC_CALLER=gatekeeper bash ai-sdlc/bin/sdlc review mark PASS" | bash "$H/guard-bash.sh")"
has "Claude PreToolUse: SDLC_CALLER=gatekeeper cannot bypass missing agent_type" "$out" '"permissionDecision": "deny"' "Only the gatekeeper"
out="$(gem_json "$T" BeforeTool write_file "{\"file_path\": \"$T/.env\", \"content\": \"SECRET=1\"}" | bash "$GH/guard-edit.sh")"
has "Gemini auto-detected BeforeTool(write_file): blocks .env writes" "$out" '"decision": "deny"' "Editing .env is blocked"
out="$(gem_json "$T" BeforeTool read_file "{\"file_path\": \"$T/.env\"}" | bash "$GH/guard-read.sh")"
has "Gemini BeforeTool(read_file): blocks .env reads" "$out" '"decision": "deny"' "Reading .env"
out="$(gem_json "$T" BeforeTool grep_search "{\"dir_path\": \"$T\", \"include\": \"*.env*\"}" | bash "$GH/guard-read.sh")"
has "Gemini BeforeTool(grep_search): blocks secret globs" "$out" '"decision": "deny"' "glob that targets secret files"
echo "bad" > "$P/android/src/GemBad.kt"
out="$(gem_json "$P" AfterTool replace "{\"file_path\": \"$P/android/src/GemBad.kt\"}" | SDLC_HOST=gemini bash "$GH/post-edit-lint.sh")"
has "Gemini AfterTool(replace): lint injects additionalContext without hookEventName mismatch" "$out" '"additionalContext"' "GemBad.kt"
rm -f "$P/android/src/GemBad.kt" "$P"/ios/ai-sdlc/.state/stop-nag*
out="$(ev "$P/ios" AfterAgent '{"stop_hook_active": false}' | SDLC_HOST=gemini bash "$GH/stop-gate.sh")"
has "Gemini AfterAgent: unfinished code returns decision=deny" "$out" '"decision": "deny"' "code file(s) changed after the last gate run"
ev "$P" PreCompress '{}' | SDLC_HOST=gemini bash "$GH/pre-compact.sh"
out="$(ev "$P" SessionStart '{"source": "compress"}' | SDLC_HOST=gemini bash "$GH/session-start.sh")"
has "Gemini SessionStart(compress): restores PreCompress snapshot" "$out" "Snapshots taken just before"

# ── Antigravity native hook parity (root hooks.json: camelCase toolCall/conversationId/continuationActive, allow/deny/ask/continue/injectSteps) ──
agy_tool() { python3 -c 'import json,sys; d={"cwd": sys.argv[1], "conversationId": "c-agy-1", "hookEventName": "PreToolUse", "toolCall": {"id": "t1", "name": sys.argv[2], "args": json.loads(sys.argv[3])}}; print(json.dumps(d))' "$1" "$2" "$3"; }
out="$(agy_tool "$T" run_command '{"CommandLine": "git commit --no-verify -m x"}' | SDLC_HOST=antigravity bash "$H/guard-bash.sh")"
has "Antigravity PreToolUse(run_command): deny emits decision=deny" "$out" '"decision": "deny"' "--no-verify"
out="$(agy_tool "$T" run_command '{"CommandLine": "npm install lodash"}' | SDLC_HOST=antigravity bash "$H/guard-bash.sh")"
has "Antigravity PreToolUse(run_command): ask emits decision=ask" "$out" '"decision": "ask"' "Adding a dependency"
out="$(agy_tool "$T" run_command '{"CommandLine": "git status"}' | SDLC_HOST=antigravity bash "$H/guard-bash.sh")"
has "Antigravity PreToolUse(run_command): safe command emits decision=allow" "$out" '"decision":"allow"'
out="$(agy_tool "$T" edit_file "{\"Path\": \"$T/.env\", \"Replacement\": \"K=1\"}" | bash "$H/guard-edit.sh")"
has "Antigravity auto-detected PreToolUse(edit_file): blocks .env edits" "$out" '"decision": "deny"' "Editing .env is blocked"
out="$(agy_tool "$T" read_file "{\"Path\": \"$T/.env\"}" | bash "$H/guard-read.sh")"
has "Antigravity PreToolUse(read_file): blocks .env reads" "$out" '"decision": "deny"' "Reading .env"
out="$(python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "conversationId": "c-agy-1", "hookEventName": "SessionStart"}))' "$T" | SDLC_HOST=antigravity bash "$H/session-start.sh")"
has "Antigravity SessionStart: injects systemMessage via injectSteps" "$out" '"injectSteps"' '"systemMessage"' "ai-sdlc:run"
rm -f "$P"/ios/ai-sdlc/.state/stop-nag*
out="$(python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "conversationId": "c-agy-2", "continuationActive": False, "hookEventName": "Stop"}))' "$P/ios" | SDLC_HOST=antigravity bash "$H/stop-gate.sh")"
has "Antigravity Stop: unfinished code emits decision=continue" "$out" '"decision": "continue"' "code file(s) changed after the last gate run"
out="$(python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "conversationId": "c-agy-2", "continuationActive": True, "hookEventName": "Stop"}))' "$P/ios" | SDLC_HOST=antigravity bash "$H/stop-gate.sh")"
has "Antigravity Stop: continuationActive=true returns empty JSON object" "$out" '{}'

# ── LIGHT progress in SessionStart (Claude + Antigravity) & PreCompact ──
( cd "$C" && git checkout -qb feat/light-handoff main
  bash "$CORE/bin/sdlc" progress set BUILD "Filter expired vouchers; tests: voucher_bloc_test.dart (unit)" >/dev/null )
out="$(ev "$C" SessionStart '{"source": "startup"}' | bash "$H/session-start.sh")"
has "Claude SessionStart surfaces active LIGHT progress" "$out" "Active LIGHT task on feat/light-handoff (step BUILD): Filter expired vouchers" "sdlc progress"
out="$(python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "conversationId": "c-agy-3", "hookEventName": "SessionStart"}))' "$C" | SDLC_HOST=antigravity bash "$H/session-start.sh")"
has "Antigravity SessionStart surfaces active LIGHT progress for cross-platform resume" "$out" '"injectSteps"' "Active LIGHT task on feat/light-handoff (step BUILD)"
ev "$C" PreCompact '{}' | bash "$H/pre-compact.sh"
has "PreCompact snapshots active LIGHT progress into precompact.md" "$(cat "$C/ai-sdlc/.state/precompact.md")" "light progress: Step: BUILD · Filter expired vouchers"
( cd "$C" && bash "$CORE/bin/sdlc" progress done >/dev/null )
out="$(ev "$C" SessionStart '{"source": "startup"}' | bash "$H/session-start.sh")"
case "$out" in *"Active LIGHT task"*) echo "FAIL  SessionStart still surfaced DONE LIGHT task"; rc=1 ;; *) echo "PASS  DONE LIGHT task is not surfaced on SessionStart" ;; esac

# ── Specs-first SRS/planning guidance: only when at least one non-empty (draft/confirmed) module spec exists ──
mkdir -p "$C/ai-sdlc/specs"
printf '%s\n' '---' 'status: empty' 'paths: src/' '---' '# placeholder' > "$C/ai-sdlc/specs/app-empty.md"
out="$(ev "$C" SessionStart '{"source": "startup"}' | bash "$H/session-start.sh")"
has "SessionStart with only empty placeholder specs reports 0 filled" "$out" "(0 filled)"
case "$out" in *"specs/index.md"*) echo "FAIL  SessionStart pointed to specs/index.md when 0 specs are filled"; rc=1 ;; *) echo "PASS  SessionStart skips specs/index.md hint when 0 specs are filled" ;; esac
printf '%s\n' '---' 'status: confirmed' 'paths: src/' '---' '# orders' > "$C/ai-sdlc/specs/app-orders.md"
out="$(ev "$C" SessionStart '{"source": "startup"}' | bash "$H/session-start.sh")"
has "SessionStart with filled specs directs SRS/planning to ai-sdlc/specs/index.md first" "$out" "Specs: 1 module spec(s)" "ai-sdlc/specs/index.md" "verify in code"
out="$(ev "$P" SessionStart '{"source": "startup"}' | bash "$H/session-start.sh")"
has "parent-folder SessionStart mentions ai-sdlc/specs/index.md for SRS analysis or planning" "$out" "ai-sdlc/specs/index.md"

# ── Cross-VM (0.33.0): PowerShell matcher/guards, uv/poetry add dep prompts, and Windows backslash path normalization ──
has "hooks.json matches Bash|PowerShell for PreToolUse and PostToolUse" "$(cat "$CORE/hooks/hooks.json")" '"matcher": "Bash|PowerShell"'
out="$(ev "$C" PreToolUse '{"tool_name":"PowerShell","tool_input":{"command":"Remove-Item -Recurse -Force C:\\"}}' | bash "$H/guard-bash.sh")"
has "guard-bash denies PowerShell Remove-Item -Recurse on drive root" "$out" '"permissionDecision": "deny"' "Refusing a recursive PowerShell delete"
out="$(ev "$C" PreToolUse '{"tool_name":"PowerShell","tool_input":{"command":"Remove-Item .git -Recurse -Force"}}' | bash "$H/guard-bash.sh")"
has "guard-bash denies PowerShell Remove-Item .git -Recurse" "$out" '"permissionDecision": "deny"' "Refusing a recursive PowerShell delete"
out="$(ev "$C" PreToolUse '{"tool_name":"PowerShell","tool_input":{"script":"git push --force origin feat/x"}}' | bash "$H/guard-bash.sh")"
has "guard-bash reads tool_input.script fallback and denies git push --force" "$out" '"permissionDecision": "deny"' "Force push is blocked"
out="$(ev "$C" PreToolUse '{"tool_name":"PowerShell","tool_input":{"command":"Get-Content .env"}}' | bash "$H/guard-bash.sh")"
has "guard-bash denies PowerShell Get-Content .env secret read" "$out" '"permissionDecision": "deny"' "holds secrets"
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"uv add pyarrow"}}' | bash "$H/guard-bash.sh")"
has "guard-bash asks before uv add" "$out" '"permissionDecision": "ask"' "Adding a dependency"
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"poetry add duckdb"}}' | bash "$H/guard-bash.sh")"
has "guard-bash asks before poetry add" "$out" '"permissionDecision": "ask"' "Adding a dependency"
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"uv pip install -r requirements.txt"}}' | bash "$H/guard-bash.sh")"
[ -z "$out" ] && echo "PASS  guard-bash allows uv pip install -r requirements.txt" || { echo "FAIL  guard-bash blocked uv pip install -r: $out"; rc=1; }
( cd "$C" && git checkout -q main )
win_path="$(printf '%s' "$C/src/a.py" | tr '/' '\\')"
out="$(python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "hook_event_name": "PreToolUse", "tool_name": "Edit", "tool_input": {"file_path": sys.argv[2]}}))' "$C" "$win_path" | bash "$H/guard-edit.sh")"
has "guard-edit normalizes Windows backslash file paths and blocks edits on protected branch" "$out" '"permissionDecision": "deny"' "On protected branch 'main'"
out="$(python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "hookEventName": "PreToolUse", "toolCall": {"name": "read_file", "args": {"Path": sys.argv[2]}}}))' "$C" 'C:\repo\.env' | SDLC_HOST=antigravity bash "$H/guard-read.sh")"
has "Antigravity guard-read normalizes Windows backslash path and denies reading .env" "$out" '"decision": "deny"' "Reading .env"
out="$(python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "hook_event_name": "BeforeTool", "tool_name": "run_shell_command", "tool_input": {"command": "uv add opensearch-py"}}))' "$C" | SDLC_HOST=gemini bash "$H/guard-bash.sh")"
has "Gemini CLI guard-bash asks before uv add" "$out" '"decision": "ask"' "Adding a dependency"
out="$(python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "hookEventName": "PreToolUse", "toolCall": {"name": "run_command", "args": {"CommandLine": "Remove-Item -Recurse -Force C:\\"}}}))' "$C" | SDLC_HOST=antigravity bash "$H/guard-bash.sh")"
has "Antigravity guard-bash denies PowerShell Remove-Item -Recurse" "$out" '"decision": "deny"' "Refusing a recursive PowerShell delete"
( cd "$C" && git checkout -q feat/light-handoff )
out="$(python3 -c 'import json,sys; print(json.dumps({"cwd": sys.argv[1], "hookEventName": "PreToolUse", "toolCall": {"name": "edit_file", "args": {"Path": sys.argv[2], "Replacement": "\"polars>=1.0\""}}}))' "$C" "$C/pyproject.toml" | SDLC_HOST=antigravity bash "$H/guard-edit.sh")"
has "Antigravity guard-edit asks before adding dependency to pyproject.toml" "$out" '"decision": "ask"' "pyproject.toml"

# ── Coexistence with foreign DFIR/Valhuntir workspaces, global conflict warning, and night audit JSONL (0.38.0) ──
VH="$(mktemp -d)"
mkdir -p "$VH/evidence" "$VH/.claude/hooks"
printf 'case_id: INC-2026-01\n' > "$VH/CASE.yaml"
printf 'SECRET=from_compromised_host\n' > "$VH/evidence/.env"
printf 'PRIVATE\n' > "$VH/evidence/id_ed25519"
out="$(ev "$VH" PreToolUse "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$VH/evidence/.env\"}}" | bash "$H/guard-read.sh")"
[ -z "$out" ] && echo "PASS  guard-read stands down in foreign DFIR/Valhuntir workspace (allows reading evidence .env)" || { echo "FAIL  guard-read blocked evidence in foreign workspace: $out"; rc=1; }
out="$(ev "$VH" PreToolUse "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$VH/evidence/id_ed25519\"}}" | bash "$H/guard-read.sh")"
[ -z "$out" ] && echo "PASS  guard-read stands down in foreign DFIR workspace (allows reading evidence id_ed25519)" || { echo "FAIL  guard-read blocked evidence key in foreign workspace: $out"; rc=1; }
out="$(ev "$VH" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"cat evidence/.env"}}' | bash "$H/guard-bash.sh")"
[ -z "$out" ] && echo "PASS  guard-bash stands down in foreign DFIR workspace (allows inspecting evidence .env)" || { echo "FAIL  guard-bash blocked evidence in foreign workspace: $out"; rc=1; }
out="$(ev "$VH" SessionStart '{"source":"startup"}' | bash "$H/session-start.sh")"
[ -z "$out" ] && echo "PASS  session-start stands down cleanly in foreign DFIR workspace" || { echo "FAIL  session-start spoke in foreign workspace: $out"; rc=1; }
rm -rf "$VH"
# Active ai-sdlc repo NEVER stands down even if a subdirectory has evidence.json
mkdir -p "$C/tests/fixtures" && printf '{}\n' > "$C/tests/fixtures/evidence.json"
out="$(ev "$C" PreToolUse "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$C/.env\"}}" | bash "$H/guard-read.sh")"
has "guard-read still denies .env inside active ai-sdlc repo even with evidence.json fixture" "$out" '"permissionDecision": "deny"' "Reading .env"
rm -rf "$C/tests/fixtures"
# SessionStart warns when global Claude settings carry Valhuntir forensic hooks/sandbox
cat > "$T/global-vhir-settings.json" <<'EOF'
{"hooks":{"PostToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"~/.vhir/hooks/forensic-audit.sh"}]}]}}
EOF
out="$(ev "$C" SessionStart '{"source":"startup"}' | SDLC_GLOBAL_CLAUDE_SETTINGS="$T/global-vhir-settings.json" bash "$H/session-start.sh")"
has "SessionStart warns when global Claude settings carry Valhuntir hooks" "$out" "CLAUDE_CONFIG_DIR=~/.claude-dev" "Valhuntir forensic hooks"
# Night audit JSONL: records redacted Bash/Edit actions only when SDLC_NIGHT=1
AUD="$T/night-audit.jsonl"
ev "$C" PostToolUse '{"tool_name":"Bash","tool_input":{"command":"curl -H Authorization: Bearer_abc123 https://localhost:9200"}}' \
  | SDLC_NIGHT=1 SDLC_NIGHT_TASK=N1 SDLC_NIGHT_AUDIT_LOG="$AUD" bash "$H/post-bash-lint.sh" >/dev/null
ev "$C" PostToolUse "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$C/src/a.py\"}}" \
  | SDLC_NIGHT=1 SDLC_NIGHT_TASK=N1 SDLC_NIGHT_AUDIT_LOG="$AUD" bash "$H/post-edit-lint.sh" >/dev/null
aud_txt="$(cat "$AUD" 2>/dev/null || true)"
has "night audit JSONL records Bash and Edit actions with secret redaction" "$aud_txt" '"task": "N1"' '"tool": "Bash"' 'Authorization: ***' '"tool": "Edit"' '"target": "src/a.py"'
case "$aud_txt" in *Bearer_abc123*) echo "FAIL  night audit leaked Bearer token"; rc=1 ;; *) echo "PASS  night audit redacted secret value" ;; esac

# 0.38.1: appending ignore pattern like '.env.sdlc' to .git/info/exclude is allowed, while reading via $(cat .env) is still denied
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"printf \"%s\\n\" .env.sdlc >> .git/info/exclude"}}' | bash "$H/guard-bash.sh")"
[ -z "$out" ] && echo "PASS  guard-bash allows appending .env.sdlc pattern to .git/info/exclude" || { echo "FAIL  guard-bash blocked .git/info/exclude append: $out"; rc=1; }
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"echo \"$(cat .env)\" >> .git/info/exclude"}}' | bash "$H/guard-bash.sh")"
has "guard-bash still denies command substitution reading .env into .git/info/exclude" "$out" '"permissionDecision": "deny"' "holds secrets"

# 0.38.2: protected branch checked BEFORE rules-read; post-edit-lint also reports APP_<id>_FORMAT violations
( cd "$C" && git checkout -q main )
mkdir -p "$C/ai-sdlc/rules"
printf '%s\n' '---' 'status: draft' 'paths: src/' '---' '# r' > "$C/ai-sdlc/rules/r.md"
out="$(ev "$C" PreToolUse "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$C/src/a.py\",\"new_string\":\"x\"}}" | bash "$H/guard-edit.sh")"
has "guard-edit blocks protected branch BEFORE asking to read rules" "$out" '"permissionDecision": "deny"' "On protected branch 'main'"
rm -f "$C/ai-sdlc/rules/r.md"
( cd "$C" && git checkout -q feat/light-handoff )
cat > "$T/fake-fmt.sh" <<'EOF'
#!/usr/bin/env bash
echo "$1:1:1: unformatted: File would be reformatted"
exit 1
EOF
chmod +x "$T/fake-fmt.sh"
cp "$C/ai-sdlc/sdlc.config.sh" "$T/c-cfg.bak"
echo "APP_app_SRC_RE='\\.(ts|tsx|py)$'" >> "$C/ai-sdlc/sdlc.config.sh"
echo "APP_app_FORMAT='bash $T/fake-fmt.sh {files}'" >> "$C/ai-sdlc/sdlc.config.sh"
mkdir -p "$C/src" && printf 'x=1\n' > "$C/src/fmt_probe.py"
out="$(ev "$C" PostToolUse "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$C/src/fmt_probe.py\"}}" | bash "$H/post-edit-lint.sh")"
has "post-edit-lint reports APP_<id>_FORMAT failures right after Edit" "$out" "format check failed in src/fmt_probe.py" "File would be reformatted"
mv "$T/c-cfg.bak" "$C/ai-sdlc/sdlc.config.sh"
rm -f "$C/src/fmt_probe.py"

# 0.40.0: snapshot update flags ask interactively, deny during unattended night runs, and do not false-positive in commit messages/grep
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"uv run pytest --snapshot-update tests/"}}' | bash "$H/guard-bash.sh")"
has "guard-bash asks before pytest --snapshot-update interactively" "$out" '"permissionDecision": "ask"' "Updating test snapshots"
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"npx playwright test --update-snapshots"}}' | bash "$H/guard-bash.sh")"
has "guard-bash asks before playwright --update-snapshots interactively" "$out" '"permissionDecision": "ask"' "Updating test snapshots"
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"npx jest --updateSnapshot"}}' | bash "$H/guard-bash.sh")"
has "guard-bash asks before jest --updateSnapshot interactively" "$out" '"permissionDecision": "ask"' "Updating test snapshots"
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"bash -c \"pytest --snapshot-update\""}}' | SDLC_NIGHT=1 bash "$H/guard-bash.sh")"
has "guard-bash denies snapshot-update inside subshell during SDLC_NIGHT=1" "$out" '"permissionDecision": "deny"' "Night run: updating test snapshots"
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"uv run pytest --snapshot-update"}}' | SDLC_NIGHT=1 bash "$H/guard-bash.sh")"
has "guard-bash denies pytest --snapshot-update during SDLC_NIGHT=1" "$out" '"permissionDecision": "deny"' "Night run: updating test snapshots"
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"git commit -m \"guard: block --snapshot-update in night runs\""}}' | SDLC_NIGHT=1 bash "$H/guard-bash.sh")"
[ -z "$out" ] && echo "PASS  guard-bash allows quoted --snapshot-update inside git commit message" || { echo "FAIL  guard-bash false-positived on git commit message: $out"; rc=1; }
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"grep --snapshot-update hooks/scripts/guard-bash.sh"}}' | SDLC_NIGHT=1 bash "$H/guard-bash.sh")"
[ -z "$out" ] && echo "PASS  guard-bash allows viewer-only grep for --snapshot-update" || { echo "FAIL  guard-bash false-positived on grep: $out"; rc=1; }

# 0.42.0: guard-bash blocks overriding SDLC_REVIEW_PROVENANCE=off via command env
out="$(ev "$C" PreToolUse '{"tool_name":"Bash","tool_input":{"command":"SDLC_REVIEW_PROVENANCE=off bash ai-sdlc/bin/sdlc review mark PASS"}}' | bash "$H/guard-bash.sh")"
has "guard-bash denies overriding SDLC_REVIEW_PROVENANCE=off via env" "$out" '"permissionDecision": "deny"' "how verdicts are verified"

exit $rc
