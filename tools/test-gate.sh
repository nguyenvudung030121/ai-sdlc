#!/usr/bin/env bash
# Deterministic checks for the gate engine and bin/sdlc, on a throw-away repo (no Claude, no network). Run before committing a change to gate/.
#   G4: type errors that are identical at the merge base are a WARN (someone else's debt); errors the branch adds FAIL.
set -uo pipefail
CORE="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
rc=0
check() { # <name> <expected exit> <grep pattern> <actual exit> <output>
  if [ "$4" = "$2" ] && printf '%s\n' "$5" | grep -qE -- "$3"; then echo "PASS  $1"
  else echo "FAIL  $1 (exit $4, want $2; want /$3/)"; printf '%s\n' "$5" | sed 's/^/      /'; rc=1; fi
}

cd "$T" && git init -q -b main . && git config user.email t@t && git config user.name "Base Owner"
mkdir -p ai-sdlc web/src
cat > ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_APPS="web"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
APP_web_DIR=web
APP_web_TYPECHECK='cat errors.txt; test ! -s errors.txt'
APP_web_TYPECHECK_ERR_RE='error TS[0-9]+'
EOF
echo "BASELINE_TYPECHECK_web=0" > ai-sdlc/baseline.env
printf 'ai-sdlc/.state/\n' > .gitignore
# The base already has a type error whose message text tsc prints differently from run to run (union order).
echo "src/old.ts(10,4): error TS2322: Type 'a' is not assignable to type 'x | y'." > web/errors.txt
echo "export {}" > web/src/old.ts
git add -A && git commit -qm base

git checkout -qb feat/x && git config user.name "Branch Dev"
echo "export const b = 1" > web/src/b.ts
# Same error, moved lines, union printed in another order.
echo "src/old.ts(12,4): error TS2322: Type 'a' is not assignable to type 'y | x'." > web/errors.txt
git add -A && git commit -qm "touch web"
out="$(bash "$CORE/gate/sdlc-gate.sh" --prepush --quiet --no-cache 2>&1)"; ec=$?
check "G4 inherited error is a WARN naming its owner" 0 'G4 \(web\): 1 type errors > baseline 0, none added.*src/old.ts \(Base Owner\)' "$ec" "$out"

echo "src/b.ts(1,7): error TS2304: Cannot find name 'q'." >> web/errors.txt
out="$(bash "$CORE/gate/sdlc-gate.sh" --prepush --quiet --no-cache 2>&1)"; ec=$?
check "G4 error added by the branch FAILs and shows its line" 1 '1 type error\(s\) ADDED.*' "$ec" "$out"
check "G4 shows the new error, not the inherited one" 1 '↳ src/b.ts\(1,7\): error TS2304' "$ec" "$out"
if printf '%s\n' "$out" | grep -q '↳ src/old.ts'; then echo "FAIL  G4 listed the inherited error as new"; rc=1; fi

# A second error of an inherited kind in the same file is still new (signatures are a multiset).
printf '%s\n' "src/old.ts(10,4): error TS2322: x" "src/old.ts(20,4): error TS2322: y" > web/errors.txt
out="$(bash "$CORE/gate/sdlc-gate.sh" --prepush --quiet --no-cache 2>&1)"; ec=$?
check "G4 one more error of an existing kind FAILs" 1 '1 type error\(s\) ADDED' "$ec" "$out"

# bin/sdlc: a FULL task's risk class adds its checklists; status reports the branch, the task and the last gate.
mkdir -p ai-sdlc/tasks/x
printf '# Task x\n- Risk: `rbac, ai`\n' > ai-sdlc/tasks/x/index.md
out="$(bash "$CORE/bin/sdlc" checklists-for-diff 2>&1)"; ec=$?
check "checklists-for-diff adds security and ai-features for risk 'rbac, ai'" 0 '^ai-features core security $' "$ec" "$out"
printf '# PROGRESS\n- Subtask: `S01` · Step: `BUILD`\n- Task run-state: `IN_PROGRESS`\n' > ai-sdlc/tasks/x/PROGRESS.md
out="$(bash "$CORE/bin/sdlc" status 2>&1 | tr '\n' ' ')"; ec=$?
check "status shows branch, task and last gate" 0 'branch:  feat/x .*task:    ai-sdlc/tasks/x · Task run-state: `IN_PROGRESS` · Subtask: `S01`.*gate:    last --prepush' "$ec" "$out"

# e2e: a pass recorded before the last edit is STALE (mtime must read GNU and BSD stat right).
printf "SDLC_E2E=auto\nAPP_web_E2E='true'\nAPP_web_SRC_RE='\\\\.ts\$'\n" >> ai-sdlc/sdlc.config.sh
printf '%s|web|PASS|whole suite\n' "$(( $(date +%s) - 100 ))" > ai-sdlc/.state/last-e2e
touch web/src/b.ts
out="$(bash "$CORE/bin/sdlc" e2e status --machine 2>&1)"; ec=$?
check "e2e pass older than the last edit is STALE" 0 '^web\|STALE\|' "$ec" "$out"

# A changed e2e spec file (the app's E2E_RE) adds the e2e-specs checklist.
printf "APP_web_E2E_RE='\\.e2e\\.ts\$'\n" >> ai-sdlc/sdlc.config.sh
echo "// @x" > web/src/flow.e2e.ts
out="$(bash "$CORE/bin/sdlc" checklists-for-diff 2>&1)"; ec=$?
check "checklists-for-diff adds e2e-specs for a changed spec" 0 'e2e-specs' "$ec" "$out"

# ── G5: related tests, failing tests judged against the merge base ──────────────────────────────────────────────
# A fake jest: failing.txt lines "file|test name" fail; it prints jest-shaped output for the given test files (default: all),
# and with --related maps each changed src/x.ts to src/x.spec.ts like jest --findRelatedTests.
R="$T/g5"; mkdir -p "$R" && cd "$R" && git init -q -b main . && git config user.email t@t && git config user.name "Base Owner"
export RAN_LOG="$T/ran.log"
mkdir -p ai-sdlc web/src
cat > ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_APPS="web"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
SDLC_SUITE_BUDGET=off
APP_web_DIR=web
APP_web_SRC_RE='\.ts$'
APP_web_TEST='bash fakejest.sh'
APP_web_TEST_PARSER='jest'
APP_web_TEST_RE='\.spec\.ts$'
APP_web_TEST_SCOPED='bash fakejest.sh --related {files}'
APP_web_TEST_ALL_RE='^web/package\.json$'
EOF
echo "BASELINE_TEST_FAILED_web=0" > ai-sdlc/baseline.env
printf 'ai-sdlc/.state/\n' > .gitignore
cat > web/fakejest.sh <<'EOF'
[ -n "${RAN_LOG:-}" ] && printf '%s\n' "$*" >> "$RAN_LOG"
files=""
if [ "${1:-}" = "--related" ]; then shift
  for f in "$@"; do case "$f" in *.spec.ts) files="$files $f" ;; *.ts) [ -f "${f%.ts}.spec.ts" ] && files="$files ${f%.ts}.spec.ts" ;; esac; done
  [ -z "$files" ] && { echo "No tests found, exiting with code 0"; exit 0; }
else
  files="$*"; [ -z "$files" ] && files="$(find src -name "${PAT:-*.spec.ts}" | sort | tr '\n' ' ')"
fi
sf=0; sp=0; tf=0; tp=0
for f in $files; do
  fails="$(awk -F'|' -v f="$f" '$1 == f { print $2 }' failing.txt 2>/dev/null)"
  if [ -n "$fails" ]; then
    echo "FAIL $f"; printf '%s\n' "$fails" | while IFS= read -r n; do printf '  ● %s\n\n' "$n"; done
    sf=$((sf + 1)); tf=$((tf + $(printf '%s\n' "$fails" | grep -c .)))
  else echo "PASS $f"; sp=$((sp + 1)); fi
  tp=$((tp + 2))
done
echo "Test Suites: $sf failed, $sp passed, $((sf + sp)) total"
echo "Tests:       $tf failed, $tp passed, $((tf + tp)) total"
[ "$sf" = 0 ]
EOF
for m in a b c; do echo "export const $m = 1" > "web/src/$m.ts"; echo "// test $m" > "web/src/$m.spec.ts"; done
echo "src/b.spec.ts|b › old failure" > web/failing.txt   # already failing on main
git add -A && git commit -qm base
git checkout -qb feat/y && git config user.name "Branch Dev"
gate() { : > "$RAN_LOG"; out="$(bash "$CORE/gate/sdlc-gate.sh" "$@" 2>&1)"; ec=$?; }

echo "export const a2 = 2" >> web/src/a.ts && git commit -qam "a"
gate --full --no-cache
check "G5 runs only the tests related to the change" 0 'G5 \(web · related tests\): 2 passed, none failing' "$ec" "$out"
check "G5 passes the changed files to the scoped command" 0 '^--related src/a.ts$' 0 "$(cat "$RAN_LOG")"

echo "export const b2 = 2" >> web/src/b.ts && git commit -qam "b"
gate --full --no-cache
check "G5 failing test that also fails on the base is a WARN naming its owner" 0 '1 failing test\(s\), none added.*src/b.spec.ts \(Base Owner\)' "$ec" "$out"
check "G5 runs only the failing test file on the merge base" 0 '^src/b.spec.ts$' 0 "$(cat "$RAN_LOG")"

echo "src/a.spec.ts|a › new failure" >> web/failing.txt
gate --full --no-cache
check "G5 failing test added by the branch FAILs" 1 '1 failing test\(s\) ADDED by this change' "$ec" "$out"
check "G5 names the new failure, not the inherited one" 1 '↳ src/a.spec.ts > a › new failure' "$ec" "$out"
if printf '%s\n' "$out" | grep -q '↳ src/b.spec.ts'; then echo "FAIL  G5 listed the inherited failure as new"; rc=1; fi

# Whole suite: the count stays within the baseline, but one failure was swapped for another — still a new failure.
echo "src/a.spec.ts|a › new failure" > web/failing.txt; echo "BASELINE_TEST_FAILED_web=1" > ai-sdlc/baseline.env
gate --full --all-tests --no-cache
check "G5 --all-tests runs the whole suite" 1 'G5 \(web · whole suite: --all-tests\)' "$ec" "$out"
check "G5 a swapped failure within the count baseline still FAILs" 1 '1 failing test\(s\) ADDED' "$ec" "$out"
echo "BASELINE_TEST_FAILED_web=0" > ai-sdlc/baseline.env
gate --full --all-tests --reset-baseline
check "G5 --reset-baseline does not accept a failure the base proves new" 1 '1 failing test\(s\) ADDED' "$ec" "$out"
# The base cannot be measured (its run prints nothing): whole suites fall back to the count the user accepted in baseline.env.
printf "APP_web_TEST_FILES='true #{tests}'\n" >> ai-sdlc/sdlc.config.sh
gate --full --all-tests --no-cache
check "G5 base not measurable: above the count baseline FAILs" 1 '1 failing > baseline 0 — could not run them on main' "$ec" "$out"
gate --full --no-cache
check "G5 base not measurable: a related-tests run FAILs and points to the whole suite" 1 'G5 \(web · related tests\): 1 failing — could not run them on main.*--all-tests' "$ec" "$out"
gate --full --all-tests --reset-baseline
check "G5 --reset-baseline accepts failures the base cannot judge (user only)" 0 'accepted by the user' "$ec" "$out"
check "G5 --reset-baseline writes the new count" 0 '^BASELINE_TEST_FAILED_web=1$' 0 "$(cat ai-sdlc/baseline.env)"
gate --full --all-tests --no-cache
check "G5 base not measurable: within the accepted count is a WARN" 0 '1 failing ≤ baseline 1 — could not run them' "$ec" "$out"
# The base cannot load the failing file (e.g. generated code missing in the worktree): unknown, not new.
git checkout -q -- ai-sdlc/sdlc.config.sh
printf "APP_web_TEST_FILES='printf \"FAIL %%s\\\\n  ● Test suite failed to run\\\\n\\\\nTest Suites: 1 failed, 1 total\\\\n\" {tests}; exit 1'\n" >> ai-sdlc/sdlc.config.sh
gate --full --no-cache
check "G5 a file the base cannot load: its failures are unknown, not ADDED" 1 'main could not load src/a.spec.ts' "$ec" "$out"
if printf '%s\n' "$out" | grep -q 'ADDED'; then echo "FAIL  G5 counted an unloadable base file as new failures"; rc=1; fi
git checkout -q -- ai-sdlc/sdlc.config.sh
echo "BASELINE_TEST_FAILED_web=0" > ai-sdlc/baseline.env; git checkout -q -- web/failing.txt

echo '{}' > web/package.json
gate --full --no-cache
check "G5 a TEST_ALL_RE file runs the whole suite" 0 'G5 \(web · whole suite: web/package.json changed\)' "$ec" "$out"
rm web/package.json
git rm -q web/src/c.ts
gate --full --no-cache
check "G5 a deleted source file runs the whole suite" 0 'G5 \(web · whole suite: web/src/c.ts deleted\)' "$ec" "$out"
git checkout -q HEAD -- web/src/c.ts

gate --full
gate --full
check "G5 a related-tests pass is remembered for --full" 0 'cached' "$ec" "$out"
gate --full --all-tests
if printf '%s\n' "$out" | grep -q 'cached'; then echo "FAIL  G5 a related-tests pass served --all-tests"; rc=1; else echo "PASS  G5 a related-tests pass does not serve --all-tests"; fi

# {tests}: changed test files + tests named after a changed source file; a change no test belongs to runs nothing.
git checkout -qb feat/z main
printf "APP_web_TEST_SCOPED='bash fakejest.sh {tests}'\n" >> ai-sdlc/sdlc.config.sh
echo "export const d = 1" > web/src/d.ts
gate --full --no-cache
check "G5 {tests}: no test belongs to the change is a WARN" 0 'no test file belongs to the changed files' "$ec" "$out"
echo "export const a3 = 3" >> web/src/a.ts
gate --full --no-cache
check "G5 {tests} maps a.ts to a.spec.ts" 0 '^src/a.spec.ts$' 0 "$(cat "$RAN_LOG")"

# TEST_PARSER=exit has no test names: a failure stays a FAIL even if the base fails too.
printf "APP_web_TEST_PARSER='exit'\n" >> ai-sdlc/sdlc.config.sh
echo "export const b3 = 3" >> web/src/b.ts
gate --full --no-cache
check "G5 exit parser: failing tests FAIL" 1 'G5 \(web · related tests\): tests failed \(exit 1\)' "$ec" "$out"

# --fast: the staged files when something is staged, else the branch diff (the inner-loop check, not a blind gate).
gate --fast --quiet
check "--fast with nothing staged checks the branch diff" 0 'mode=--fast .* files=[1-9][0-9]*$' "$ec" "$out"
git add web/src/a.ts
gate --fast --quiet
check "--fast with staged files checks only those" 0 'files=1 \(staged\)' "$ec" "$out"
git reset -q

# ── G11: integration specs — a boundary change without one WARNs; failing ones are judged against the merge base ──────────
# In a copy of this repo: the integration suite added here must not reach the sections below.
cp -R "$R" "$T/g11" && cd "$T/g11" && git checkout -q -- . && git checkout -q main && git config user.name "Base Owner"
cat >> ai-sdlc/sdlc.config.sh <<'EOF'
APP_web_INT='PAT="*.int.ts" bash fakejest.sh {tests}'
APP_web_INT_RE='\.int\.ts$'
APP_web_INT_REQUIRED_RE='\.controller\.ts$'
APP_web_TEST_RE='\.(spec|int)\.ts$'
APP_web_TEST_SCOPED='bash fakejest.sh {tests}'
EOF
echo "// @legacy" > web/src/legacy.int.ts; echo "src/legacy.int.ts|legacy › old failure" >> web/failing.txt
git add -A && git commit -qm "integration suite on main"
git checkout -qb feat/int && git config user.name "Branch Dev"
echo "export class OrdersController {}" > web/src/orders.controller.ts
gate --prepush --quiet
check "G11 a boundary file changed without an integration spec is a WARN" 0 'G11 \(web\): boundary file\(s\) changed without an integration spec: web/src/orders.controller.ts' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" checklists-for-diff 2>&1)"; ec=$?
check "checklists-for-diff adds integration-specs for a boundary file" 0 ' integration-specs' "$ec" "$out"
echo "// no tag" > web/src/orders.int.ts
gate --prepush --quiet
check "G1 trace tags are off by default: a test file without one passes" 0 'GATE GREEN' "$ec" "$out"
SDLC_TRACE_TAG=warn gate --prepush --quiet
check "G1 SDLC_TRACE_TAG=warn: a missing tag WARNs" 0 'WARN \] G1: test files missing tag @int:.*web/src/orders.int.ts' "$ec" "$out"
SDLC_TRACE_TAG=fail gate --prepush --quiet
check "G1 SDLC_TRACE_TAG=fail: integration specs carry the trace tag too" 1 'FAIL \] G1: test files missing tag @int:.*web/src/orders.int.ts' "$ec" "$out"
echo "// @int" > web/src/orders.int.ts
gate --full --no-cache
check "G11 a boundary change with an integration spec is OK" 0 'G11 \(web\): boundary change with 1 integration spec' "$ec" "$out"
check "G11 an integration failure the base has too is a WARN naming its owner" 0 'G11 \(web\): 1 failing integration test\(s\), none added.*src/legacy.int.ts \(Base Owner\)' "$ec" "$out"
if grep -q 'orders.int.ts' "$RAN_LOG"; then echo "FAIL  G5 handed an integration spec to the unit runner"; rc=1; else echo "PASS  G5 leaves integration specs to G11"; fi
gate --full; gate --full
check "G11 still judges failures against the base when G3/G4/G5 come from the cache" 0 'G3/G4/G5: cached' "$ec" "$out"
check "G11 an inherited failure stays a WARN on a cached run" 0 'G11 \(web\): 1 failing integration test\(s\), none added' "$ec" "$out"
echo "src/orders.int.ts|orders › outsider is refused" >> web/failing.txt
gate --full --no-cache
check "G11 an integration test failing because of the branch FAILs" 1 '1 failing integration test\(s\) ADDED by this change' "$ec" "$out"
check "G11 names the new failure, not the inherited one" 1 '↳ src/orders.int.ts > orders › outsider is refused' "$ec" "$out"
gate --fast --quiet
check "G11 does not run in --fast" 0 'GATE GREEN' "$ec" "$out"
cd "$R"

# vitest and flutter output: test names parsed from recorded logs (base.log = what the base prints for the failing files).
# flutter prints absolute paths, and no path at all when it runs a single file.
git checkout -q -- ai-sdlc/sdlc.config.sh && rm -f web/src/d.ts && git checkout -q -- web/src && git checkout -q main
cat > web/vitest.log <<'EOF'
 ❯ src/new.test.ts (2 tests | 1 failed) 4ms
   × suite > breaks
⎯⎯⎯⎯⎯⎯⎯ Failed Tests 2 ⎯⎯⎯⎯⎯⎯⎯
 FAIL  src/old.test.ts > old > fails
AssertionError: expected 1 to be 2
 FAIL  src/new.test.ts > suite > breaks
AssertionError: expected 1 to be 2
 Test Files  2 failed | 1 passed (3)
      Tests  2 failed | 3 passed (5)
EOF
printf ' FAIL  src/old.test.ts > old > fails\n Test Files  1 failed (1)\n      Tests  1 failed (1)\n' > web/vitest.base.log
printf '00:02 +0 -1: old fails [E]\n00:02 +0 -1: Some tests failed.\n' > web/flutter.base.log
for f in src/old.test.ts test/old_test.dart; do mkdir -p "web/$(dirname "$f")"; echo "// old" > "web/$f"; done
git add -A && git commit -qm "recorded runner logs" && git checkout -qb feat/p
printf '00:01 +0: loading %s/web/test/old_test.dart\n00:02 +1 -1: %s/web/test/old_test.dart: old fails [E]\n00:02 +1 -2: test/new_test.dart: new breaks [E]\n00:03 +3 -2: Some tests failed.\n' "$R" "$R" > web/flutter.log
git add -A && git commit -qm "runs"
for p in vitest flutter; do
  printf "APP_web_TEST_PARSER='%s'\nAPP_web_TEST='cat %s.log; exit 1'\nAPP_web_TEST_SCOPED=''\nAPP_web_TEST_FILES='cat %s.base.log; exit 1 #{tests}'\n" "$p" "$p" "$p" >> ai-sdlc/sdlc.config.sh
  gate --full --no-cache
  case "$p" in vitest) new='src/new.test.ts > suite > breaks'; old='src/old.test.ts' ;; flutter) new='test/new_test.dart > new breaks'; old='test/old_test.dart' ;; esac
  check "G5 $p: one failing test ADDED" 1 '1 failing test\(s\) ADDED by this change' "$ec" "$out"
  check "G5 $p: the new failure is named" 1 "↳ $new" "$ec" "$out"
  if printf '%s\n' "$out" | grep -q "↳ $old"; then echo "FAIL  G5 $p listed the inherited failure as new"; rc=1; else echo "PASS  G5 $p: the inherited failure is not listed"; fi
  git checkout -q -- ai-sdlc/sdlc.config.sh
done

# sdlc upgrade: an older config gets the newer settings proposed, and written only with --apply.
U="$T/up"; mkdir -p "$U/api/prisma" "$U/web/src" "$U/ai-sdlc" && cd "$U" && git init -q -b main . && git config user.email t@t && git config user.name t
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="api web mob and ios"
SDLC_BASE_BRANCH=main
APP_api_DIR=api
APP_api_PACKS="node prisma"
APP_api_TEST='npx jest --silent'
APP_api_TEST_PARSER='jest'
APP_web_DIR=web
APP_web_TEST='npm test'
APP_web_TEST_PARSER='jest'
APP_web_E2E='npx playwright test {files}'
APP_web_E2E_URLS='http://localhost:3000 http://localhost:3001/api'
APP_mob_DIR=mob
APP_mob_PACKS=flutter
APP_mob_TEST='flutter test'
APP_mob_TEST_PARSER='flutter'
APP_mob_E2E='flutter test integration_test'
APP_and_DIR=and
APP_and_PACKS=android
APP_and_TEST='./gradlew :app:testDebugUnitTest -q'
APP_and_TEST_PARSER='exit'
APP_ios_DIR=ios
APP_ios_PACKS=ios
APP_ios_TEST='xcodebuild test -scheme S -quiet'
APP_ios_TEST_PARSER='exit'
CFG
printf '{ "scripts": { "start:dev": "nest start --watch" } }\n' > api/package.json
printf '{ "scripts": { "dev": "vite", "test": "jest" } }\n' > web/package.json
before="$(cat ai-sdlc/sdlc.config.sh)"
out="$(bash "$CORE/bin/sdlc" upgrade 2>&1)"; ec=$?
check "upgrade proposes the related-tests command" 0 "APP_api_TEST_SCOPED='npx jest --silent --passWithNoTests --findRelatedTests \{files\}'" "$ec" "$out"
check "upgrade passes test args through an npm script" 0 "APP_web_TEST_SCOPED='npm test -- --passWithNoTests --findRelatedTests \{files\}'" "$ec" "$out"
check "upgrade gives an npm-script test a TEST_FILES" 0 "APP_web_TEST_FILES='npm test -- \{tests\}'" "$ec" "$out"
check "upgrade includes the prisma schema in the whole-suite files" 0 "APP_api_TEST_ALL_RE='\^api/.*prisma/schema" "$ec" "$out"
check "upgrade proposes the dev server start command" 0 "APP_api_START='npm run start:dev'" "$ec" "$out"
check "upgrade lets the agent start the servers" 0 "SDLC_E2E_START='agent'" "$ec" "$out"
check "upgrade takes the web START_URL from its e2e URLs" 0 "APP_web_START_URL='http://localhost:3000'" "$ec" "$out"
check "upgrade points to /ai-sdlc:testdb for the database" 0 'ai-sdlc:testdb' "$ec" "$out"
check "upgrade says G1 trace tags are off since 0.22 and how to keep them" 0 'G1 trace tags are off by default since 0.22 .* SDLC_TRACE_TAG=fail keeps requiring them' "$ec" "$out"
check "upgrade: G12 now times a flutter app by itself (0.20)" 0 "mob: G12 now times its changed test files by itself \(0.20, flutter-json\): flutter test --concurrency=1 --file-reporter json:\{out\} \{files\} — nothing to add" "$ec" "$out"
check "upgrade: G12 now times a Gradle app by itself (0.20)" 0 "and: G12 now times its changed test files by itself \(0.20, junit-xml\): \./gradlew :app:cleanTestDebugUnitTest :app:testDebugUnitTest \{gradle-tests\} -q — nothing to add" "$ec" "$out"
check "upgrade names TEST_TIMED and its format for a runner G12 cannot time" 0 "ios: G12 cannot time its tests \(TEST_PARSER=exit\) — optional: APP_ios_TEST_TIMED=.* APP_ios_TEST_TIMED_FORMAT=jest-json\|flutter-json\|junit-xml .*xcbeautify --report junit" "$ec" "$out"
check "upgrade names E2E_ALL_RE for an e2e suite with no default" 0 "mob: optional — APP_mob_E2E_ALL_RE='\^mob/<folder of the e2e fixtures" "$ec" "$out"
if printf '%s\n' "$out" | grep -qE '(api|web|mob|and): G12 cannot time|(api|web): G12 now times|web: optional — APP_web_E2E_ALL_RE'; then echo "FAIL  upgrade named G12/E2E_ALL_RE for jest or Playwright"; rc=1
else echo "PASS  upgrade says nothing about G12 or E2E_ALL_RE where the defaults apply"; fi
if [ "$(cat ai-sdlc/sdlc.config.sh)" = "$before" ]; then echo "PASS  upgrade without --apply writes nothing"; else echo "FAIL  upgrade wrote without --apply"; rc=1; fi
out="$(bash "$CORE/bin/sdlc" upgrade --apply 2>&1)"; ec=$?
check "upgrade --apply writes the lines" 0 "^APP_web_START='npm run dev'$" 0 "$(cat ai-sdlc/sdlc.config.sh)"
check "the written config still loads and reads back" 0 'TEST_SCOPED +npx jest --silent --passWithNoTests --findRelatedTests \{files\}' 0 "$(bash "$CORE/bin/sdlc" doctor 2>&1)"
out="$(bash "$CORE/bin/sdlc" upgrade 2>&1)"; ec=$?
check "a second upgrade has nothing to add" 0 'config is up to date' "$ec" "$out"

# review tier: a small, low-risk diff gets a self-review; size, risky paths, confirmed specs and FULL tasks send it to the gatekeeper.
V="$T/rv"; mkdir -p "$V/src" "$V/ai-sdlc" && cd "$V" && git init -q -b main . && git config user.email t@t && git config user.name t
printf 'ai-sdlc/\n' > .git/info/exclude   # as init sets it up: the workflow's files are not part of the code
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="app"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
APP_app_DIR=.
APP_app_SRC_RE='\.js$'
APP_app_TEST_RE='\.test\.js$'
APP_app_TEST='true'
CFG
echo "export const one = 1" > src/one.js && git add -A && git commit -qm base && git checkout -qb feat/s
printf 'export function add(a, b) {\n  return a + b\n}\n' > src/math.js
for i in $(seq 1 80); do echo "// @s test line $i"; done > src/math.test.js
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: a 3-line change is a self-review (test lines do not count)" 0 '^self — 3 changed source line\(s\) in 1 file\(s\)' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" review self "ACs done" 2>&1)"; ec=$?
check "review self is refused before a green gate on this code" 3 'refused: no green  gate --full' "$ec" "$out"
bash "$CORE/bin/sdlc" gate --full --quiet >/dev/null 2>&1
out="$(bash "$CORE/bin/sdlc" review self "" 2>&1)"; ec=$?
check "review self needs a line saying what was checked" 2 'usage' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" review self "add: AC done, no boundary, test fails if broken" 2>&1)"; ec=$?
check "review self records a SELF review after a green gate" 0 'review recorded: SELF on feat/s' "$ec" "$out"
bash "$CORE/bin/sdlc" review needed >/dev/null 2>&1; ec=$?
check "a self-reviewed tree needs no other review (Stop hook)" 1 '' "$ec" ""
check "the self-review is in the decision log" 0 'agent .*self-review instead of the gatekeeper \(3 changed source line' 0 "$(bash "$CORE/bin/sdlc" log 2>&1)"
echo "export const two = 2" >> src/math.js
bash "$CORE/bin/sdlc" review needed >/dev/null 2>&1; ec=$?
check "code changed after the self-review needs a review again" 0 '' "$ec" ""
out="$(bash "$CORE/bin/sdlc" review self "x" 2>&1)"; ec=$?
check "review self is refused when the code changed after the gate" 3 'refused: no green' "$ec" "$out"
for i in $(seq 1 45); do echo "export const v$i = $i"; done >> src/math.js
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: more than 40 source lines goes to the gatekeeper" 3 '^gatekeeper — [0-9]+ changed source lines > 40' "$ec" "$out"
git checkout -q -- . 2>/dev/null; printf 'export function add(a, b) {\n  return a + b\n}\n' > src/math.js
echo "export const x = 1" > src/b.js; echo "export const y = 1" > src/c.js
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: more than 2 source files goes to the gatekeeper" 3 '3 changed source files > 2' "$ec" "$out"
rm src/b.js src/c.js; mkdir -p src/auth && echo "export const ok = true" > src/auth/login.js
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: a risky path goes to the gatekeeper" 3 'risky path: src/auth/login.js \(SDLC_SECURITY_RE\)' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" checklists-for-diff 2>&1)"; ec=$?
check "checklists-for-diff adds security for a security path at LIGHT level" 0 ' security $' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" review self "x" 2>&1)"; ec=$?
check "review self is refused for a risky path" 3 'refused: this diff needs the gatekeeper' "$ec" "$out"
rm -r src/auth; mkdir -p app/src/main && echo "<manifest/>" > app/src/main/AndroidManifest.xml
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: AndroidManifest.xml goes to the gatekeeper" 3 'risky path: app/src/main/AndroidManifest.xml \(SDLC_SECURITY_RE\)' "$ec" "$out"
check "checklists-for-diff adds security for AndroidManifest.xml" 0 ' security $' 0 "$(bash "$CORE/bin/sdlc" checklists-for-diff 2>&1)"
echo 'SDLC_SECURITY_RE=off' >> ai-sdlc/sdlc.config.sh
check "SDLC_SECURITY_RE=off: no security checklist for it" 0 '^core $' 0 "$(bash "$CORE/bin/sdlc" checklists-for-diff 2>&1)"
grep -v SDLC_SECURITY_RE ai-sdlc/sdlc.config.sh > ai-sdlc/c.tmp && mv ai-sdlc/c.tmp ai-sdlc/sdlc.config.sh; rm -r app
check "checklists-for-diff: no security checklist for an ordinary file" 0 '^core $' 0 "$(bash "$CORE/bin/sdlc" checklists-for-diff 2>&1)"
mkdir -p ai-sdlc/specs
printf -- '---\nstatus: confirmed\nsource: recorded\npaths: src/math.js\n---\n# math\n- RULE add sums [user 2026-10-19]\n' > ai-sdlc/specs/math.md
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: a confirmed spec covering the change goes to the gatekeeper" 3 'a confirmed spec covers the change' "$ec" "$out
--- specs src/math.js:
$(bash "$CORE/bin/sdlc" specs src/math.js 2>&1)"
rm -r ai-sdlc/specs; mkdir -p ai-sdlc/tasks/s && echo "# Task s" > ai-sdlc/tasks/s/index.md
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: a FULL task goes to the gatekeeper" 3 'FULL task' "$ec" "$out"
rm -r ai-sdlc/tasks; echo 'SDLC_SELF_REVIEW="off"' >> ai-sdlc/sdlc.config.sh
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "SDLC_SELF_REVIEW=off sends every change to the gatekeeper" 3 'self-review is off' "$ec" "$out"
# after the gatekeeper's PASS only the change since it is measured (a follow-up tweak, a bot's nit); after a BLOCK the gatekeeper checks the fix
grep -v SDLC_SELF_REVIEW ai-sdlc/sdlc.config.sh > ai-sdlc/c.tmp && mv ai-sdlc/c.tmp ai-sdlc/sdlc.config.sh
for i in $(seq 1 60); do echo "export const w$i = $i"; done > src/big.js
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: a 60-line diff goes to the gatekeeper" 3 '^gatekeeper — [0-9]+ changed source lines > 40' "$ec" "$out"
bash "$CORE/bin/sdlc" gate --full --quiet >/dev/null 2>&1
bash "$CORE/bin/sdlc" diff --stat >/dev/null 2>&1
bash "$CORE/bin/sdlc" review mark PASS >/dev/null 2>&1
echo "export const w61 = 61" >> src/big.js
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: after the gatekeeper's PASS a small change is a self-review of that delta" 0 "^self — 1 changed line\(s\) in 1 source file\(s\) since the gatekeeper's PASS — review that delta: bash ai-sdlc/bin/sdlc diff --since-review" "$ec" "$out"
bash "$CORE/bin/sdlc" gate --full --quiet >/dev/null 2>&1
out="$(bash "$CORE/bin/sdlc" review self "w61 added as asked, nothing else changed" 2>&1)"; ec=$?
check "review self records the self-review of the delta" 0 "review recorded: SELF on feat/s \(1 changed line\(s\) in 1 source file\(s\) since the gatekeeper's PASS\)$" "$ec" "$out"
mkdir -p src/auth && echo "export const ok = true" > src/auth/login.js
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: a risky path since the PASS goes to the gatekeeper" 3 'risky path: src/auth/login.js' "$ec" "$out"
rm -r src/auth; for i in $(seq 62 110); do echo "export const w$i = $i"; done >> src/big.js
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: the changes since the PASS add up (50 lines > 40)" 3 "^gatekeeper — 50 changed lines since the gatekeeper's PASS > 40" "$ec" "$out"
bash "$CORE/bin/sdlc" diff --stat >/dev/null 2>&1
bash "$CORE/bin/sdlc" review mark BLOCK >/dev/null 2>&1
printf 'export const w1 = 1\n' > src/big.js
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: after a BLOCK the gatekeeper checks the fix, however small" 3 "^gatekeeper — the gatekeeper's last verdict on this branch is BLOCK" "$ec" "$out"

# /ai-sdlc:survey: placeholders it fills module by module, progress from the files, docs pointers shown as context
mkdir -p src/orders docs/orders && echo "export const o = 1" > src/orders/service.js
bash "$CORE/bin/sdlc" specs scaffold >/dev/null 2>&1
out="$(bash "$CORE/bin/sdlc" specs new backend-orders src/orders/ --survey --docs docs/orders/ 2>&1)"; ec=$?
check "specs new --survey creates a placeholder with its docs" 0 'created ai-sdlc/specs/backend-orders\.md  \(survey placeholder; covers: src/orders · docs: docs/orders\)' "$ec" "$out"
check "the placeholder is empty, from the survey, not surveyed yet" 0 '^status: empty source: survey paths: src/orders docs: docs/orders updated: [0-9-]+ surveyed: ---' 0 "$(sed -n 2,8p ai-sdlc/specs/backend-orders.md | tr '\n' ' ')"
out="$(bash "$CORE/bin/sdlc" specs new plain src/plain 2>&1)"; ec=$?
check "specs new without --survey stays a recorded draft with an empty docs line" 0 '^status: draft source: recorded paths: src/plain docs: updated' 0 "$(sed -n 2,6p ai-sdlc/specs/plain.md | tr '\n' ' ')"
out="$(bash "$CORE/bin/sdlc" specs survey 2>&1)"; ec=$?
check "specs survey lists the todo module" 0 'todo -          empty     ai-sdlc/specs/backend-orders\.md  covers: src/orders · docs: docs/orders.*survey: 0 done · 1 todo' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
out="$(bash "$CORE/bin/sdlc" specs src/orders/service.js 2>&1)"; ec=$?
check "daily work ignores a placeholder not researched yet" 0 'no spec covers these paths yet' "$ec" "$out"
sed -i.bak -e 's/^status: empty/status: draft/' -e 's/^surveyed:$/surveyed: 2026-11-19/' ai-sdlc/specs/backend-orders.md && rm -f ai-sdlc/specs/backend-orders.md.bak
out="$(bash "$CORE/bin/sdlc" specs survey 2>&1)"; ec=$?
check "specs survey: done once the surveyor wrote it" 0 'done 2026-11-19 draft     ai-sdlc/specs/backend-orders\.md.*survey: 1 done · 0 todo' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
out="$(bash "$CORE/bin/sdlc" specs src/orders/service.js 2>&1)"; ec=$?
check "specs <paths> names the docs as context, not the truth" 0 'ai-sdlc/specs/backend-orders\.md  \[draft\]  covers: src/orders     docs \(more context where the code is unclear — not the truth\): docs/orders' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
out="$(bash "$CORE/bin/sdlc" specs src/ 2>&1)"; ec=$?
check "specs <folder> lists the specs whose paths lie inside it (an audit asks per folder)" 0 'ai-sdlc/specs/backend-orders\.md  \[draft\]  covers: src/orders' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" specs . 2>&1)"; ec=$?
check "specs . lists every researched spec" 0 'ai-sdlc/specs/backend-orders\.md  \[draft\]' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" specs lib 2>&1)"; ec=$?
check "specs <folder> with no spec inside says so" 0 'no spec covers these paths yet' "$ec" "$out"
rm -rf ai-sdlc/specs src/orders docs

# ── G5 proof: the branch's new and changed unit tests run on the merge-base code; passing there too ⇒ WARN · G1: .only FAILs, a skip WARNs ──
PR_="$T/proof"; mkdir -p "$PR_/web/src" "$PR_/ai-sdlc" && cd "$PR_" && git init -q -b main . && git config user.email t@t && git config user.name t
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="web"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
SDLC_SUITE_BUDGET=off
APP_web_DIR=web
APP_web_SRC_RE='\.ts$'
APP_web_TEST='bash fakejest.sh'
APP_web_TEST_PARSER='jest'
APP_web_TEST_RE='\.spec\.ts$'
CFG
printf 'ai-sdlc/.state/\n' > .gitignore
cp "$R/web/fakejest.sh" web/
echo "export const a = 1" > web/src/a.ts; echo "it('a', () => {})" > web/src/a.spec.ts
echo "src/fix.spec.ts|fix › rounds down" > web/failing.txt   # on main the behavior is missing: the branch's test for it fails there
git add -A && git commit -qm base && git checkout -qb feat/proof
: > web/failing.txt; echo "export const fix = 1" > web/src/fix.ts
printf "it('rounds down', () => { expect(fix).toBe(1) })\n" > web/src/fix.spec.ts
gate --full --no-cache
check "G5 proof: a new test that fails on the merge base catches the change" 0 'OK \]   G5 \(web\): 1 new or changed test file\(s\) fail on main — they catch this change' "$ec" "$out"
printf "it('adds', () => { expect(1).toBe(1) })\n" > web/src/weak.spec.ts; printf "// a note, no test\n" >> web/src/a.spec.ts
gate --full --no-cache
check "G5 proof: a new test that passes on the merge base too WARNs, naming only that file" 0 'WARN \] G5 \(web\): new or changed test file\(s\) pass on main too — they cannot fail for this change: src/weak\.spec\.ts \(a refactor' "$ec" "$out"
check "G5 proof: the base ran the branch's test files that add a test or an assertion" 0 '^src/fix\.spec\.ts src/weak\.spec\.ts$' 0 "$(tail -1 "$RAN_LOG")"
gate --full
check "G5 proof: the same test files are not run on the base again" 0 'pass on main too .* — cached: measured at [0-9:]+ on these test files' "$ec" "$out"
printf "APP_web_TEST_PROOF=off\n" >> ai-sdlc/sdlc.config.sh
gate --full --no-cache
if printf '%s\n' "$out" | grep -q 'G5 (web): .*on main'; then echo "FAIL  APP_<id>_TEST_PROOF=off still ran the proof"; rc=1; else echo "PASS  APP_<id>_TEST_PROOF=off skips the proof"; fi
printf "it.only('focus', () => {})\n" >> web/src/weak.spec.ts
gate --fast --quiet
check "G1 a focused test FAILs, naming file and line" 1 "FAIL \] G1: a focused test runs alone and silently drops every other test .*↳ web/src/weak\.spec\.ts:2  it\.only\('focus'" "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
printf "it('adds', () => { expect(1).toBe(1) })\n" > web/src/weak.spec.ts
printf "it.skip('later', () => {})\ntest.skip(process.env.CI === 'true', 'local only')\n" > web/src/skip.spec.ts
gate --fast --quiet
check "G1 a skip put on a declared test WARNs, naming file and line" 0 "WARN \] G1: test\(s\) skipped by this change .*↳ web/src/skip\.spec\.ts:1  it\.skip\('later'" "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
if printf '%s\n' "$out" | grep -q 'skip.spec.ts:2'; then echo "FAIL  G1 listed a runtime skip with a condition"; rc=1; else echo "PASS  G1 leaves a runtime skip with a condition alone"; fi

# ── G5 suite budget: the gate measures each whole suite and runs it whole while it fits SDLC_SUITE_BUDGET ──────────
B="$T/budget"; mkdir -p "$B/src" "$B/ai-sdlc" && cd "$B" && git init -q -b main . && git config user.email t@t && git config user.name t
printf 'ai-sdlc/\n' > .git/info/exclude
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="app"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
APP_app_DIR=.
APP_app_SRC_RE='\.js$'
APP_app_TEST_RE='\.test\.js$'
APP_app_TEST='bash t.sh'
APP_app_TEST_PARSER='jest'
APP_app_TEST_SCOPED='bash t.sh --related {files}'
CFG
cat > t.sh <<'EOF'
[ -n "${RAN_LOG:-}" ] && printf '%s\n' "$*" >> "$RAN_LOG"
echo "Test Suites: 0 failed, 1 passed, 1 total"; echo "Tests:       0 failed, 2 passed, 2 total"
EOF
echo "export const one = 1" > src/one.js && git add -A && git commit -qm base && git checkout -qb feat/b
gate() { : > "$RAN_LOG"; out="$(bash "$CORE/gate/sdlc-gate.sh" "$@" 2>&1)"; ec=$?; }
echo "export const two = 2" >> src/one.js
gate --full --no-cache
check "budget: a suite never measured runs whole once" 0 'G5 \(app · whole suite: suite time not measured yet\)' "$ec" "$out"
check "budget: the whole run records the suite time" 0 '^[0-9]+ [0-9]+$' 0 "$(cat ai-sdlc/.state/suite-time-app)"
gate --full --no-cache
check "budget: a suite within the budget runs whole at every --full" 0 'G5 \(app · whole suite: suite takes [0-9]+s, budget 300s\)' "$ec" "$out"
check "budget: a whole-suite pass is remembered as whole suites (rank 4)" 0 '^[0-9a-f]+ 4 [0-9]+$' 0 "$(cat ai-sdlc/.state/last-green-tree)"
echo "900 0" > ai-sdlc/.state/suite-time-app
gate --full --no-cache
check "budget: a slower suite runs the related tests and says why" 0 'G5 \(app · related tests — whole suite 900s > budget 300s; --all-tests when this change needs it\)' "$ec" "$out"
check "budget: the related run gets the changed files" 0 '^--related src/one.js$' 0 "$(cat "$RAN_LOG")"
check "budget: a related-tests pass is remembered as rank 3" 0 '^[0-9a-f]+ 3 [0-9]+$' 0 "$(cat ai-sdlc/.state/last-green-tree)"
gate --full --all-tests
gate --full
check "a cached --full after a whole-suite pass keeps rank 4" 0 'cached' "$ec" "$out"
check "the cached run records the remembered rank, not the requested one" 0 '^[0-9a-f]+ 4 [0-9]+$' 0 "$(cat ai-sdlc/.state/last-green-tree)"
echo "900 0" > ai-sdlc/.state/suite-time-app
mkdir -p ai-sdlc/specs
printf -- '---\nstatus: confirmed\nsource: recorded\npaths: src/one.js\n---\n# one\n- RULE one is one [user 2026-10-20]\n' > ai-sdlc/specs/one.md
echo "export const three = 3" >> src/one.js
gate --full --no-cache
check "budget: a slow suite still runs whole when a confirmed spec covers the change" 0 'G5 \(app · whole suite: confirmed spec ai-sdlc/specs/one.md covers the change\)' "$ec" "$out"
rm -r ai-sdlc/specs; echo "SDLC_SUITE_BUDGET=off" >> ai-sdlc/sdlc.config.sh; rm -f ai-sdlc/.state/suite-time-app
gate --full --no-cache
check "SDLC_SUITE_BUDGET=off: related tests, no measuring run" 0 'G5 \(app · related tests\): ' "$ec" "$out"

# ── sdlc ready: tests and review must have measured exactly this code (pre-push and create-pr ask it) ──────────
D="$T/ready"; mkdir -p "$D/src" "$D/ai-sdlc" && cd "$D" && git init -q -b main . && git config user.email t@t && git config user.name t
printf 'ai-sdlc/\n' > .git/info/exclude
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="app"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
APP_app_DIR=.
APP_app_SRC_RE='\.js$'
APP_app_TEST='true'
CFG
echo "export const one = 1" > src/one.js && echo "# readme" > README.md && git add -A && git commit -qm base && git checkout -qb feat/r
sdlc() { out="$(bash "$CORE/bin/sdlc" "$@" 2>&1)"; ec=$?; }
echo "# more" >> README.md
sdlc ready
check "ready: no source change is ready" 0 'ready: +yes — no source file changed' "$ec" "$out"
git checkout -q -- README.md; echo "export const two = 2" >> src/one.js
sdlc ready
check "ready: code with no gate and no review is not ready" 1 'no green gate --full on this code.*' "$ec" "$out"
check "ready: says what is missing for the review" 1 'review: +none on this code ⇒ .*review tier' "$ec" "$out"
bash "$CORE/bin/sdlc" gate --full --quiet >/dev/null 2>&1
sdlc ready
check "ready: a green gate without a review is not ready" 1 'tests: +green gate --full on this code .*whole suites' "$ec" "$out"
bash "$CORE/bin/sdlc" diff --stat >/dev/null 2>&1
sdlc review mark BLOCK
check "review mark BLOCK counts the round" 0 'round 1 of 3' "$ec" "$out"
bash "$CORE/bin/sdlc" review mark BLOCK >/dev/null 2>&1   # the SubagentStop hook records the same review again
sdlc ready
check "ready: a BLOCK is not ready, and the same review is one round" 1 'review: +BLOCK on this code .*round 1 of 3' "$ec" "$out"
sdlc review mark PASS
sdlc ready
check "ready: green gate + PASS on this code is ready" 0 'ready: +yes$' "$ec" "$out"
git add -A && git commit -qm two && echo "export const wip = 1" >> src/one.js
sdlc ready
check "ready: code edited after the review is not ready" 1 'ready: +NO' "$ec" "$out"
sdlc ready --head
check "ready --head: the committed code is what a push sends — ready" 0 'ready: +yes$' "$ec" "$out"
git checkout -q -- src/one.js
mkdir -p ai-sdlc/tasks/r && echo "# Task r" > ai-sdlc/tasks/r/index.md
echo "APP_app_TEST_SCOPED='true {files}'" >> ai-sdlc/sdlc.config.sh; echo "SDLC_SUITE_BUDGET=off" >> ai-sdlc/sdlc.config.sh
bash "$CORE/bin/sdlc" gate --full --quiet --no-cache >/dev/null 2>&1
sdlc ready
check "ready: a FULL task with related tests only is not ready" 1 'related tests only — a FULL task needs whole suites' "$ec" "$out"
rm -r ai-sdlc/tasks
for i in 2 3; do echo "export const r$i = $i" >> src/one.js; bash "$CORE/bin/sdlc" diff --stat >/dev/null 2>&1; sdlc review mark BLOCK; done
check "review mark: the third BLOCK on a branch hits the limit" 0 'review limit: 3 BLOCK rounds .*NEEDS_HUMAN review-limit' "$ec" "$out"
sdlc review status
check "review status shows the rounds" 0 'gatekeeper BLOCK rounds on this branch: 3 of 3' "$ec" "$out"
bash "$CORE/bin/sdlc" install-git-hooks >/dev/null 2>&1
mkdir -p ai-sdlc/bin && cp "$CORE/templates/project/sdlc-shim" ai-sdlc/bin/sdlc && echo "SDLC_CORE=\"$CORE\"" >> ai-sdlc/sdlc.config.sh   # as init writes it
check "install-git-hooks: pre-push asks sdlc ready" 0 'sdlc" ready --push' 0 "$(cat .git/hooks/pre-push)"
out="$(bash .git/hooks/pre-push 2>&1)"; ec=$?
check "pre-push hook refuses unverified code and names the human bypass" 1 'ready: +NO.*' "$ec" "$out"
check "pre-push hook names the human bypass" 1 'SKIP_SDLC_GATE=1 git push' "$ec" "$out"
sdlc doctor
check "doctor: the new pre-push hook is installed" 0 'git hook pre-push: installed' "$ec" "$out"
printf '#!/usr/bin/env bash\nexec bash ai-sdlc/bin/sdlc gate --prepush --quiet\n' > .git/hooks/pre-push
sdlc doctor
check "doctor: an old pre-push hook is outdated" 0 'git hook pre-push: outdated' "$ec" "$out"
# Versions: the core's own, and the plugin Claude Code installed for this project (read from a fake config dir).
cv="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$CORE/.claude-plugin/plugin.json")"
here="$(git rev-parse --show-toplevel)"; export CLAUDE_CONFIG_DIR="$T/claude-cfg"; mkdir -p "$CLAUDE_CONFIG_DIR/plugins"
plugins() { printf '{"version": 2, "plugins": {"ai-sdlc@mp": [%s]}}' "$1" > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"; }
sdlc doctor
check "doctor: the core's version" 0 "core: .* · ${cv//./\\.}" "$ec" "$out"
check "doctor: no Claude Code plugin list" 0 'plugin: +unknown \(no Claude Code plugin list\)' "$ec" "$out"
plugins "{\"scope\": \"local\", \"projectPath\": \"$here\", \"version\": \"$cv\"}"
sdlc doctor
check "doctor: the installed plugin is the core's version" 0 "plugin: +ai-sdlc@mp ${cv//./\\.} \(local\) · same as the core" "$ec" "$out"
plugins "{\"scope\": \"local\", \"projectPath\": \"$here\", \"version\": \"0.0.1\"}"
sdlc doctor
check "doctor: an older plugin names the update" 0 "plugin: +ai-sdlc@mp 0\.0\.1 \(local\) ≠ core .*claude plugin update ai-sdlc@mp --scope local" "$ec" "$out"
plugins "{\"scope\": \"local\", \"projectPath\": \"/elsewhere\", \"version\": \"0.0.1\"}, {\"scope\": \"user\", \"version\": \"999.0.0\"}"
sdlc doctor
check "doctor: a user-wide plugin newer than the core names the core pull" 0 "plugin: +ai-sdlc@mp 999\.0\.0 \(user\) ≠ core .*git -C .* pull" "$ec" "$out"
plugins "{\"scope\": \"local\", \"projectPath\": \"/elsewhere\", \"version\": \"$cv\"}"
sdlc doctor
check "doctor: installed only for another project" 0 'plugin: +not installed for this project \(claude plugin install ai-sdlc@ai-sdlc-custom --scope local\)' "$ec" "$out"
unset CLAUDE_CONFIG_DIR
sdlc upgrade
check "upgrade: names an old pre-push hook" 0 'pre-push hook predates 0.14' "$ec" "$out"
sdlc status
check "status shows the suite policy per app" 0 'tests: +app: related tests unless a whole-suite signal' "$ec" "$out"
check "status shows whether the branch is ready" 0 'ready: +NO \(sdlc ready\)' "$ec" "$out"

# ── G8 android pack: Room schemas of an app at the repo root (APP_<id>_DIR=".") ──────────────────────────────────
A="$T/android"; mkdir -p "$A/ai-sdlc" "$A/app/schemas/db" && cd "$A" && git init -q -b main . && git config user.email t@t && git config user.name t
printf 'ai-sdlc/\n' > .git/info/exclude
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="android"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
APP_android_DIR=.
APP_android_PACKS=android
CFG
printf '#!/bin/sh\n' > gradlew && chmod +x gradlew && echo 'sdk.dir=/sdk' > local.properties
echo '{"version":1}' > app/schemas/db/1.json && git add -A && git commit -qm base && git checkout -qb feat/s
echo '{"version":1,"x":2}' > app/schemas/db/1.json
out="$(JAVA_HOME=/jdk bash "$CORE/gate/sdlc-gate.sh" --fast --quiet 2>&1)"; ec=$?
check "G8: an edited released Room schema of an app at the repo root FAILs" 1 'G8 \(android\): exported DB schema of a released version edited: app/schemas/db/1\.json' "$ec" "$out"
git checkout -q -- app/schemas/db/1.json && echo '{"version":2}' > app/schemas/db/2.json
out="$(JAVA_HOME=/jdk bash "$CORE/gate/sdlc-gate.sh" --fast 2>&1)"; ec=$?
check "G8: a new schema version is not an edit" 0 'G8 \(android\): no released DB schema edited' "$ec" "$out"

# ── G3: compiler-style linters (SwiftLint "path:line:col: error:"), compared with the merge base; unreadable output fails ──
L="$T/lint"; mkdir -p "$L/ai-sdlc" "$L/src" && cd "$L" && git init -q -b main . && git config user.email t@t && git config user.name t
printf 'ai-sdlc/\n' > .git/info/exclude
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="ios"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
APP_ios_DIR=.
APP_ios_SRC_RE='\.swift$'
APP_ios_LINT='./swiftlint lint --quiet {files}'
CFG
# A fake SwiftLint: each line holding BAD is an error, MEH a warning; exits 2 only on errors; --use-stdin lints stdin as "<nopath>".
cat > swiftlint <<'SH'
#!/usr/bin/env bash
stdin=0; files=""
for a in "$@"; do case "$a" in lint|--quiet) ;; --use-stdin) stdin=1 ;; *) files="$files $a" ;; esac; done
rows() { awk -v p="$1" '/BAD/ {print p ":" NR ":1: error: Bad Violation (bad)"} /MEH/ {print p ":" NR ":1: warning: Meh Violation (meh)"}'; }
if [ "$stdin" = 1 ]; then out="$(rows '<nopath>')"; else out="$(for f in $files; do rows "$f" < "$f"; done)"; fi
[ -n "$out" ] && printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q ': error: ' && exit 2; exit 0
SH
chmod +x swiftlint
printf 'let a = 1 // BAD\n' > src/old.swift && git add -A && git commit -qm base && git checkout -qb feat/l
printf 'let a = 1 // BAD\nlet b = 2 // MEH\n' > src/old.swift
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --quiet 2>&1)"; ec=$?
check "G3: a SwiftLint error already at the base is a WARN (stdin command derived)" 0 'G3 \(ios\): lint errors in changed files, none added.*src/old\.swift\(1 errors\)' "$ec" "$out"
printf 'let a = 1 // BAD\nlet c = 3 // BAD\n' > src/old.swift
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --quiet 2>&1)"; ec=$?
check "G3: a SwiftLint error the branch adds FAILs" 1 'G3 \(ios\): lint errors ADDED by this change: src/old\.swift\(1 -> 2 errors\)' "$ec" "$out"
printf 'let d = 4 // BAD\n' > src/new.swift; git checkout -q -- src/old.swift
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --quiet 2>&1)"; ec=$?
check "G3: a new file with a SwiftLint error FAILs" 1 'lint errors ADDED by this change: src/new\.swift\(0 -> 1 errors\)' "$ec" "$out"
rm -f src/new.swift
printf '#!/bin/sh\necho "something is off"; exit 1\n' > weird && chmod +x weird
printf "APP_ios_LINT='./weird {files}'\nAPP_ios_LINT_STDIN='./weird'\n" >> ai-sdlc/sdlc.config.sh
echo '// touched' >> src/old.swift
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --quiet 2>&1)"; ec=$?
check "G3: a failing linter whose output cannot be counted FAILs (never read as clean)" 1 'src/old\.swift\(linter exited 1 but printed no error line G3 can count' "$ec" "$out"

# ── sdlc baseline init: the first baseline is measured by the tools; debt only with --accept; existing keys never move ──
B="$T/baseline"; mkdir -p "$B/ai-sdlc" && cd "$B" && git init -q -b main . && git config user.email t@t && git config user.name t
printf 'ai-sdlc/\n' > .git/info/exclude
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="app"
SDLC_BASE_BRANCH=main
SDLC_E2E=off
APP_app_DIR=.
APP_app_TYPECHECK='cat errors.txt; test ! -s errors.txt'
APP_app_TYPECHECK_ERR_RE='error TS[0-9]+'
APP_app_TEST='./fakejest'
APP_app_TEST_PARSER=jest
CFG
cat > fakejest <<'SH'
#!/bin/sh
f="$(grep -c . failing.txt 2>/dev/null)"; f="${f:-0}"
if [ "$f" -gt 0 ]; then echo "Test Suites: $f failed, 2 total"; echo "Tests:       $f failed, 5 passed, $((f + 5)) total"; exit 1; fi
echo "Test Suites: 2 passed, 2 total"; echo "Tests:       5 passed, 5 total"
SH
chmod +x fakejest && : > errors.txt && git add -A && git commit -qm base
bl() { cat ai-sdlc/baseline.env 2>/dev/null | grep -v '^#' | sort | tr '\n' ' '; }
sdlc baseline init
check "baseline init: a clean project gets 0 / 0 / its passed count" 0 'baseline: BASELINE_TEST_FAILED_app=0' "$ec" "$out"
check "baseline init: the written keys" 0 '.' 0 "$(bl | grep -E '^BASELINE_TEST_FAILED_app=0 BASELINE_TEST_PASSED_app=5 BASELINE_TYPECHECK_app=0 $')"
check "baseline init: the whole suite was timed for G5" 0 '^[0-9]+ [0-9]+$' 0 "$(cat ai-sdlc/.state/suite-time-app)"
check "baseline init: logged as measured" 0 '\|agent\|baseline init on main@.*measured clean' 0 "$(cat ai-sdlc/decisions.log)"
echo "src/a.ts(1,1): error TS2304: x" > errors.txt
sdlc baseline init
check "baseline init: keys already there are never changed" 0 'BASELINE_TYPECHECK_app=0 kept.*Nothing to write' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
check "baseline init: the file is untouched" 0 'BASELINE_TYPECHECK_app=0 $' 0 "$(bl)"
rm ai-sdlc/baseline.env; printf 'a > fails\n' > failing.txt
sdlc baseline init
check "baseline init: existing debt is not written without --accept" 1 'Not written — existing debt is the user.s call: BASELINE_TYPECHECK_app=1 BASELINE_TEST_FAILED_app=1' "$ec" "$out"
check "baseline init: the type error line is shown before anything is recorded" 1 '↳ src/a\.ts\(1,1\): error TS2304' "$ec" "$out"
check "baseline init: the clean key (passed floor) is still written" 0 '^BASELINE_TEST_PASSED_app=5 $' 0 "$(bl)"
sdlc baseline init --accept
check "baseline init --accept: the user's call writes the debt" 0 'baseline: BASELINE_TYPECHECK_app=1' "$ec" "$out"
check "baseline init --accept: all keys" 0 '^BASELINE_TEST_FAILED_app=1 BASELINE_TEST_PASSED_app=5 BASELINE_TYPECHECK_app=1 $' 0 "$(bl)"
check "baseline init --accept: logged as the user's decision" 0 '\|user\|baseline init on main@.*existing debt accepted: BASELINE_TYPECHECK_app=1' 0 "$(cat ai-sdlc/decisions.log)"
sdlc baseline show
check "baseline show: keys and suite time per app" 0 'app +TYPECHECK=1 TEST_FAILED=1 TEST_PASSED=5 · whole suite [0-9]+s' "$ec" "$out"
rm ai-sdlc/baseline.env; echo '{}' > package.json; printf 'APP_app_PACKS=node\n' >> ai-sdlc/sdlc.config.sh
sdlc baseline init
check "baseline init: G0 red ⇒ nothing measured, nothing written" 1 'G0 is red: fix the environment.*nothing written' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
[ -f ai-sdlc/baseline.env ] && { echo "FAIL  baseline init wrote a file while G0 was red"; rc=1; }
out="$(bash "$CORE/gate/sdlc-gate.sh" --full --quiet --no-cache 2>&1)"; ec=$?
check "G0 red ⇒ the gate stops: nothing is measured on a broken environment" 1 'G0 is red: G1–G12 were not run.*GATE RED \(1\): the environment \(G0\)' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
if printf '%s\n' "$out" | grep -qE '\] G([1-9]|1[0-2])[ :]'; then echo "FAIL  the gate ran checks after a red G0:"; printf '%s\n' "$out" | sed 's/^/      /'; rc=1
else echo "PASS  no check runs after a red G0"; fi
# The gate's ratchet sets a missing typecheck baseline only at 0: errors above it are debt, written by the user's --accept / --reset-baseline.
grep -v 'APP_app_PACKS' ai-sdlc/sdlc.config.sh > ai-sdlc/c.tmp && mv ai-sdlc/c.tmp ai-sdlc/sdlc.config.sh; rm -f package.json failing.txt
git add -A && git commit -qm "base 2" && git checkout -qb feat/b
echo "export const b = 1" > b.ts && echo "src/a.ts(1,1): error TS2304: x" > errors.txt
out="$(bash "$CORE/gate/sdlc-gate.sh" --prepush --quiet --no-cache --update-baseline 2>&1)"; ec=$?
check "G4 --update-baseline does not write a missing baseline above 0" 0 'G4 \(app\): no baseline \(measured 1\) ⇒ bash ai-sdlc/bin/sdlc baseline init \(above 0 it records the debt only with --accept' "$ec" "$out"
[ -f ai-sdlc/baseline.env ] && { echo "FAIL  G4 --update-baseline wrote a missing baseline above 0"; rc=1; }
: > errors.txt
out="$(bash "$CORE/gate/sdlc-gate.sh" --prepush --quiet --no-cache --update-baseline 2>&1)"; ec=$?
check "G4 --update-baseline sets a missing baseline measured at 0" 0 'baseline: BASELINE_TYPECHECK_app=0' "$ec" "$out"
sdlc doctor
check "doctor: names the baseline keys still missing" 0 'baseline: missing BASELINE_TEST_FAILED_app BASELINE_TEST_PASSED_app ⇒ bash ai-sdlc/bin/sdlc baseline init' "$ec" "$out"
bash "$CORE/bin/sdlc" baseline init >/dev/null 2>&1
sdlc doctor
check "doctor: a complete baseline" 0 'baseline: complete' "$ec" "$out"

# ── G12 TEST SPEED: the changed unit-test files, one at a time, against APP_<id>_TEST_SLOW_MS (a fake npx writes the JSON duration report) ──
S="$T/speed"; mkdir -p "$S/ai-sdlc" "$S/web/src" "$T/speedbin" && cd "$S" && git init -q -b main . && git config user.email t@t && git config user.name t
printf 'ai-sdlc/\n' > .git/info/exclude
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="web"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
SDLC_SUITE_BUDGET=off
APP_web_DIR=web
APP_web_SRC_RE='\.ts$'
APP_web_TEST='npx vitest run'
APP_web_TEST_PARSER='vitest'
APP_web_TEST_RE='\.(test|spec)\.ts$'
APP_web_INT_RE='\.int\.test\.ts$'
APP_web_E2E_RE='\.e2e\.spec\.ts$'
CFG
# The fake runner: a plain run prints a passing summary; with --outputFile it writes a vitest/jest-style JSON report whose
# per-test durations come from web/durations.txt ("file|test|ms", app-relative).
cat > "$T/speedbin/npx" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$NPX_LOG"
tool="$1"; shift; out=""; files=""
for a in "$@"; do case "$a" in --outputFile=*) out="${a#--outputFile=}" ;; -*|run) ;; *) files="$files $a" ;; esac; done
if [ -z "$out" ]; then
  if [ "$tool" = jest ]; then printf 'Test Suites: 1 passed, 1 total\nTests:       2 passed, 2 total\n'; else printf ' Test Files  1 passed (1)\n      Tests  2 passed (2)\n'; fi
  exit 0
fi
python3 - "$out" "$PWD" $files <<'PY'
import json, os, sys
out, cwd, files = sys.argv[1], sys.argv[2], sys.argv[3:]
rows = [l.rstrip("\n").split("|") for l in open(os.path.join(cwd, "durations.txt")) if l.count("|") == 2]
res = [{"name": os.path.join(cwd, f), "assertionResults": [{"title": t, "fullName": "suite " + t, "status": "passed", "duration": float(ms)}
        for (ff, t, ms) in rows if ff == f]} for f in files]
json.dump({"testResults": res}, open(out, "w"))
PY
SH
chmod +x "$T/speedbin/npx"; export NPX_LOG="$T/npx.log"
printf 'src/fast.test.ts|a|40\nsrc/fast.test.ts|b|60\nsrc/old.test.ts|a|100\n' > web/durations.txt
for f in fast old; do echo "// @base" > "web/src/$f.test.ts"; done
git add -A && git commit -qm base && git checkout -qb feat/speed
sgate() { : > "$NPX_LOG"; out="$(PATH="$T/speedbin:$PATH" bash "$CORE/gate/sdlc-gate.sh" "$@" 2>&1)"; ec=$?; }
echo "// @speed" > web/src/fast.test.ts; echo "// @speed" > web/src/flow.e2e.spec.ts; echo "// @speed" > web/src/api.int.test.ts
sgate --full --no-cache
check "G12 a changed test file within the budget is OK" 0 'G12 \(web\): 1 changed test file\(s\) within 300 ms/test \(local serial measurement' "$ec" "$out"
check "G12 runs vitest one file at a time with a JSON report" 0 '^vitest run --no-file-parallelism --reporter=json --outputFile=/[^ ]+ src/fast\.test\.ts$' 0 "$(cat "$NPX_LOG")"
not_measured="$(grep -E 'flow\.e2e|api\.int' "$NPX_LOG" | grep -c 'outputFile' || true)"
check "G12 leaves e2e and integration specs out" 0 '^0$' 0 "$not_measured"
echo "// @speed" > web/src/old.test.ts
printf 'src/fast.test.ts|a|40\nsrc/old.test.ts|renders the list|400\nsrc/old.test.ts|filters by name|500\nsrc/old.test.ts|opens the dialog|300\nsrc/old.test.ts|empty state|100\n' > web/durations.txt
sgate --full --no-cache --quiet
check "G12 a changed file over the budget WARNs with its numbers" 0 'WARN \] G12 \(web\): web/src/old\.test\.ts averages 325 ms/test over 4 test\(s\) > budget 300 ms' "$ec" "$out"
check "G12 names the 3 slowest tests" 0 'slowest: "suite filters by name" 500 ms · "suite renders the list" 400 ms · "suite opens the dialog" 300 ms' "$ec" "$out"
check "G12 says it is a local serial measurement" 0 'local serial measurement; CI is usually several times slower' "$ec" "$out"
check "G12 points at the expensive parts" 0 '↳ find the expensive part before EDGE' "$ec" "$out"
sgate --full --quiet; sgate --full --quiet
check "G12 identical code: the remembered result, its WARN included" 0 'G12 \(web\): web/src/old\.test\.ts averages 325 .* — cached: measured at [0-9:]+ on this exact code' "$ec" "$out"
check "G12 a cached result runs nothing" 0 '^$' 0 "$(cat "$NPX_LOG")"
echo "// @speed" > web/src/new.test.ts
printf 'src/new.test.ts|loads|700\nsrc/new.test.ts|saves|900\n' >> web/durations.txt
sgate --full --no-cache --quiet
check "G12 a new file over twice the budget FAILs" 1 'FAIL \] G12 \(web\): web/src/new\.test\.ts is new and averages 800 ms/test over 2 test\(s\) > 2× budget 300 ms' "$ec" "$out"
sgate --full --quiet
check "G12 a FAIL is never remembered" 1 'G12 \(web\): web/src/new\.test\.ts is new' "$ec" "$out"
check "G12 measures a failed result again" 1 'outputFile' 1 "$(cat "$NPX_LOG")"
printf 'src/old.test.ts|a|100\nsrc/new.test.ts|loads|400\nsrc/new.test.ts|saves|500\n' > web/durations.txt
sgate --full --no-cache --quiet
check "G12 a new file over the budget but under twice it WARNs" 0 'WARN \] G12 \(web\): web/src/new\.test\.ts averages 450 ms/test .* \(new file: FAIL above 600\)' "$ec" "$out"
echo "APP_web_TEST_SLOW_MS=500" >> ai-sdlc/sdlc.config.sh
sgate --full --no-cache --quiet
check "G12 APP_<id>_TEST_SLOW_MS sets the budget" 0 'GATE GREEN \(0 warning' "$ec" "$out"
echo "APP_web_TEST_SLOW_MS=off" >> ai-sdlc/sdlc.config.sh
sgate --full --no-cache
check "G12 APP_<id>_TEST_SLOW_MS=off measures nothing" 0 'SKIP \] G12 \(web\): off' "$ec" "$out"
if grep -q outputFile "$NPX_LOG"; then echo "FAIL  G12 off ran a timed run"; rc=1; else echo "PASS  G12 off runs no timed run"; fi
grep -v 'TEST_SLOW_MS' ai-sdlc/sdlc.config.sh > ai-sdlc/c.tmp && mv ai-sdlc/c.tmp ai-sdlc/sdlc.config.sh
sgate --fast
check "G12 does not run in --fast" 0 'SKIP \] G12: runs in --full only' "$ec" "$out"
printf "APP_web_TEST_PARSER='exit'\n" >> ai-sdlc/sdlc.config.sh
sgate --full --no-cache
check "G12 a runner without a duration report is skipped and says so" 0 'G12 \(web\): no duration report for exit — APP_web_TEST_TIMED can name a command' "$ec" "$out"
check "G12 the skip names the JUnit XML route (xcbeautify)" 0 'APP_web_TEST_TIMED_FORMAT=junit-xml for any tool writing JUnit XML, e\.g\. xcbeautify --report junit' "$ec" "$out"
printf "APP_web_TEST_TIMED='npx vitest run --custom --outputFile={out} {files}'\n" >> ai-sdlc/sdlc.config.sh
sgate --full --no-cache
check "G12 APP_<id>_TEST_TIMED serves any runner ({files}, {out})" 0 '^vitest run --custom --outputFile=/[^ ]+ src/' 0 "$(grep custom "$NPX_LOG")"
check "G12 a TEST_TIMED with no format is read as jest-json" 0 'G12 \(web\): web/src/new\.test\.ts averages 450 ms/test' "$ec" "$out"
printf "APP_web_TEST_TIMED_FORMAT='tap'\n" >> ai-sdlc/sdlc.config.sh
sgate --full --no-cache --quiet
check "G12 an unknown report format WARNs and says which it reads" 0 "WARN \] G12 \(web\): APP_web_TEST_TIMED_FORMAT='tap' is not a report format G12 reads \(jest-json, flutter-json, junit-xml\) — nothing measured" "$ec" "$out"
if grep -q custom "$NPX_LOG"; then echo "FAIL  G12 ran a command whose report it cannot read"; rc=1; else echo "PASS  G12 runs nothing for an unknown format"; fi
grep -v -e 'TEST_PARSER=' -e 'TEST_TIMED=' -e 'TEST_TIMED_FORMAT=' -e "TEST='" ai-sdlc/sdlc.config.sh > ai-sdlc/c.tmp && mv ai-sdlc/c.tmp ai-sdlc/sdlc.config.sh
printf "APP_web_TEST='npx jest'\nAPP_web_TEST_PARSER='jest'\n" >> ai-sdlc/sdlc.config.sh
sgate --full --no-cache
check "G12 jest runs in band with a JSON report" 0 '^jest --runInBand --json --outputFile=/[^ ]+ src/' 0 "$(grep outputFile "$NPX_LOG")"
check "G12 jest: the same judgement" 0 'G12 \(web\): web/src/new\.test\.ts averages 450 ms/test' "$ec" "$out"
printf "APP_web_TEST='false'\n" >> ai-sdlc/sdlc.config.sh
sgate --full --no-cache
check "G12 measures nothing while G5 is red for the app" 1 'G12 \(web\): not measured — G5 is red for web' "$ec" "$out"

# ── G12 for Flutter: the flutter test JSON event stream (a fake flutter writes it; hidden and skipped tests must not count) ──
F="$T/fspeed"; mkdir -p "$F/ai-sdlc" "$F/test/a" "$F/lib" "$T/flutterbin" && cd "$F" && git init -q -b main . && git config user.email t@t && git config user.name t
printf 'ai-sdlc/\n' > .git/info/exclude
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="app"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
SDLC_SUITE_BUDGET=off
APP_app_DIR="."
APP_app_SRC_RE='^(lib|test)/.*\.dart$'
APP_app_TEST='flutter test'
APP_app_TEST_PARSER='flutter'
APP_app_TEST_RE='^test/.*_test\.dart$'
CFG
# A plain run prints a passing summary. With --file-reporter json:<file> it writes the event stream for the given files: per suite a hidden
# "loading <file>" test (5 s) and a hidden (setUpAll) (2 s), then the tests of test/durations.txt ("file|name|ms[|skip]"; a skipped one takes 9 s).
# Suite paths are absolute, or relative with FAKE_FLUTTER_PATHS=rel.
cat > "$T/flutterbin/flutter" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FLUTTER_LOG"
out=""; files=""
for a in "$@"; do case "$a" in json:*) out="${a#json:}" ;; -*|test) ;; *) files="$files $a" ;; esac; done
[ -n "$out" ] || { printf '00:01 +2: All tests passed!\n'; exit 0; }
python3 - "$out" "$PWD" "${FAKE_FLUTTER_PATHS:-abs}" $files <<'PY'
import json, os, sys
out, cwd, style, files = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
rows = [l.rstrip("\n").split("|") for l in open(os.path.join(cwd, "test", "durations.txt")) if l.count("|") >= 2]
ev, now, nid = [{"type": "start", "time": 0}], 0, 0
def test(sid, name, ms, hidden=False, skip=False):
    global now, nid
    nid += 1; tid = nid
    ev.append({"type": "testStart", "time": now, "test": {"id": tid, "name": name, "suiteID": sid, "metadata": {"skip": skip, "skipReason": None}}})
    now += ms
    ev.append({"type": "testDone", "time": now, "testID": tid, "result": "success", "hidden": hidden, "skipped": skip})
for f in files:
    nid += 1; sid = nid; path = os.path.join(cwd, f) if style == "abs" else f
    ev.append({"type": "suite", "time": now, "suite": {"id": sid, "platform": "vm", "path": path}})
    test(sid, "loading " + os.path.join(cwd, f), 5000, hidden=True)
    test(sid, "(setUpAll)", 2000, hidden=True)
    for r in rows:
        if r[0] == f:
            test(sid, r[1], int(r[2]), skip=len(r) > 3 and r[3] == "skip")
ev.append({"type": "done", "time": now, "success": True})
open(out, "w").write("".join(json.dumps(e) + "\n" for e in ev))
PY
SH
printf '#!/usr/bin/env bash\nprintf "fvm %%s\\n" "$*" >> "$FLUTTER_LOG"\n[ "$1" = flutter ] && shift\nexec flutter "$@"\n' > "$T/flutterbin/fvm"
chmod +x "$T/flutterbin/flutter" "$T/flutterbin/fvm"; export FLUTTER_LOG="$T/flutter.log"
for f in fast old; do echo "// @base" > "test/a/${f}_test.dart"; done
printf 'test/a/fast_test.dart|fast one|40\ntest/a/fast_test.dart|fast two|60\ntest/a/fast_test.dart|skipped one|9000|skip\n' > test/durations.txt
git add -A && git commit -qm base && git checkout -qb feat/fspeed
fgate() { : > "$FLUTTER_LOG"; out="$(PATH="$T/flutterbin:$PATH" bash "$CORE/gate/sdlc-gate.sh" "$@" 2>&1)"; ec=$?; }
echo "// @fspeed" > test/a/fast_test.dart
fgate --full --no-cache
check "G12 flutter: hidden loading/setUpAll and skipped tests do not count" 0 'G12 \(app\): 1 changed test file\(s\) within 300 ms/test' "$ec" "$out"
check "G12 flutter: one file at a time with the JSON file reporter" 0 '^test --concurrency=1 --file-reporter json:/[^ ]+ test/a/fast_test\.dart$' 0 "$(grep file-reporter "$FLUTTER_LOG")"
echo "// @fspeed" > test/a/old_test.dart
printf 'test/a/old_test.dart|renders the list|400\ntest/a/old_test.dart|filters by name|500\ntest/a/old_test.dart|opens the dialog|300\ntest/a/old_test.dart|loading state shows a spinner|100\ntest/a/old_test.dart|not yet|9000|skip\n' >> test/durations.txt
fgate --full --no-cache --quiet
check "G12 flutter: a changed file over the budget WARNs (ms = testDone − testStart; a test named \"loading …\" counts)" 0 'WARN \] G12 \(app\): test/a/old_test\.dart averages 325 ms/test over 4 test\(s\) > budget 300 ms — slowest: "filters by name" 500 ms · "renders the list" 400 ms · "opens the dialog" 300 ms' "$ec" "$out"
check "G12 flutter: the hint names where Flutter tests lose time" 0 '↳ find the expensive part before EDGE: pumpAndSettle' "$ec" "$out"
if printf '%s\n' "$out" | grep -qE 'loading |setUpAll|not yet'; then echo "FAIL  G12 flutter counted a hidden or skipped test"; rc=1; else echo "PASS  G12 flutter: no hidden or skipped test in the line"; fi
FAKE_FLUTTER_PATHS=rel fgate --full --no-cache --quiet
check "G12 flutter: a relative suite path maps to the same file" 0 'WARN \] G12 \(app\): test/a/old_test\.dart averages 325 ms/test over 4 test\(s\)' "$ec" "$out"
echo "// @fspeed" > test/a/new_test.dart
printf 'test/a/new_test.dart|loads|700\ntest/a/new_test.dart|saves|900\n' >> test/durations.txt
fgate --full --no-cache --quiet
check "G12 flutter: a new file over twice the budget FAILs" 1 'FAIL \] G12 \(app\): test/a/new_test\.dart is new and averages 800 ms/test over 2 test\(s\) > 2× budget 300 ms' "$ec" "$out"
sed -e "s/^APP_app_TEST='flutter test'/APP_app_TEST='fvm flutter test'/" -e "s/^APP_app_TEST_PARSER=.*/APP_app_TEST_PARSER='exit'/" ai-sdlc/sdlc.config.sh > ai-sdlc/c.tmp && mv ai-sdlc/c.tmp ai-sdlc/sdlc.config.sh
fgate --full --no-cache --quiet
check "G12 flutter: a TEST running flutter test is timed with its launcher (fvm), whatever its parser" 1 'G12 \(app\): test/a/new_test\.dart is new and averages 800' "$ec" "$out"
check "G12 flutter: the fvm command" 0 '^fvm flutter test --concurrency=1 --file-reporter json:/[^ ]+ test/a/fast_test\.dart test/a/new_test\.dart test/a/old_test\.dart$' 0 "$(grep '^fvm.*file-reporter' "$FLUTTER_LOG")"

# ── G12 for Gradle (JUnit XML): the TEST task once, one --tests <class> per changed file; a fake gradlew writes Gradle's test-results ──
G="$T/gspeed"; J="mobile/app/src/test/java/com/x"; mkdir -p "$G/ai-sdlc" "$G/$J" "$G/mobile/app/src/androidTest/java/com/x" "$G/mobile/PieChart/src/test/java/com/x/chart" && cd "$G" \
  && git init -q -b main . && git config user.email t@t && git config user.name t
printf 'ai-sdlc/\n' > .git/info/exclude; printf 'build/\n' > .gitignore
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="android"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
SDLC_SUITE_BUDGET=off
APP_android_DIR=mobile
APP_android_SRC_RE='\.(kt|java)$'
APP_android_TEST='./gradlew :app:testStagingDebugUnitTest -q --console=plain'
APP_android_TEST_PARSER='exit'
APP_android_TEST_RE='(^|/)src/(test|androidTest)/.+\.(kt|java)$'
CFG
# The fake Gradle: clean<Task> removes app/build/test-results/<task>; each --tests <class> writes TEST-<class>.xml (and TEST-<class>$Inner.xml) from
# durations.txt ("class|test|ms[|skip]", times written in seconds like Gradle); a filter that matches nothing fails like Gradle.
cat > mobile/gradlew <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GRADLE_LOG"
rd=app/build/test-results/testStagingDebugUnitTest; cls=""; prev=""
for a in "$@"; do
  case "$a" in :app:cleanTestStagingDebugUnitTest) rm -rf "$rd" ;; esac
  [ "$prev" = --tests ] && cls="$cls $a"; prev="$a"
done
[ -n "$cls" ] || exit 0
mkdir -p "$rd"
python3 - "$rd" $cls <<'PY'
import os, sys
rd, cls = sys.argv[1], sys.argv[2:]
rows = [l.rstrip("\n").split("|") for l in open("durations.txt") if l.count("|") >= 2]
by = {}
for r in rows:
    if r[0].split("$")[0] in cls:
        by.setdefault(r[0], []).append(r)
for c, rs in by.items():
    cases = "".join('  <testcase name="%s" classname="%s" time="%.3f">%s</testcase>\n' % (r[1], c, int(r[2]) / 1000.0, "<skipped/>" if len(r) > 3 else "") for r in rs)
    open(os.path.join(rd, "TEST-%s.xml" % c), "w").write('<?xml version="1.0" encoding="UTF-8"?>\n<testsuite name="%s" tests="%d">\n%s</testsuite>\n' % (c, len(rs), cases))
if not by:
    print("No tests found for given includes: %s" % cls); sys.exit(1)
PY
SH
chmod +x mobile/gradlew; export GRADLE_LOG="$T/gradle.log"
printf 'package com.x;\npublic class SlowTest {} // @base\n' > "$J/SlowTest.java"
printf 'package com.x\n\nclass FooTest { // @base\n}\n' > "$J/FooTests.kt"
printf 'package com.x.chart;\npublic class ChartTest {} // @base\n' > mobile/PieChart/src/test/java/com/x/chart/ChartTest.java
printf 'package com.x\nclass DbTest // @base\n' > mobile/app/src/androidTest/java/com/x/DbTest.kt
cat > mobile/durations.txt <<'D'
com.x.SlowTest|loads the page|450
com.x.SlowTest|saves|250
com.x.SlowTest$Nested|retries after a timeout|700
com.x.SlowTest|ignored one|9000|skip
com.x.FooTest|maps a row|20
com.x.FooTest|maps an empty row|40
com.x.chart.ChartTest|draws|10
D
git add -A && git commit -qm base && git checkout -qb feat/gspeed
ggate() { : > "$GRADLE_LOG"; out="$(bash "$CORE/gate/sdlc-gate.sh" "$@" 2>&1)"; ec=$?; }
echo "// @gspeed" >> "$J/SlowTest.java"; echo "// @gspeed" >> "$J/FooTests.kt"
echo "// @gspeed" >> mobile/app/src/androidTest/java/com/x/DbTest.kt; echo "// @gspeed" >> mobile/PieChart/src/test/java/com/x/chart/ChartTest.java
ggate --full --no-cache --quiet
check "G12 gradle: the TEST task, cleaned first, with one --tests per changed file" 0 '^:app:cleanTestStagingDebugUnitTest :app:testStagingDebugUnitTest --tests com\.x\.FooTest --tests com\.x\.SlowTest -q --console=plain$' 0 "$(grep -- --tests "$GRADLE_LOG")"
check "G12 gradle: seconds → ms, inner class counted for its file, skipped not counted" 0 'WARN \] G12 \(android\): mobile/app/src/test/java/com/x/SlowTest\.java averages 467 ms/test over 3 test\(s\) > budget 300 ms — slowest: "Nested > retries after a timeout" 700 ms · "loads the page" 450 ms · "saves" 250 ms' "$ec" "$out"
check "G12 gradle: says how Gradle runs the classes" 0 'classes run one after another in one Gradle test JVM; CI is usually several times slower' "$ec" "$out"
check "G12 gradle: a module the task does not run is named, not timed" 0 '↳ not timed: mobile/PieChart/src/test/java/com/x/chart/ChartTest\.java — :app:testStagingDebugUnitTest does not run module PieChart' "$ec" "$out"
if grep -qE 'DbTest|ChartTest' "$GRADLE_LOG"; then echo "FAIL  G12 gradle timed an instrumented test or another module's test"; rc=1; else echo "PASS  G12 gradle: src/androidTest and other modules are not run"; fi
printf 'com.x.SlowTest|loads the page|50\n' > mobile/durations.txt; printf 'com.x.FooTest|maps a row|20\n' >> mobile/durations.txt
ggate --full --no-cache
check "G12 gradle: a Kotlin file named apart from its class is matched through its class" 0 'G12 \(android\): 2 changed test file\(s\) within 300 ms/test' "$ec" "$out"
git checkout -q -- "$J" mobile/PieChart
ggate --full --no-cache
check "G12 gradle: an instrumented test alone is no unit-test change" 0 'SKIP \] G12: no unit-test file added or changed' "$ec" "$out"
git checkout -q -- mobile/app/src/androidTest
printf 'package com.x\nobject Fixtures // @gspeed\n' > "$J/Fixtures.kt"
ggate --full --no-cache --quiet
check "G12 gradle: a filter Gradle finds no test for says so" 0 'WARN \] G12 \(android\): the timed run wrote no duration report — Gradle found no test in the given classes' "$ec" "$out"
rm "$J/Fixtures.kt"; echo "// @gspeed" >> "$J/SlowTest.java"
printf 'android { testOptions { unitTests.all { maxParallelForks = 4 } } }\n' > mobile/app/build.gradle
ggate --full --no-cache
check "G12 gradle: a build that sets maxParallelForks is named in the line" 0 'G12 \(android\): 1 changed test file\(s\) within 300 ms/test \(local measurement, the build sets maxParallelForks: classes may run in parallel' "$ec" "$out"
rm mobile/app/build.gradle

# ── G12 junit-xml through APP_<id>_TEST_TIMED: any tool that writes JUnit XML files into {out} (several files, a Kotlin file named apart from its class) ──
cat > mobile/fakejunit.sh <<'SH'
out="$1"; shift; printf '%s\n' "$*" >> "$GRADLE_LOG"
printf '<testsuites><testsuite name="a"><testcase classname="com.x.SlowTest" name="first" time="0.900"/><testcase classname="com.x.SlowTest$Inner" name="second" time="1.100"/></testsuite></testsuites>\n' > "$out/one.xml"
mkdir -p "$out/more"; printf '<testsuite name="b"><testcase classname="com.x.FooTest" name="foo" time="0.5"/><testcase classname="com.x.FooTest" name="off" time="3"><skipped/></testcase></testsuite>\n' > "$out/more/two.xml"
SH
printf "APP_android_TEST_TIMED='bash fakejunit.sh {out} {files}'\nAPP_android_TEST_TIMED_FORMAT=junit-xml\n" >> ai-sdlc/sdlc.config.sh
echo "// @gspeed" >> "$J/FooTests.kt"
ggate --full --no-cache --quiet
check "G12 junit-xml: TEST_TIMED gets {out} as a directory and app-relative {files}" 0 '^app/src/test/java/com/x/FooTests\.kt app/src/test/java/com/x/SlowTest\.java$' 0 "$(cat "$GRADLE_LOG" | tail -1)"
check "G12 junit-xml: several XML files, inner class, seconds → ms" 0 'WARN \] G12 \(android\): mobile/app/src/test/java/com/x/SlowTest\.java averages 1000 ms/test over 2 test\(s\)' "$ec" "$out"
check "G12 junit-xml: a Kotlin file named apart from its class falls back to the file that declares it" 0 'WARN \] G12 \(android\): mobile/app/src/test/java/com/x/FooTests\.kt averages 500 ms/test over 1 test\(s\)' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" doctor 2>&1)"; ec=$?
check "doctor: the speed line names each app's report format" 0 '^speed: .* android=300 \(junit-xml\)' "$ec" "$out"
grep -v 'TEST_TIMED' ai-sdlc/sdlc.config.sh > ai-sdlc/c.tmp && mv ai-sdlc/c.tmp ai-sdlc/sdlc.config.sh
printf "APP_android_TEST='xcodebuild test -quiet'\n" >> ai-sdlc/sdlc.config.sh
out="$(bash "$CORE/bin/sdlc" doctor 2>&1)"; ec=$?
check "doctor: an app G12 cannot time says so" 0 '^speed: .* android=300 \(not timed — APP_android_TEST_TIMED\)' "$ec" "$out"

# ── G10: unit-test-only changes need no e2e; shared e2e setup runs the whole suite; failing specs run once more alone (a fake Playwright) ──
E="$T/e2e"; mkdir -p "$E/ai-sdlc" "$E/web/src/a" "$E/web/src/b" "$E/web/e2e" && cd "$E" && git init -q -b main . && git config user.email t@t && git config user.name t
printf 'ai-sdlc/\n' > .git/info/exclude
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_APPS="web"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=auto
SDLC_SUITE_BUDGET=off
APP_web_DIR=web
APP_web_SRC_RE='\.ts$'
APP_web_TEST='true'
APP_web_TEST_RE='\.(test|spec)\.ts$'
APP_web_E2E='bash fakeplaywright.sh {files}'
APP_web_E2E_RE='\.e2e\.spec\.ts$'
CFG
# Prints what Playwright's list reporter prints (paths relative to its testDir, src/). A spec in fail-always.txt fails every run; one in
# fail-in-full.txt fails only when the whole suite runs (no file given) — it shares data with the others; one in fail-once.txt fails its first run only.
cat > web/fakeplaywright.sh <<'SH'
printf '%s\n' "$*" >> "$E2E_LOG"
specs="$*"; [ -n "$specs" ] || specs="$(find src -name '*.e2e.spec.ts' | sort | tr '\n' ' ')"
n=0; nf=0; failed=""
for s in $specs; do
  n=$((n + 1)); r="${s#src/}"
  bad=0; grep -qxF "$s" fail-always.txt 2>/dev/null && bad=1; [ -z "$*" ] && grep -qxF "$s" fail-in-full.txt 2>/dev/null && bad=1
  grep -qxF "$s" fail-once.txt 2>/dev/null && [ ! -f "$E2E_LOG.once" ] && { : > "$E2E_LOG.once"; bad=1; }
  if [ "$bad" = 1 ]; then
    printf '  ✘  %s [chromium] › %s:3:5 › %s works (1.2s)\n' "$n" "$r" "$r"; nf=$((nf + 1)); failed="$failed    [chromium] › $r:3:5 › $r works"$'\n'
  else printf '  ✓  %s [chromium] › %s:3:5 › %s works (1.0s)\n' "$n" "$r" "$r"; fi
done
[ "$nf" = 0 ] && { printf '\n  %s passed (2.0s)\n' "$n"; exit 0; }
printf '\n  %s failed\n%s  %s passed (2.0s)\n' "$nf" "$failed" "$((n - nf))"; exit 1
SH
printf "export default { testDir: './src', globalSetup: './e2e/global-setup.ts' }\n" > web/playwright.config.ts
echo "export default async () => {}" > web/e2e/global-setup.ts; echo "export const fixture = 1" > web/e2e/fixture.ts
for m in a b; do echo "export const $m = 1" > "web/src/$m/$m.ts"; echo "// @base" > "web/src/$m/$m.test.ts"; echo "// @base" > "web/src/$m/$m.e2e.spec.ts"; done
git add -A && git commit -qm base && git checkout -qb feat/e2e
export E2E_LOG="$T/e2e.log"
egate() { : > "$E2E_LOG"; rm -f ai-sdlc/.state/last-e2e; out="$(bash "$CORE/bin/sdlc" gate "$@" 2>&1)"; ec=$?; }
echo "// @e2e" > web/src/a/a.test.ts
out="$(bash "$CORE/bin/sdlc" e2e status --machine 2>&1)"; ec=$?
check "G10 a change of unit-test files only needs no e2e" 0 '^web\|NA\|only unit-test files changed for web — the app under test is the same as on main' "$ec" "$out"
egate --full --e2e --no-cache
check "G10 unit-test-only: says why e2e did not run" 0 'SKIP \] G10 \(web\): only unit-test files changed' "$ec" "$out"
check "G10 unit-test-only: nothing ran" 0 '^$' 0 "$(cat "$E2E_LOG")"
git checkout -q -- web/src/a/a.test.ts
echo "export const fixture = 2" > web/e2e/fixture.ts
out="$(bash "$CORE/bin/sdlc" e2e plan 2>&1)"; ec=$?
check "e2e plan: shared e2e setup runs the whole suite (default from the Playwright config)" 0 'runs the whole suite: web/e2e/fixture\.ts changed — shared e2e setup \(default from the Playwright config: \^web/\(playwright' "$ec" "$out"
egate --full --e2e --no-cache
check "G10 shared setup: the whole suite ran (no spec files given)" 0 '^$' 0 "$(cat "$E2E_LOG")"
check "G10 shared setup: PASS names why the whole suite ran" 0 'OK \]   G10 \(web\): e2e passed on the current code — whole suite \(web/e2e/fixture\.ts changed' "$ec" "$out"
echo "src/b/b.e2e.spec.ts" > web/fail-in-full.txt
egate --full --e2e --no-cache --quiet
check "G10 a spec that fails in the full run and passes alone WARNs (never a plain PASS)" 0 'WARN \] G10 \(web\): src/b/b\.e2e\.spec\.ts failed in the full run, passed alone — specs likely share data or depend on order; fix its isolation \(checklist e2e-specs\)' "$ec" "$out"
check "G10 only the failing spec file ran again" 0 '^src/b/b\.e2e\.spec\.ts$' 0 "$(sed -n 2p "$E2E_LOG")"
out="$(bash "$CORE/bin/sdlc" e2e status --machine 2>&1)"; ec=$?
check "e2e status: FLAKY, not PASS" 0 '^web\|FLAKY\|src/b/b\.e2e\.spec\.ts failed in the full run' "$ec" "$out"
echo "src/b/b.e2e.spec.ts" > web/fail-always.txt
egate --full --e2e --no-cache --quiet
check "G10 a spec that fails again alone FAILs" 1 'FAIL \] G10 \(web\): e2e failed — failed again alone: src/b/b\.e2e\.spec\.ts' "$ec" "$out"
if printf '%s\n' "$out" | grep -q 'passed alone'; then echo "FAIL  G10 a spec failing alone was called isolated"; rc=1; else echo "PASS  G10 a spec failing alone gets no isolation WARN"; fi
# known red: the user records once that these tests fail on the base too; every branch then WARNs for exactly them until they pass
out="$(bash "$CORE/bin/sdlc" e2e known-red "red on main since the toolbar change" 2>&1)"; ec=$?
check "e2e known-red records the tests that failed again alone, for every branch" 0 'web: recorded as known red on main \([0-9a-f]+\), for every branch until they pass: src/b/b\.e2e\.spec\.ts › b/b\.e2e\.spec\.ts works' "$ec" "$out"
check "e2e known-red is the user's decision, logged" 0 '\|user\|e2e tests known red on main' 0 "$(cat ai-sdlc/decisions.log)"
out="$(bash "$CORE/bin/sdlc" e2e status --machine 2>&1)"; ec=$?
check "e2e status: KNOWNRED at once, no second run" 0 '^web\|KNOWNRED\|1 test\(s\) failed that are already red on main: src/b/b\.e2e\.spec\.ts › b/b\.e2e\.spec\.ts works — red on main since the toolbar change' "$ec" "$out"
egate --full --e2e --no-cache --quiet
check "G10 a run failing only in known-red tests WARNs; the gate stays green" 0 'WARN \] G10 \(web\): 1 test\(s\) failed that are already red on main: src/b/b\.e2e\.spec\.ts › b/b\.e2e\.spec\.ts works — red on main since the toolbar change \(recorded [0-9-]+ on feat/e2e; spec last changed by ' "$ec" "$out"
echo "src/a/a.e2e.spec.ts" > web/fail-always.txt
egate --full --e2e --no-cache --quiet
check "G10 mixed: the spec failing alone FAILs" 1 'FAIL \] G10 \(web\): e2e failed — failed again alone: src/a/a\.e2e\.spec\.ts — ' "$ec" "$out"
check "G10 mixed: the spec passing alone WARNs" 1 'WARN \] G10 \(web\): src/b/b\.e2e\.spec\.ts failed in the full run, passed alone' "$ec" "$out"
printf "APP_web_E2E_PARSER=none\nAPP_web_E2E_ALL_RE='^web/e2e/'\n" >> ai-sdlc/sdlc.config.sh   # no parser: no Playwright default either
egate --full --e2e --no-cache --quiet
check "G10 a runner whose output names no spec: FAIL as before, no second run" 1 'FAIL \] G10 \(web\): e2e failed — /tmp/sdlc-e2e-web\.log' "$ec" "$out"
check "G10 no second run without a parser" 0 '^1$' 0 "$(wc -l < "$E2E_LOG" | tr -d ' ')"
rm -f web/fail-always.txt web/fail-in-full.txt; grep -v -e E2E_PARSER -e E2E_ALL_RE ai-sdlc/sdlc.config.sh > ai-sdlc/c.tmp && mv ai-sdlc/c.tmp ai-sdlc/sdlc.config.sh
git checkout -q -- web/e2e/fixture.ts; echo "export const b = 2" > web/src/b/b.ts; echo "src/b/b.e2e.spec.ts" > web/fail-once.txt; rm -f "$E2E_LOG.once"
egate --full --e2e --no-cache --quiet
check "G10 the only spec of a run fails, then passes alone: a flake WARN, not an order one" 0 'WARN \] G10 \(web\): src/b/b\.e2e\.spec\.ts failed, then passed alone on a second run — flaky \(timing, or data an earlier run left behind\)' "$ec" "$out"
check "a known-red test that fails in a run stays known red" 0 'b/b\.e2e\.spec\.ts works' 0 "$(cat ai-sdlc/.state/e2e-known-red)"
rm -f web/fail-once.txt; echo "export const b = 3" > web/src/b/b.ts
egate --full --e2e --no-cache --quiet
check "a known-red test that passes again is dropped" 0 'passes again — no longer known red on main: src/b/b\.e2e\.spec\.ts › b/b\.e2e\.spec\.ts works' 0 "$(cat /tmp/sdlc-e2e-run.log)"
check "the known-red list is empty again" 0 '^$' 0 "$(cat ai-sdlc/.state/e2e-known-red)"
git checkout -q -- web/src/b/b.ts; rm -f web/fail-once.txt
git checkout -q -- web/e2e/fixture.ts
echo "export const seeded = 1 // @e2e" > web/e2e/login.setup.spec.ts; rm -f ai-sdlc/.state/last-e2e
out="$(bash "$CORE/bin/sdlc" e2e status --machine 2>&1)"; ec=$?
check "G10 a setup file in the e2e folder is no unit test, even when TEST_RE matches it" 0 '^web\|MISSING\|' "$ec" "$out"
rm -f web/e2e/login.setup.spec.ts
printf "APP_web_E2E_ALL_RE='^web/support/'\n" >> ai-sdlc/sdlc.config.sh
mkdir -p web/support && echo "export const s = 1" > web/support/server.ts
out="$(bash "$CORE/bin/sdlc" e2e plan 2>&1)"; ec=$?
check "APP_<id>_E2E_ALL_RE: a matching file runs the whole suite" 0 'runs the whole suite: web/support/server\.ts changed — shared e2e setup \(APP_web_E2E_ALL_RE: \^web/support/\)' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" checklists-for-diff 2>&1)"; ec=$?
check "checklists-for-diff adds e2e-specs for a shared e2e setup file" 0 'e2e-specs' "$ec" "$out"
rm -r web/support; echo "export const fixture = 3" > web/e2e/fixture.ts
out="$(bash "$CORE/bin/sdlc" e2e plan 2>&1)"; ec=$?
check "APP_<id>_E2E_ALL_RE replaces the Playwright default" 0 'specs: none cover these files' "$ec" "$out"

# init's detect.sh on a monorepo with a Flutter workspace: every app keeps its own dir (a Flutter package once overwrote the loop's dir)
D="$T/detect" && mkdir -p "$D/backend" "$D/frontend" "$D/mobile/app" "$D/mobile/shared" && cd "$D" && git init -q -b main .
printf '{"name":"b","dependencies":{"@nestjs/core":"10"}}\n' > backend/package.json
printf '{"name":"f","dependencies":{"vue":"3"}}\n' > frontend/package.json
printf 'name: root\n' > mobile/pubspec.yaml; printf 'name: app\n' > mobile/app/pubspec.yaml; printf 'name: shared\n' > mobile/shared/pubspec.yaml
printf '{"name":"s","scripts":{"x":"y"}}\n' > mobile/shared/package.json
git add -A && git -c user.email=t@t -c user.name=t commit -qm apps
out="$(bash "$CORE/skills/init/scripts/detect.sh" 2>&1)"; ec=$?
check "detect: a node app next to Flutter packages keeps its own dir" 0 '^app: backend kind=node .*dep:@nestjs/core' "$ec" "$out"
check "detect: every node app is listed" 0 '^app: frontend kind=node' "$ec" "$out"
check "detect: the Flutter workspace root is the Flutter app" 0 '^app: mobile kind=flutter' "$ec" "$out"
n="$(printf '%s\n' "$out" | grep -c '^app: .*mobile/')"
check "detect: nothing inside the Flutter workspace is listed as another app" 0 '^0$' 0 "$n"

# ── sdlc debt: `shortcut: <limit>, <when to upgrade>` comments, one line each; read-only ──────────────────────────────────
D="$T/debt" && mkdir -p "$D/ai-sdlc" "$D/src" "$D/docs" "$D/build" && cd "$D" && git init -q -b main .
printf 'build/\n' > .gitignore; printf 'SDLC_APPS=""\n' > ai-sdlc/sdlc.config.sh
printf '// shortcut: in-memory map, move to Redis when a second instance runs\nconst cache = new Map();\n// keyboard shortcut: Ctrl+S saves\n' > src/cache.js
printf 'def rate():\n    # shortcut: fixed window of 100\n    pass\nflag = "--shortcut: x, y"\n' > src/rate.py
printf '/*\n * shortcut: one page of 50, paginate when a list passes 50\n */\n' > src/list.ts
printf '<!-- shortcut: inline styles, move to the theme once a second screen needs them -->\n' > src/layout.xml
printf 'Write `// shortcut: <limit>, <when>` comments.\n' > docs/how.md
printf '// shortcut: build output, never listed\n' > build/out.js
printf '// shortcut: workflow file, never listed\n' > ai-sdlc/x.js
git add .gitignore src/cache.js src/rate.py docs && git -c user.email=t@t -c user.name=t commit -qm base   # list.ts and layout.xml stay untracked
before="$(git status --porcelain)"
out="$(bash "$CORE/bin/sdlc" debt 2>&1)"; ec=$?
check "debt: a marker with its trigger, file:line first" 0 '^src/cache\.js:1  in-memory map, move to Redis when a second instance runs$' "$ec" "$out"
check "debt: a marker with no upgrade condition is no-trigger" 0 '^src/rate\.py:2  no-trigger · fixed window of 100$' "$ec" "$out"
check "debt: an untracked file counts, a block-comment marker too" 0 '^src/list\.ts:2  one page of 50, paginate when a list passes 50$' "$ec" "$out"
check "debt: an XML comment marker" 0 '^src/layout\.xml:1  inline styles, move to the theme once a second screen needs them$' "$ec" "$out"
check "debt: the count" 0 '^4 marker\(s\), 1 with no trigger' "$ec" "$out"
check "debt: no keyboard shortcut, string, Markdown, ignored or ai-sdlc/ file" 0 '^none$' 0 \
  "$(printf '%s\n' "$out" | grep -E 'keyboard|x, y|how\.md|build/|ai-sdlc/' || echo none)"
out="$(bash "$CORE/bin/sdlc" debt src/rate.py 2>&1)"; ec=$?
check "debt <path>: only that path" 0 '^1 marker\(s\), 1 with no trigger' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" debt docs 2>&1)"; ec=$?
check "debt: nothing found is a clean exit" 0 '^No shortcut: comments\.$' "$ec" "$out"
check "debt changes nothing" 0 '^same$' 0 "$( [ "$(git status --porcelain)" = "$before" ] && echo same)"

# ── sdlc audit offer: at INTAKE of a FULL task or a bug fix — offer an audit, use a recent report, or skip ──────────────────
D="$T/offer" && mkdir -p "$D/ai-sdlc/audit" "$D/backend/src/orders" "$D/web/src" && cd "$D" && git init -q -b main . && git config user.email t@t && git config user.name t
printf 'SDLC_APPS=""\n' > ai-sdlc/sdlc.config.sh; printf 'ai-sdlc/\n' > .gitignore
echo "export const s = 1" > backend/src/orders/service.ts; echo "export const d = 1" > backend/src/orders/dto.ts; echo "export const w = 1" > web/src/w.ts
git add -A && git commit -qm base && git checkout -qb feat/orders
offer() { out="$(env -u SDLC_ASK_MODE -u SDLC_DEPS_MODE -u SDLC_NIGHT "$@" 2>&1)"; ec=$?; }
offer bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts backend/src/orders/dto.ts
check "audit offer: the deepest folder holding every path" 0 '^offer backend/src/orders — ask the user' "$ec" "$out"
offer bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts web/src/w.ts
check "audit offer: paths with no common folder ⇒ the project" 0 '^offer project ' "$ec" "$out"
offer bash "$CORE/bin/sdlc" audit offer backend/src/orders
check "audit offer: a folder given is the scope itself" 0 '^offer backend/src/orders ' "$ec" "$out"
offer env SDLC_ASK_MODE=deny bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts
check "audit offer: non-interactive ⇒ skip (nobody to answer)" 1 '^skip — nobody to answer' "$ec" "$out"
offer env SDLC_NIGHT=1 bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts
check "audit offer: a night run ⇒ skip" 1 '^skip — nobody to answer' "$ec" "$out"
offer env SDLC_AUDIT_OFFER=off bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts
check "audit offer: SDLC_AUDIT_OFFER=off ⇒ skip" 1 '^skip — SDLC_AUDIT_OFFER=off' "$ec" "$out"
printf '# Audit web — 2026-12-01\n' > ai-sdlc/audit/2026-12-01-web.md
printf '# Audit backend — 2026-12-01\n' > ai-sdlc/audit/2026-12-01-backend.md
offer bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts
check "audit offer: a recent report whose scope holds the paths ⇒ report (exit 3)" 3 '^report ai-sdlc/audit/2026-12-01-backend\.md — read its findings' "$ec" "$out"
offer env SDLC_ASK_MODE=deny bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts
check "audit offer: a recent report with nobody to answer ⇒ context only" 3 '^report ai-sdlc/audit/2026-12-01-backend\.md — nobody to answer: .*context only, fold nothing' "$ec" "$out"
offer bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts web/src/w.ts
check "audit offer: a report that misses one of the paths does not count" 0 '^offer project ' "$ec" "$out"
touch -t 202001010000 ai-sdlc/audit/2026-12-01-backend.md
offer bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts
check "audit offer: a report older than SDLC_AUDIT_FRESH_DAYS does not count" 0 '^offer backend/src/orders ' "$ec" "$out"
offer env SDLC_AUDIT_FRESH_DAYS=10000 bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts
check "audit offer: SDLC_AUDIT_FRESH_DAYS sets how old a report may be" 3 '^report ai-sdlc/audit/2026-12-01-backend\.md' "$ec" "$out"
bash "$CORE/bin/sdlc" log user "audit offer: skip backend/src/orders" "not now" >/dev/null
offer bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts
check "audit offer: answered once on this branch ⇒ skip (a resumed task is not asked again)" 1 '^skip — already answered on feat/orders' "$ec" "$out"
git checkout -qb feat/other
offer bash "$CORE/bin/sdlc" audit offer backend/src/orders/service.ts
check "audit offer: an answer on another branch does not count" 0 '^offer backend/src/orders ' "$ec" "$out"
offer bash "$CORE/bin/sdlc" audit offer
check "audit offer: no path is a usage error" 2 '^usage: sdlc audit offer' "$ec" "$out"

# ── tools/ai-sdlc-sync.sh switch: a project's newest conversation into the other account (two fake config dirs, no claude) ──────
A1="$T/acc1"; A2="$T/acc2"; P="$T/proj-x" && mkdir -p "$P" && P="$(cd "$P" && pwd -P)"
SL="$(printf '%s' "$P" | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$A1/projects/$SL/s-new/subagents"
echo old > "$A1/projects/$SL/s-old.jsonl"; echo new > "$A1/projects/$SL/s-new.jsonl"; echo sub > "$A1/projects/$SL/s-new/subagents/a.jsonl"
touch -t 202601010000 "$A1/projects/$SL/s-old.jsonl"; touch -t 202601020000 "$A1/projects/$SL/s-new.jsonl"
sync_() { out="$(AI_SDLC_ACC1="$A1" AI_SDLC_ACC2="$A2" bash "$CORE/tools/ai-sdlc-sync.sh" switch "$@" 2>&1)"; ec=$?; }
sync_ "$P"
check "switch: the newest conversation goes to the other account, with its folder" 0 'copied conversation s-new: claude -> claude2' "$ec" "$out"
check "switch: it prints how to resume it there" 0 "resume it:  cd \"$P\" && claude2 --resume s-new" "$ec" "$out"
check "switch: the subagent folder came along, the older conversation did not" 0 '^ok$' 0 \
  "$( [ -f "$A2/projects/$SL/s-new/subagents/a.jsonl" ] && [ ! -f "$A2/projects/$SL/s-old.jsonl" ] && echo ok)"
echo "new + a turn in claude2" > "$A2/projects/$SL/s-new.jsonl"; touch -t 202601030000 "$A2/projects/$SL/s-new.jsonl"
sync_ --to claude2 "$P"
check "switch: a newer copy in the target is not overwritten" 1 'claude2 already has a newer copy of s-new: not overwritten' "$ec" "$out"
sync_ "$P"
check "switch: by default from the account whose copy is newest" 0 'copied conversation s-new: claude2 -> claude' "$ec" "$out"
check "switch: the account it came from now has that turn" 0 '^new \+ a turn in claude2$' 0 "$(cat "$A1/projects/$SL/s-new.jsonl")"
sync_ "$T"
check "switch: a folder with no conversation says so" 1 '^no conversation of .* in either account' "$ec" "$out"

# ── docs/commands.vi.md names every sdlc command and every /ai-sdlc command: a new one fails here until it is documented ──
docs_missing() { # <doc> → the commands of bin/sdlc's dispatcher and the skills the doc does not name
  local c s miss=""
  for c in $(grep -E '^  [a-z][a-z-]*\)' "$CORE/bin/sdlc" | sed 's/).*//' | tr -d ' '); do
    grep -qE "\`(sdlc )?${c}[ \`]" "$1" || miss="$miss ${c}"
  done
  for s in "$CORE"/skills/*/; do s="$(basename "$s")"; grep -qF "/ai-sdlc:${s}" "$1" || miss="$miss /ai-sdlc:${s}"; done
  printf '%s\n' "${miss:-none}"
}
check "docs/commands.vi.md names every sdlc command and every /ai-sdlc command" 0 '^none$' 0 "$(docs_missing "$CORE/docs/commands.vi.md")"
sed -E 's/`(sdlc )?debt([ `])/`XXXX\2/g; s#/ai-sdlc:audit#/ai-sdlc:XXXX#g' "$CORE/docs/commands.vi.md" > "$T/commands-missing.md"   # names two away
check "the docs check names what a doc leaves out" 0 '^ debt /ai-sdlc:audit$' 0 "$(docs_missing "$T/commands-missing.md")"

# ── Antigravity & Gemini CLI parity: sdlc preflight, host-setup, and multi-host doctor ────────────────────────────
H2="$T/hosts" && mkdir -p "$H2/ai-sdlc" "$H2/src" && cd "$H2" && git init -q -b main . && git config user.email t@t && git config user.name t
cat > ai-sdlc/sdlc.config.sh <<'CFG'
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_BRANCH_PREFIX=feat/
SDLC_APPS="app"
APP_app_DIR=.
APP_app_SRC_RE='\.js$'
CFG
echo "export const x = 1;" > src/x.js && git add -A && git commit -qm base
bash "$CORE/bin/sdlc" rules scaffold >/dev/null && bash "$CORE/bin/sdlc" specs scaffold >/dev/null
sed -i.bak 's/^status: empty/status: draft/' ai-sdlc/rules/app/conventions.md && rm -f ai-sdlc/rules/app/conventions.md.bak
out="$(bash "$CORE/bin/sdlc" preflight src/x.js 2>&1)"; ec=$?
check "preflight blocks on a protected branch" 1 "BLOCKED: on protected branch 'main'" "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" preflight --allow-protected src/x.js 2>&1)"; ec=$?
check "preflight --allow-protected inspects without blocking" 0 'branch: +main \(protected — read-only allowed\)' "$ec" "$out"
git checkout -qb feat/host-check
out="$(bash "$CORE/bin/sdlc" preflight src/x.js 2>&1)"; ec=$?
check "preflight on a feature branch reports G0, rules and specs" 0 'G0: +ok' "$ec" "$out"
check "preflight lists applicable rules and records rules-read" 0 'ai-sdlc/rules/app/conventions\.md +\[draft\]' "$ec" "$out"
check "preflight creates the rules-read marker for the branch" 0 '^ok$' 0 "$( [ -f ai-sdlc/.state/rules-read.feat_host-check ] && echo ok )"
out="$(bash "$CORE/bin/sdlc" host-setup --check 2>&1)"; ec=$?
check "host-setup --check reports missing before setup" 1 '^missing$' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" host-setup 2>&1)"; ec=$?
check "host-setup writes Antigravity rule, workflows, and ignore files" 0 'wrote \.agent/rules/ai-sdlc\.md' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" host-setup --check 2>&1)"; ec=$?
check "host-setup --check passes after setup" 0 '^ok$' "$ec" "$out"
check "host-setup excludes .agent/ and ignore files in .git/info/exclude" 0 '^ok$' 0 \
  "$( git check-ignore -q .agent/rules/ai-sdlc.md && git check-ignore -q .antigravityignore && git check-ignore -q .geminiignore && echo ok )"
mkdir -p "$T/agy/ai-sdlc" "$T/gem/ai-sdlc"
cp "$CORE/plugin.json" "$T/agy/ai-sdlc/plugin.json"
printf '{"name": "ai-sdlc", "version": "0.0.1"}\n' > "$T/gem/ai-sdlc/gemini-extension.json"
out="$(AGY_CONFIG_DIR="$T/agy" GEMINI_EXTENSIONS_DIR="$T/gem" bash "$CORE/bin/sdlc" doctor 2>&1)"; ec=$?
check "doctor shows Antigravity plugin matching core" 0 'antigravity: ai-sdlc .* · same as the core' "$ec" "$out"
check "doctor flags an outdated Gemini CLI extension" 0 'gemini-cli: +ai-sdlc 0\.0\.1 · ≠ core .*gemini extensions link' "$ec" "$out"

# ai-sdlc-sync host-setup: runs idempotent host-setup across every ai-sdlc project under AI_SDLC_PROJECTS
SP="$T/sync-projects"; mkdir -p "$SP/app-one/ai-sdlc" && cd "$SP/app-one" && git init -q -b main .
printf 'SDLC_CORE="%s"\n' "$CORE" > ai-sdlc/sdlc.config.sh
out="$(AI_SDLC_CORE="$CORE" AI_SDLC_PROJECTS="$SP" bash "$CORE/tools/ai-sdlc-sync.sh" host-setup 2>&1)"; ec=$?
check "ai-sdlc-sync host-setup sets up projects under AI_SDLC_PROJECTS" 0 'app-one: ok' "$ec" "$out"
AI_SDLC_CORE="$CORE" AI_SDLC_PROJECTS="$SP" bash "$CORE/tools/ai-sdlc-sync.sh" host-setup >/dev/null 2>&1
check "re-running host-setup leaves a single secrets guard block in .antigravityignore" 0 '^1$' 0 "$(grep -cF '# ai-sdlc secrets guard' "$SP/app-one/.antigravityignore")"
check "re-running host-setup leaves no duplicate .agent/ lines in .git/info/exclude" 0 '^1$' 0 "$(grep -cxF '.agent/' "$SP/app-one/.git/info/exclude")"
check "host-setup mirrors core into ai-sdlc/.core/ and ignores it in ai-sdlc/.gitignore" 0 '^ok$' 0 \
  "$( [ -x "$SP/app-one/ai-sdlc/.core/bin/sdlc" ] && grep -qxF '.core/' "$SP/app-one/ai-sdlc/.gitignore" && echo ok )"
printf 'SDLC_CORE="/nonexistent/sandbox-blocked-core"\nSDLC_BASE_BRANCH=main\n' > "$SP/app-one/ai-sdlc/sdlc.config.sh"
out="$(cd "$SP/app-one" && bash ai-sdlc/bin/sdlc status 2>&1)"; ec=$?
check "sdlc-shim falls back to ai-sdlc/.core/ when SDLC_CORE is unreachable (sandbox)" 0 'base main' "$ec" "$out"

# ── sdlc progress: gitignored per-branch checkpoint for LIGHT tasks (cross-session & cross-platform resume) ──────
cd "$H2" && git checkout -q main
out="$(bash "$CORE/bin/sdlc" progress set BUILD "should fail on main" 2>&1)"; ec=$?
check "progress set is blocked on a protected branch" 1 "BLOCKED: on protected branch 'main'" "$ec" "$out"
git checkout -q feat/host-check
out="$(bash "$CORE/bin/sdlc" progress set BUILD 'Add subtract(a,b) in src/x.js; AC -> src/x.test.js (unit)' 2>&1)"; ec=$?
check "progress set records INTAKE plan on a feature branch" 0 'recorded progress \(feat/host-check · IN_PROGRESS · step BUILD\)' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" progress fail 'a - -b — double negation bug' 2>&1)"; ec=$?
check "progress fail records a dead-end attempt" 0 'recorded failed attempt \(feat/host-check\)' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" progress step VERIFY 'tests green locally' 2>&1)"; ec=$?
check "progress step advances step while keeping plan and failed list" 0 'updated progress \(feat/host-check · IN_PROGRESS · step VERIFY\)' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" status 2>&1)"; ec=$?
check "sdlc status displays active LIGHT progress summary" 0 'task: +LIGHT \(ai-sdlc/\.state/progress\.feat_host-check\.md\) · Run-state: IN_PROGRESS · Step: VERIFY · Add subtract' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" preflight src/x.js 2>&1)"; ec=$?
check "sdlc preflight surfaces active LIGHT progress" 0 'progress: Run-state: IN_PROGRESS · Step: VERIFY · Add subtract' "$ec" "$out"
git checkout -q main
out="$(bash "$CORE/bin/sdlc" progress 2>&1)"; ec=$?
check "progress show from base branch finds the newest unfinished LIGHT task" 0 "most recent unfinished task: ai-sdlc/\.state/progress\.feat_host-check\.md" "$ec" "$out"
check "progress show preserves Tried-and-failed notes across step updates" 0 "double negation bug" "$ec" "$out"
git checkout -q feat/host-check && bash "$CORE/bin/sdlc" progress done >/dev/null && git checkout -q main
out="$(bash "$CORE/bin/sdlc" progress 2>&1)"; ec=$?
check "progress done marks LIGHT task finished so base branch reports no active progress" 0 '^\(no active progress recorded\)$' "$ec" "$out"

# ── Python pack (0.33.0): detect.sh, G0 python pack, G1/G3 ruff concise, G4 ty concise, G5/proof/G12 pytest, upgrade.sh, RISK_RE ──
PYR="$T/pyproj"; mkdir -p "$PYR/ai-sdlc" "$PYR/src" "$PYR/tests" && cd "$PYR" && git init -q -b main . && git config user.email t@t && git config user.name "Py Owner"
cat > pyproject.toml <<'EOF'
[project]
name = "sec-pipeline"
version = "0.1.0"
dependencies = ["pyarrow>=19.0.0", "polars>=1.0", "duckdb>=1.2", "opensearch-py>=2.8", "evtx>=0.8"]

[dependency-groups]
dev = ["pytest>=8.0", "ruff>=0.9", "ty>=0.0.1", "pytest-memray>=1.7; sys_platform != 'win32'"]

[tool.pytest.ini_options]
markers = ["limit_memory: cap test memory with memray on Unix"]
EOF
cat > uv.lock <<'EOF'
version = 1

[[package]]
name = "pyarrow"
version = "19.0.0"

[[package]]
name = "memray"
version = "1.21.0"
EOF
mkdir -p .venv/bin && printf '#!/bin/sh\nexit 0\n' > .venv/bin/python && chmod +x .venv/bin/python
printf 'ai-sdlc/.state/\n.venv/\n' > .gitignore
cat > src/parser.py <<'EOF'
import os
def parse(x: int) -> int:
    return x
EOF
cat > tests/test_parser.py <<'EOF'
def test_parse_ok():
    assert True
EOF
cat > fake_ruff.sh <<'EOF'
#!/usr/bin/env bash
[ "${RUFF_OUTPUT_FORMAT:-}" = "concise" ] || { echo "missing RUFF_OUTPUT_FORMAT=concise"; exit 2; }
if [ "$1" = "check" ]; then shift; fi
if [ "$1" = "--stdin-filename" ]; then
  f="$2"; body="$(cat)"
else
  f="$1"; body="$(cat "$f")"
fi
bad=0
if printf '%s\n' "$body" | grep -q 'import os'; then echo "$f:1:8: F401 [*] \`os\` imported but unused"; bad=1; fi
if printf '%s\n' "$body" | grep -q 'BAD_SYNTAX'; then echo "$f:2:1: invalid-syntax: Expected an expression"; bad=1; fi
if printf '%s\n' "$body" | grep -q 'import sys'; then echo "$f:1:8: F401 [*] \`sys\` imported but unused"; bad=1; fi
exit "$bad"
EOF
cat > fake_ty.sh <<'EOF'
#!/usr/bin/env bash
[ "${TY_OUTPUT_FORMAT:-}" = "concise" ] || { echo "missing TY_OUTPUT_FORMAT=concise"; exit 2; }
bad=0
if grep -q 'OLD_TY_ERR' src/parser.py 2>/dev/null; then echo "src/parser.py:3:5: error[invalid-assignment] old base type error"; bad=1; fi
if grep -q 'NEW_TY_ERR' src/parser.py 2>/dev/null; then echo "src/parser.py:4:5: error[invalid-return-type] new branch type error"; bad=1; fi
[ "$bad" = 1 ] && echo "Found 1 diagnostic"
exit "$bad"
EOF
cat > fake_pytest.sh <<'EOF'
#!/usr/bin/env bash
junit=""
files=""
for a in "$@"; do
  case "$a" in
    --junitxml=*) junit="${a#--junitxml=}" ;;
    -*) ;;
    *.py) files="$files $a" ;;
  esac
done
[ -z "$files" ] && files="tests/test_parser.py"
if [ -n "$junit" ]; then
  mkdir -p "$(dirname "$junit")"
  cat > "$junit" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<testsuite name="pytest" tests="2">
  <testcase classname="tests.test_parser.TestParser" name="test_fast" time="0.010"/>
  <testcase classname="tests.test_parser.TestParser" name="test_fast_2" time="0.020"/>
</testsuite>
XML
  echo "2 passed in 0.03s"
  exit 0
fi
if grep -q 'FAIL_NEW' $files 2>/dev/null; then
  echo "FAILED tests/test_parser.py::test_new_case - AssertionError: boom"
  echo "========================= 1 failed, 1 passed in 0.04s ========================="
  exit 1
fi
if grep -q 'ERR_COLLECT' $files 2>/dev/null; then
  echo "ERROR tests/test_parser.py"
  echo "========================= 1 error in 0.02s ========================="
  exit 1
fi
if grep -q 'NEEDS_V2' $files 2>/dev/null && ! grep -q 'V2_IMPL' src/parser.py 2>/dev/null; then
  echo "FAILED tests/test_parser.py::test_v2 - AssertionError: missing V2_IMPL"
  echo "========================= 1 failed in 0.02s ========================="
  exit 1
fi
if grep -q 'EDGE_MARKER' $files 2>/dev/null && grep -q 'BREAK_EDGE' src/parser.py 2>/dev/null; then
  echo "FAILED tests/test_parser_edge.py::test_edge - AssertionError: edge broken"
  echo "========================= 1 failed in 0.02s ========================="
  exit 1
fi
if grep -q 'PLURAL_MARKER' $files 2>/dev/null && grep -q 'BREAK_PLURAL' src/parser.py 2>/dev/null; then
  echo "FAILED tests/test_parsers.py::test_plural - AssertionError: plural broken"
  echo "========================= 1 failed in 0.02s ========================="
  exit 1
fi
echo "========================= 2 passed in 0.03s ========================="
exit 0
EOF
chmod +x fake_ruff.sh fake_ty.sh fake_pytest.sh
cat > ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_APPS="py"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
SDLC_SUITE_BUDGET=off
SDLC_PYTHON_LOCK_CHECK=off
APP_py_DIR=.
APP_py_PACKS="python"
APP_py_SRC_RE='\.py$'
APP_py_LINT='bash fake_ruff.sh check {files}'
APP_py_TYPECHECK='bash fake_ty.sh check'
APP_py_TYPECHECK_ERR_RE='error\[[a-z0-9-]+\]'
APP_py_TEST='bash fake_pytest.sh'
APP_py_TEST_PARSER='pytest'
APP_py_TEST_SCOPED='bash fake_pytest.sh {tests}'
APP_py_TEST_TIMED='bash fake_pytest.sh --junitxml={out}/junit.xml {files}'
APP_py_TEST_RE='(^|/)(test_[^/]+|[^/]+_test)\.py$'
EOF
printf 'BASELINE_TYPECHECK_py=0\nBASELINE_TEST_FAILED_py=0\nBASELINE_TEST_PASSED_py=2\n' > ai-sdlc/baseline.env
git add -A && git commit -qm "py base"

# detect.sh fingerprints Python stack (uv, ruff, ty, pytest, data/search deps)
out="$(bash "$CORE/skills/init/scripts/detect.sh" 2>&1)"; ec=$?
check "detect.sh detects Python stack with uv, ruff, ty, pytest and data libs" 0 'app: \. kind=python pkg:uv venv:\.venv test:pytest test:pytest-memray lint:ruff type:ty dep:pyarrow dep:polars dep:duckdb dep:opensearch-py dep:evtx' "$ec" "$out"

git checkout -qb feat/py-pack
# G0 python pack: missing .venv fails
mv .venv .venv.bak
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python fails when .venv is missing" 1 'G0 \(py\): \.venv missing ⇒ cd \. && uv sync --locked' "$ec" "$out"
mv .venv.bak .venv

# G0 python pack: banned orjson fails
cp pyproject.toml pyproject.bak
printf '\n# test\nextra = ["orjson>=3.10"]\n' >> pyproject.toml
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python blocks banned orjson dependency" 1 'G0 \(py\): orjson is banned.*CVE-2026-120505' "$ec" "$out"
mv pyproject.bak pyproject.toml

# G0 python pack: pyarrow < 14.0.1 in uv.lock fails
cp uv.lock uv.lock.bak
sed -i.bak 's/19\.0\.0/14.0.0/' uv.lock && rm -f uv.lock.bak2
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python blocks pyarrow < 14.0.1 (CVE-2023-47248)" 1 'G0 \(py\): pyarrow==14\.0\.0 < 14\.0\.1 \(CVE-2023-47248\)' "$ec" "$out"
mv uv.lock.bak uv.lock

# G0 python pack: simultaneous evtx + python-evtx NTFS collision fails
cp pyproject.toml pyproject.bak
printf '\ncoll = ["python-evtx>=0.7"]\n' >> pyproject.toml
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python blocks simultaneous evtx + python-evtx NTFS collision" 1 "G0 \(py\): both 'evtx' and 'python-evtx'" "$ec" "$out"
mv pyproject.bak pyproject.toml

# G0 python pack: clean guarded pytest-memray + limit_memory marker passes with 0 warnings
printf 'note\n' > README.md
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python clean guarded pytest-memray has no Windows warning" 0 'G0 \(py\): Python environment ready' "$ec" "$out"
if printf '%s\n' "$out" | grep -q 'has no Windows wheel'; then echo "FAIL  G0 python falsely warned on guarded pytest-memray"; rc=1; fi
rm -f README.md

# G0 python pack: unguarded pytest-memray warns for Windows VM compatibility
cp pyproject.toml pyproject.bak
sed -i.bak "s/; sys_platform != 'win32'//" pyproject.toml && rm -f pyproject.toml.bak
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python warns when pytest-memray lacks Windows platform marker" 0 'WARN.*pytest-memray/memray has no Windows wheel' "$ec" "$out"
mv pyproject.bak pyproject.toml

# G0 python pack: guarded pytest-memray without limit_memory marker warns about --strict-markers
cp pyproject.toml pyproject.bak
sed -i.bak 's/limit_memory/other_marker/' pyproject.toml && rm -f pyproject.toml.bak
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python warns when limit_memory marker is missing for --strict-markers" 0 'WARN.*limit_memory.*--strict-markers' "$ec" "$out"
mv pyproject.bak pyproject.toml

# RISK_RE_DEFAULT: small source edit + pyproject.toml routes to gatekeeper (not self-review)
printf '# small\n' >> src/parser.py
printf '# comment\n' >> pyproject.toml
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier routes pyproject.toml change to gatekeeper" 3 'gatekeeper — .*pyproject\.toml' "$ec" "$out"
git checkout -- pyproject.toml src/parser.py

# G3 ruff concise: inherited F401 on base is WARN, newly added invalid-syntax / F401 is FAIL
printf '# touch\n' >> src/parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G3 ruff concise warns when only inherited base error exists" 0 'WARN.*G3 \(py\): lint errors in changed files, none added' "$ec" "$out"
printf 'BAD_SYNTAX\n' >> src/parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G3 ruff concise fails when branch adds invalid-syntax error" 1 'G3 \(py\): lint errors ADDED.*src/parser\.py\(1 -> 2 errors\)' "$ec" "$out"
git checkout -- src/parser.py

# G4 ty concise + G5 pytest + G5 PROOF + G12 xunit2 classname fallback
cat > src/parser.py <<'EOF'
import os
# V2_IMPL
def parse(x: int) -> int:
    return x
EOF
cat > tests/test_parser.py <<'EOF'
import pytest, sys

@pytest.mark.skipif(sys.platform == "win32", reason="unix only")
def test_v2():
    # NEEDS_V2
    assert True
EOF
out="$(bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
check "Python --full passes G0, G1 (skipif allowed), G4 ty, G5 pytest, G5 proof (fails on base), and G12 junit-xml (xunit2 classname)" 0 'G5 \(py\): 1 new or changed test file\(s\) fail on main' "$ec" "$out"
check "G12 resolves pytest xunit2 classname without file attribute" 0 'G12 \(py\): 1 changed test file\(s\) within 300 ms/test' "$ec" "$out"

# G1 catches unconditional @pytest.mark.skip
printf '\n@pytest.mark.skip(reason="later")\ndef test_skipped():\n    assert True\n' >> tests/test_parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G1 warns on newly added @pytest.mark.skip" 0 'WARN.*G1: test\(s\) skipped.*@pytest\.mark\.skip' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
git checkout -- tests/test_parser.py

# G4 ty concise catches new type error on branch
printf '# NEW_TY_ERR\n' >> src/parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --prepush --no-cache 2>&1)"; ec=$?
check "G4 ty concise fails on newly added error[invalid-return-type]" 1 'G4 \(py\): 1 type error\(s\) ADDED.*invalid-return-type' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
git checkout -- src/parser.py

# G5 pytest counts collection ERROR (0 failed, 1 error) as failing
printf '# ERR_COLLECT\n' >> tests/test_parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
check "G5 pytest treats collection ERROR (0 failed, 1 error) as a failing test" 1 'G5 \(py.*1 failing test\(s\) ADDED.*tests/test_parser\.py > \(collection error\)' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
git checkout -- tests/test_parser.py

# upgrade.sh proposes TEST_SCOPED and TEST_ALL_RE (including conftest.py) for pytest apps
cat > "$T/py-upgrade.config.sh" <<'EOF'
SDLC_APPS="py"
APP_py_DIR=.
APP_py_TEST='uv run pytest'
APP_py_TEST_PARSER='pytest'
EOF
out="$(SDLC_CONFIG="$T/py-upgrade.config.sh" bash "$CORE/gate/upgrade.sh" 2>&1)"; ec=$?
check "upgrade.sh proposes pytest TEST_SCOPED and TEST_ALL_RE with conftest.py" 0 "APP_py_TEST_SCOPED='uv run pytest \{tests\}'" "$ec" "$out"
check "upgrade.sh includes conftest.py in pytest TEST_ALL_RE" 0 'APP_py_TEST_ALL_RE=.*conftest' "$ec" "$out"

# ── Data/Search/Security checklists & OpenSearch doctor check (0.34.0) ──
out="$(bash "$CORE/bin/sdlc" checklist python-data-io 2>&1)"; ec=$?
check "checklist python-data-io loads with PA-01 and XP-01 rules" 0 'PA-01 Unbounded materialization' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" checklist opensearch-ecs 2>&1)"; ec=$?
check "checklist opensearch-ecs loads with flat_object and streaming_bulk rules" 0 'flat_object' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" checklist security 2>&1)"; ec=$?
check "checklist security includes safe_extract untrusted archive rules" 0 'safe_extract\(\)' "$ec" "$out"
cat >> ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_CHECKLIST_MAP='
\.py$|silent-failure python-data-io
(opensearch|ecs|mapping|search|ingest).*\.py$|opensearch-ecs
'
EOF
printf 'def extract(): pass\n' > src/safe_extract.py
printf 'def bulk_index(): pass\n' > src/opensearch_ingest.py
out="$(bash "$CORE/bin/sdlc" checklists-for-diff 2>&1)"; ec=$?
check "checklists-for-diff routes Python data/search/archive paths to python-data-io, opensearch-ecs, and security" 0 'opensearch-ecs.*python-data-io.*security' "$ec" "$out"
rm -f src/safe_extract.py src/opensearch_ingest.py
printf '65530\n' > "$T/max_map_count_low"
out="$(SDLC_MAX_MAP_COUNT_FILE="$T/max_map_count_low" bash "$CORE/bin/sdlc" doctor 2>&1)"; ec=$?
check "doctor warns when vm.max_map_count < 262144 for OpenSearch projects" 0 'opensearch: WARN vm\.max_map_count=65530 < 262144' "$ec" "$out"
printf '262144\n' > "$T/max_map_count_ok"
out="$(SDLC_MAX_MAP_COUNT_FILE="$T/max_map_count_ok" bash "$CORE/bin/sdlc" doctor 2>&1)"; ec=$?
check "doctor reports ok when vm.max_map_count >= 262144 for OpenSearch projects" 0 'opensearch: vm\.max_map_count=262144 \(ok\)' "$ec" "$out"

# ── Valhuntir / Python parity (0.37.0): detect docs-only, G3 FORMAT, tests_for prefix, python -m pytest, DFIR security ──
# 1. detect.sh classifies docs/requirements.txt (mkdocs/sphinx) as docs-only, real pip dir + hatchling pyproject as pkg:pip
mkdir -p docs worker
printf 'mkdocs>=1.6.1\nmkdocs-material>=9.7.7\n' > docs/requirements.txt
printf 'requests>=2.31\n' > worker/requirements.txt
mv uv.lock uv.lock.bak
out="$(bash "$CORE/skills/init/scripts/detect.sh" 2>&1)"; ec=$?
check "detect.sh marks docs/requirements.txt (mkdocs) as docs-only" 0 'app: docs kind=docs-only\(not an app\?\)' "$ec" "$out"
check "detect.sh still detects real pip sub-app requirements.txt" 0 'app: worker kind=python pkg:pip' "$ec" "$out"
check "detect.sh detects pyproject.toml without uv.lock as pkg:pip" 0 'app: \. kind=python pkg:pip' "$ec" "$out"
# G0 missing .venv hint for pyproject.toml without uv.lock mentions pip install -e '.[dev]'
mv .venv .venv.bak
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python hint for pyproject.toml without uv.lock mentions pip install -e" 1 "pip install -e '\.\[dev\]'" "$ec" "$out"
mv .venv.bak .venv
mv uv.lock.bak uv.lock
rm -rf docs worker

# 2. G3 FORMAT runs independently of LINT (keeps base-lint comparison intact) and catches unformatted files
cat > fake_fmt.sh <<'EOF'
#!/usr/bin/env bash
bad=0
for f in "$@"; do
  case "$f" in -*) continue ;; esac
  if grep -q 'NEEDS_FMT' "$f" 2>/dev/null; then
    echo "Would reformat: $f"
    bad=1
  fi
done
exit "$bad"
EOF
chmod +x fake_fmt.sh
cp ai-sdlc/sdlc.config.sh ai-sdlc/sdlc.config.bak
echo "APP_py_FORMAT='bash fake_fmt.sh --check {files}'" >> ai-sdlc/sdlc.config.sh
printf '# fmt clean touch\n' >> src/parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G3 FORMAT passes on formatted file while LINT base-compare still warns" 0 'G3 format \(py\): 1 file\(s\) format-clean' "$ec" "$out"
printf '# NEEDS_FMT\n' >> src/parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G3 FORMAT fails on unformatted changed file with Would reformat output" 1 'G3 format \(py\): formatting required.*Would reformat: src/parser\.py' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
# doctor shows FORMAT field
out="$(bash "$CORE/bin/sdlc" doctor 2>&1)"; ec=$?
check "doctor displays APP_py_FORMAT" 0 'py[[:space:]]+FORMAT[[:space:]]+bash fake_fmt\.sh' "$ec" "$out"
mv ai-sdlc/sdlc.config.bak ai-sdlc/sdlc.config.sh
git checkout -- src/parser.py
rm -f fake_fmt.sh

# 3. tests_for() matches behavioral test_<stem>_*.py files (and ignores test_<stem>s.py) when ONLY src/parser.py changes
cat > tests/test_parser_edge.py <<'EOF'
def test_edge():
    # EDGE_MARKER
    assert True
EOF
cat > tests/test_parsers.py <<'EOF'
def test_unrelated_plural():
    # PLURAL_MARKER
    assert True
EOF
cp ai-sdlc/sdlc.config.sh ai-sdlc/sdlc.config.bak
sed -i.bak 's/^SDLC_BASE_BRANCH=main$/SDLC_BASE_BRANCH=feat\/py-pack/' ai-sdlc/sdlc.config.sh && rm -f ai-sdlc/sdlc.config.sh.bak
git add tests/test_parser_edge.py tests/test_parsers.py fake_pytest.sh && git commit -qm "add prefix tests"
git checkout -qb feat/py-prefix
printf '# BREAK_EDGE\n' >> src/parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
check "G5 scoped tests_for matches test_<stem>_*.py on source-only edit" 1 'G5 \(py.*1 failing test\(s\) ADDED.*test_parser_edge\.py > test_edge' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
git checkout -- src/parser.py
printf '# BREAK_PLURAL\n' >> src/parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
check "G5 scoped tests_for does not falsely match test_<stem>s.py" 0 'G5 \(py · related tests\): 2 passed' "$ec" "$out"
git checkout -- src/parser.py
git checkout -q feat/py-pack && git branch -qD feat/py-prefix
mv ai-sdlc/sdlc.config.bak ai-sdlc/sdlc.config.sh

# 4. upgrade.sh and speed.sh handle .venv/bin/python -m pytest and Windows .venv/Scripts/python.exe -m pytest
cat > "$T/py-venv-mod.config.sh" <<'EOF'
SDLC_APPS="py pywin"
APP_py_DIR=.
APP_py_TEST='.venv/bin/python -m pytest tests/ -v'
APP_py_TEST_PARSER='pytest'
APP_pywin_DIR=.
APP_pywin_TEST='.venv/Scripts/python.exe -m pytest tests/'
APP_pywin_TEST_PARSER='pytest'
EOF
out="$(SDLC_CONFIG="$T/py-venv-mod.config.sh" bash "$CORE/gate/upgrade.sh" 2>&1)"; ec=$?
check "upgrade.sh preserves .venv/bin/python -m pytest launcher in TEST_SCOPED" 0 "APP_py_TEST_SCOPED='\.venv/bin/python -m pytest \{tests\}'" "$ec" "$out"
check "upgrade.sh preserves .venv/Scripts/python.exe -m pytest launcher in TEST_SCOPED" 0 "APP_pywin_TEST_SCOPED='\.venv/Scripts/python\.exe -m pytest \{tests\}'" "$ec" "$out"
check "upgrade.sh reports G12 timed command with .venv/bin/python -m pytest" 0 '\.venv/bin/python -m pytest -o addopts= -o junit_family=xunit1' "$ec" "$out"

# 5. SECURITY_RE_DEFAULT catches DFIR/crypto/execution modules and security checklist has subprocess/MCP/ledger rules
mkdir -p src/commands
for sf in src/passphrase.py src/keys.py src/ledger.py src/ledger_verify.py src/credentials.py src/controls.py src/commands/approve.py src/commands/execute.py; do
  printf 'x = 1\n' > "$sf"
  out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
  check "SECURITY_RE_DEFAULT routes $sf to gatekeeper" 3 "risky path: $sf \(SDLC_SECURITY_RE\)" "$ec" "$out"
  rm -f "$sf"
done
rmdir src/commands 2>/dev/null || true
out="$(bash "$CORE/bin/sdlc" checklist security 2>&1)"; ec=$?
check "checklist security includes subprocess shell=False and signed ledger rules" 0 'shell=False' "$ec" "$out"
check "checklist security includes signed decision ledger integrity rule" 0 'signed decision ledgers' "$ec" "$out"

# ── Coexistence, doctor controls drift, and SDLC_CHECKPOINTS (0.38.0) ──
# 1. checkpoints new scaffolds runbook template
out="$(bash "$CORE/bin/sdlc" checkpoints new vhir-smoke 2>&1)"; ec=$?
check "sdlc checkpoints new scaffolds ai-sdlc/checkpoints/vhir-smoke.md" 0 'created ai-sdlc/checkpoints/vhir-smoke\.md' "$ec" "$out"
check "checkpoint runbook template contains 4 structured sections" 0 'Khi nào cần kích hoạt' 0 "$(cat ai-sdlc/checkpoints/vhir-smoke.md)"

# 2. Configure SDLC_CHECKPOINTS and test matching by stage, --brief, --check, gate --full NOTE, and sdlc ready
cp ai-sdlc/sdlc.config.sh ai-sdlc/sdlc.config.cpbak
cat >> ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_CHECKPOINTS='
INTAKE|src/parser\.py$|parser design note|Verify schema contract first
VERIFY,HANDOFF|(^|/)(client_setup|parser|ledger)\.py$|^setup-client-|vhir SIFT smoke test|ai-sdlc/checkpoints/vhir-smoke.md
'
EOF
out="$(bash "$CORE/bin/sdlc" checkpoints --stage INTAKE src/parser.py 2>&1)"; ec=$?
check "sdlc checkpoints matches INTAKE stage rule" 0 'CHECKPOINT \[INTAKE\]: parser design note' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" checkpoints --stage VERIFY --check src/parser.py 2>&1)"; ec=$?
check "sdlc checkpoints --check exits 3 when VERIFY checkpoint matches and embeds runbook" 3 'CHECKPOINT \[VERIFY,HANDOFF\]: vhir SIFT smoke test' "$ec" "$out"
check "sdlc checkpoints embeds runbook body from ai-sdlc/checkpoints/vhir-smoke.md" 0 'Làm xong thì làm gì tiếp' 0 "$out"
out="$(bash "$CORE/bin/sdlc" checkpoints --stage VERIFY --check src/unrelated.py 2>&1)"; ec=$?
check "sdlc checkpoints --check exits 0 (none) when no checkpoint matches" 0 '^none$' "$ec" "$out"

# 3. gate --full prints non-blocking CHECKPOINTS NOTE (stays green!) and sdlc ready keeps 'ready:   yes' as last line
printf '# cp touch\n' >> src/parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
check "gate --full prints non-blocking CHECKPOINTS NOTE when diff matches SDLC_CHECKPOINTS" 0 '\[ NOTE \] vhir SIFT smoke test \(ai-sdlc/checkpoints/vhir-smoke\.md\)' "$ec" "$out"
bash "$CORE/bin/sdlc" diff --stat >/dev/null 2>&1
SDLC_CALLER=gatekeeper bash "$CORE/bin/sdlc" review mark PASS >/dev/null 2>&1
out="$(bash "$CORE/bin/sdlc" ready 2>&1)"; ec=$?
check "sdlc ready surfaces matching external checkpoints" 0 'checks:  external checkpoint\(s\) apply: vhir SIFT smoke test' "$ec" "$out"
check "sdlc ready preserves 'ready:   yes' on final line" 0 '^ready:   yes$' 0 "$(printf '%s\n' "$out" | tail -1)"

# 4. doctor checks controls drift, global Valhuntir conflict, and configured checkpoints count
mkdir -p .claude && cp "$CORE/templates/project/settings.local.json" .claude/settings.local.json
cat > "$T/global-vhir.json" <<'EOF'
{"hooks":{"PostToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"~/.vhir/hooks/forensic-audit.sh"}]}]}}
EOF
out="$(SDLC_GLOBAL_CLAUDE_SETTINGS="$T/global-vhir.json" bash "$CORE/bin/sdlc" doctor 2>&1)"; ec=$?
check "doctor reports controls ok when settings.local.json has deny rules" 0 'controls: ok' "$ec" "$out"
check "doctor warns on global Valhuntir hooks conflict with CLAUDE_CONFIG_DIR tip" 0 'conflict: WARN global Claude settings.*CLAUDE_CONFIG_DIR=~/.claude-dev' "$ec" "$out"
check "doctor reports configured SDLC_CHECKPOINTS count" 0 'checks:   2 external checkpoint rule\(s\) configured' "$ec" "$out"
out="$(SDLC_HOOKS=off bash "$CORE/bin/sdlc" doctor 2>&1)"; ec=$?
check "doctor warns when SDLC_HOOKS=off" 0 'controls: WARN SDLC_HOOKS=off' "$ec" "$out"
mv ai-sdlc/sdlc.config.cpbak ai-sdlc/sdlc.config.sh
git checkout -- src/parser.py
rm -rf .claude ai-sdlc/checkpoints

# ── Valhuntir live smoke-test fixes (0.38.1): PYTHONPATH in run_at_base, baseline abort guard ──
# 1. run_at_base prepends worktree src/ to PYTHONPATH so editable installs load merge-base code (not feature branch)
mkdir -p "$T/py-edit-check"
cat > "$T/py-edit-check/fake_pytest_pp.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${PYTHONPATH:-}" > "$PP_OUT"
echo "FAILED tests/test_parser.py::test_x - AssertionError"
echo "========================= 1 failed in 0.01s ========================="
exit 1
EOF
chmod +x "$T/py-edit-check/fake_pytest_pp.sh"
cp ai-sdlc/sdlc.config.sh ai-sdlc/sdlc.config.ppbak
sed -i.bak "s|APP_py_TEST_SCOPED=.*|APP_py_TEST_SCOPED='bash $T/py-edit-check/fake_pytest_pp.sh {tests}'|" ai-sdlc/sdlc.config.sh && rm -f ai-sdlc/sdlc.config.sh.bak
printf '\ndef test_pp_probe():\n    assert True\n' >> tests/test_parser.py
out="$(PP_OUT="$T/py-edit-check/pp.txt" bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)" || true
pp_val="$(cat "$T/py-edit-check/pp.txt" 2>/dev/null || true)"
check "run_at_base prepends throw-away worktree src/ to PYTHONPATH for Python editable installs" 0 '/base/src:' 0 "$pp_val"
mv ai-sdlc/sdlc.config.ppbak ai-sdlc/sdlc.config.sh
git checkout -- tests/test_parser.py

# 2. baseline init refuses to write BASELINE_TEST_PASSED=0 or suite-time on collection abort (1 error, 0 passed)
cp ai-sdlc/baseline.env ai-sdlc/baseline.env.bak
rm -f ai-sdlc/baseline.env ai-sdlc/.state/suite-time-py
printf '# ERR_COLLECT\n' >> tests/test_parser.py
out="$(bash "$CORE/bin/sdlc" baseline init 2>&1)"; ec=$?
check "baseline init reports suite aborted when 1 error and 0 passed" 1 'suite aborted with 1 error\(s\) and 0 passed' "$ec" "$out"
if grep -q '^BASELINE_TEST_PASSED_py=' ai-sdlc/baseline.env 2>/dev/null || [ -f ai-sdlc/.state/suite-time-py ]; then
  echo "FAIL  baseline init wrote BASELINE_TEST_PASSED_py or suite-time on collection abort"; rc=1
else
  echo "PASS  baseline init writes neither BASELINE_TEST_PASSED_py nor suite-time on collection abort"
fi
mv ai-sdlc/baseline.env.bak ai-sdlc/baseline.env
git checkout -- tests/test_parser.py

# ── uv workspace monorepo, .sh/.ps1 code & installer review, G2 basic-auth URL secrets, compact owners (0.39.0) ──
# 1. G0 python pack + root uv.lock dep scan work for a workspace sub-app (packages/sub) when .venv and uv.lock live only at repo root
mkdir -p packages/sub/src/sub_pkg packages/sub/tests
cat > packages/sub/pyproject.toml <<'EOF'
[project]
name = "sub-pkg"
version = "0.1.0"
dependencies = []
EOF
printf 'def ok(): return 1\n' > packages/sub/src/sub_pkg/__init__.py
cp ai-sdlc/sdlc.config.sh ai-sdlc/sdlc.config.monobak
cat >> ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_APPS="py sub"
APP_sub_DIR="packages/sub"
APP_sub_PACKS="python"
APP_sub_SRC_RE='^packages/sub/.*\.py$'
EOF
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python accepts repo-root .venv for uv workspace sub-app packages/sub" 0 'G0 \(sub\): Python environment ready' "$ec" "$out"
# Root uv.lock CVE guard also protects workspace sub-app packages/sub
cp uv.lock uv.lock.monobak
printf '\n[[package]]\nname = "orjson"\nversion = "3.10.0"\n' >> uv.lock
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python checks repo-root uv.lock CVEs for workspace sub-app packages/sub" 1 'G0 \(sub\): orjson is banned' "$ec" "$out"
mv uv.lock.monobak uv.lock
mv ai-sdlc/sdlc.config.monobak ai-sdlc/sdlc.config.sh
rm -rf packages

# 2. G2 catches embedded basic-auth credentials in OpenSearch/DB URLs and PyPI/HF tokens (without flagging short placeholders)
printf 'U = "https://admin:SuperSecretPass123!@127.0.0.1:9200"\n' > src/url_secret.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G2 flags embedded basic-auth credentials in OpenSearch/HTTP URLs" 1 'G2: possible secret in diff:.*https://admin:SuperSecretPass123!' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
rm -f src/url_secret.py

# 3. .sh / .ps1 scripts count as code changes (sdlc ready requires gate+review) and installer scripts route to gatekeeper + security checklist
printf '#!/bin/sh\necho setup\n' > setup-client-linux.sh
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier routes setup-client-linux.sh to gatekeeper via SDLC_SECURITY_RE" 3 'risky path: setup-client-linux\.sh \(SDLC_SECURITY_RE\)' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" checklists-for-diff 2>&1)"; ec=$?
check "checklists-for-diff includes security for setup-client-linux.sh" 0 'security' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" ready 2>&1)"; ec=$?
check "sdlc ready refuses unverified/unreviewed .sh/.ps1 changes (not bypassed as docs)" 1 'ready:   NO' "$ec" "$out"
rm -f setup-client-linux.sh ai-sdlc/.state/reviewed-tree ai-sdlc/.state/review-log
printf '#!/bin/sh\necho tiny\n' > helper_util.sh
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier allows self-review for small non-security helper .sh script" 0 '^self — 2 changed source line' "$ec" "$out"
rm -f helper_util.sh

# ── Python G0 runtime version & filelock/py7zr CVEs + G1 pytest xfail (0.40.0) ──
# 1. G0 blocks CPython 3.14.0-3.14.4 Incremental GC bug and accepts 3.14.5
cp .venv/bin/python .venv/bin/python.bak
printf '#!/bin/sh\necho "Python 3.14.2"\n' > .venv/bin/python && chmod +x .venv/bin/python
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python blocks CPython 3.14.2 Incremental GC bug" 1 'G0 \(py\): \.venv uses CPython 3\.14\.2.*Incremental GC bug' "$ec" "$out"
printf '#!/bin/sh\necho "Python 3.14.5"\n' > .venv/bin/python && chmod +x .venv/bin/python
printf 'note\n' > README.md
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python accepts CPython 3.14.5" 0 'G0 \(py\): Python environment ready' "$ec" "$out"
# 2. G0 blocks .venv Python below pyproject.toml requires-python
cp pyproject.toml pyproject.v40bak
sed -i.bak 's/^version = "0\.1\.0"/version = "0.1.0"\nrequires-python = ">=3.11"/' pyproject.toml && rm -f pyproject.toml.bak
printf '#!/bin/sh\necho "Python 3.9.6"\n' > .venv/bin/python && chmod +x .venv/bin/python
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python blocks .venv Python 3.9.6 when requires-python is >=3.11" 1 "G0 \(py\): \.venv uses Python 3\.9\.6, which does not satisfy requires-python '>=3\.11'" "$ec" "$out"
printf '#!/bin/sh\necho "Python 3.12.7"\n' > .venv/bin/python && chmod +x .venv/bin/python
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python accepts .venv Python 3.12.7 for requires-python >=3.11" 0 'G0 \(py\): Python environment ready' "$ec" "$out"
mv pyproject.v40bak pyproject.toml
mv .venv/bin/python.bak .venv/bin/python
# 3. G0 blocks vulnerable filelock (<3.20.3 and 3.22.0..4.2.0) and py7zr (<=1.1.2)
cp uv.lock uv.lock.v40bak
printf '\n[[package]]\nname = "filelock"\nversion = "3.20.0"\n' >> uv.lock
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python blocks filelock < 3.20.3 (CVE-2025-68146)" 1 'G0 \(py\): filelock==3\.20\.0 < 3\.20\.3 \(CVE-2025-68146' "$ec" "$out"
cp uv.lock.v40bak uv.lock
printf '\n[[package]]\nname = "filelock"\nversion = "3.22.0"\n' >> uv.lock
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python blocks filelock 3.22.0..4.2.0 (GHSA-fq56-3cx3-fjxp)" 1 'G0 \(py\): filelock==3\.22\.0 in 3\.22\.0\.\.4\.2\.0 \(GHSA-fq56-3cx3-fjxp' "$ec" "$out"
cp uv.lock.v40bak uv.lock
printf '\n[[package]]\nname = "filelock"\nversion = "4.2.1"\n\n[[package]]\nname = "py7zr"\nversion = "1.1.3"\n' >> uv.lock
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python accepts patched filelock 4.2.1 and py7zr 1.1.3" 0 'G0 \(py\): Python environment ready' "$ec" "$out"
cp uv.lock.v40bak uv.lock
printf '\n[[package]]\nname = "py7zr"\nversion = "1.1.2"\n' >> uv.lock
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G0 python blocks py7zr <= 1.1.2 (CVE-2026-23879/55195/55206)" 1 'G0 \(py\): py7zr==1\.1\.2 < 1\.1\.3 \(CVE-2026-23879' "$ec" "$out"
mv uv.lock.v40bak uv.lock
rm -f README.md
# 4. G1 warns on newly added @pytest.mark.xfail and pytest.xfail()
printf '\n@pytest.mark.xfail(reason="hiding fail")\ndef test_hidden_fail():\n    assert False\n' >> tests/test_parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G1 warns on newly added @pytest.mark.xfail in changed test file" 0 'WARN \] G1: test\(s\) skipped by this change.*@pytest\.mark\.xfail' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
git checkout -- tests/test_parser.py
printf '\ndef test_inline_xfail():\n    pytest.xfail("later")\n' >> tests/test_parser.py
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
check "G1 warns on newly added pytest.xfail() in changed test file" 0 'WARN \] G1: test\(s\) skipped by this change.*pytest\.xfail' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
git checkout -- tests/test_parser.py

# ── Python import-aware tests_for & one-shot sdlc review context (0.41.0) ──
# 1. tests_for for Python includes indirect test files that import a changed module, respects SDLC_PYTHON_TEST_IMPORT_MAX cap & off
cat > "$T/py-imp-pytest.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$IMP_ARGS_FILE"
echo "========================= 2 passed in 0.02s ========================="
exit 0
EOF
chmod +x "$T/py-imp-pytest.sh"
cp ai-sdlc/sdlc.config.sh ai-sdlc/sdlc.config.impbak
printf 'from parser import parse\ndef test_consumer_a():\n    assert parse(1) == 1\n' > tests/test_alpha_consumer.py
printf 'import parser\ndef test_consumer_b():\n    assert parser.parse(2) == 2\n' > tests/test_beta_consumer.py
printf 'def test_unrelated():\n    assert True\n' > tests/test_unrelated_other.py
git add tests/test_alpha_consumer.py tests/test_beta_consumer.py tests/test_unrelated_other.py && git commit -qm "add indirect consumer tests"
sed -i.bak 's/^SDLC_BASE_BRANCH=main$/SDLC_BASE_BRANCH=feat\/py-pack/' ai-sdlc/sdlc.config.sh && rm -f ai-sdlc/sdlc.config.sh.bak
sed -i.bak "s|APP_py_TEST_SCOPED=.*|APP_py_TEST_SCOPED='bash $T/py-imp-pytest.sh {tests}'|" ai-sdlc/sdlc.config.sh && rm -f ai-sdlc/sdlc.config.sh.bak
git checkout -qb feat/py-imp
printf '# import probe\n' >> src/parser.py
out="$(IMP_ARGS_FILE="$T/imp-args.txt" bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
imp_args="$(cat "$T/imp-args.txt" 2>/dev/null || true)"
check "G5 Python tests_for includes indirect test files importing changed module" 0 'tests/test_alpha_consumer\.py' "$ec" "$imp_args"
check "G5 Python tests_for includes 'import mod' test files too" 0 'tests/test_beta_consumer\.py' 0 "$imp_args"
case "$imp_args" in *test_unrelated_other.py*) echo "FAIL  G5 Python tests_for falsely included unrelated test file: $imp_args"; rc=1 ;; *) echo "PASS  G5 Python tests_for excludes unrelated test files" ;; esac
out="$(SDLC_PYTHON_TEST_IMPORT_MAX=1 IMP_ARGS_FILE="$T/imp-args.txt" bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
check "G5 Python tests_for caps extra importers at SDLC_PYTHON_TEST_IMPORT_MAX=1 and notes overflow" 0 'G5 python import scan: matched 2 test file\(s\), running first 1 \(SDLC_PYTHON_TEST_IMPORT_MAX=1' "$ec" "$out"
out="$(SDLC_PYTHON_TEST_IMPORT_MAX=off IMP_ARGS_FILE="$T/imp-args.txt" bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
imp_off="$(cat "$T/imp-args.txt" 2>/dev/null || true)"
case "$imp_off" in *test_alpha_consumer.py*) echo "FAIL  SDLC_PYTHON_TEST_IMPORT_MAX=off still included importer: $imp_off"; rc=1 ;; *) echo "PASS  SDLC_PYTHON_TEST_IMPORT_MAX=off reverts to name matching only" ;; esac

# 2. sdlc review context bundles gate, review status, diff --stat, checklists, rules, specs, and e2e in one command
out="$(IMP_ARGS_FILE="$T/imp-args.txt" bash "$CORE/bin/sdlc" review context 2>&1)"; ec=$?
check "sdlc review context exits 0 and prints gate + review status + diff + checklists + rules + specs + e2e" 0 '── gate ──.*gate exit: 0.*── review status ──.*── diff --stat ──.*src/parser\.py.*── checklists ──.*── rules ──.*── specs ──.*── e2e ──.*off \(SDLC_E2E=off\)' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"

# ── Reviewer Provenance Gate (0.42.0): review-seen, green gate / --pre-existing, --evidence file:line ──
rm -f ai-sdlc/.state/review-seen ai-sdlc/.state/reviewed-tree ai-sdlc/.state/review-log
out="$(bash "$CORE/bin/sdlc" review mark PASS 2>&1)"; ec=$?
check "review mark PASS refused when no review context/diff recorded on this tree" 3 'refused: no review context/diff recorded on this exact code' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" review mark BLOCK 2>&1)"; ec=$?
check "review mark BLOCK refused when no review context/diff recorded on this tree" 3 'refused: no review context/diff recorded on this exact code' "$ec" "$out"
bash "$CORE/bin/sdlc" diff --stat >/dev/null 2>&1
rm -f ai-sdlc/.state/last-green-tree
out="$(bash "$CORE/bin/sdlc" review mark PASS 2>&1)"; ec=$?
check "review mark PASS refused when no green gate --full exists on this tree" 3 'refused: no green gate --full on this code' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" review mark PASS --pre-existing "base branch already fails test_legacy" 2>&1)"; ec=$?
check "review mark PASS --pre-existing records verdict when base gate is pre-existing red" 0 'review recorded: PASS on feat/py-imp' "$ec" "$out"
check "review mark PASS --pre-existing logs reason to decisions.log" 0 'gatekeeper PASS with pre-existing red gate.*base branch already fails test_legacy' 0 "$(cat ai-sdlc/decisions.log 2>/dev/null || true)"
out="$(bash "$CORE/bin/sdlc" review status 2>&1)"; ec=$?
check "review status stays unchanged immediately after PASS --pre-existing logs to decisions.log" 0 'unchanged since the last review \(PASS\)' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" review mark BLOCK --evidence src/does_not_exist.py:1 2>&1)"; ec=$?
check "review mark BLOCK refuses nonexistent --evidence file" 3 'refused: invalid --evidence:.*file does not exist' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" review mark BLOCK --evidence src/parser.py:9999 2>&1)"; ec=$?
check "review mark BLOCK refuses out-of-range --evidence line" 3 'refused: invalid --evidence:.*line out of range' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" review mark BLOCK --evidence ../outside.py:1 2>&1)"; ec=$?
check "review mark BLOCK refuses --evidence path escaping repository" 3 'refused: invalid --evidence:.*resolves outside the repository' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" review mark BLOCK --evidence src/parser.py:1-2 2>&1)"; ec=$?
check "review mark BLOCK accepts valid --evidence file:start-end" 0 'review recorded: BLOCK on feat/py-imp' "$ec" "$out"
IMP_ARGS_FILE="$T/imp-args.txt" bash "$CORE/bin/sdlc" review context >/dev/null 2>&1
out="$(bash "$CORE/bin/sdlc" review mark PASS 2>&1)"; ec=$?
check "review mark PASS succeeds cleanly after review context + green gate" 0 'review recorded: PASS on feat/py-imp' "$ec" "$out"

git checkout -- src/parser.py
git checkout -q feat/py-pack && git branch -qD feat/py-imp
rm -f "$T/imp-args.txt" ai-sdlc/decisions.log
mv ai-sdlc/sdlc.config.impbak ai-sdlc/sdlc.config.sh

# ── Cloud checklists, infrastructure as code, foreign keys without an index (0.43.0) ──
CL="$T/cloud"; mkdir -p "$CL/ai-sdlc" "$CL/api/src" "$CL/api/prisma/migrations/001_init" "$CL/infra" && cd "$CL" && git init -q -b main . && git config user.email t@t && git config user.name t
cat > ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_APPS="api"
SDLC_BASE_BRANCH=main
SDLC_PROTECTED_BRANCHES="main"
SDLC_E2E=off
APP_api_DIR=api
APP_api_SRC_RE='\.ts$'
APP_api_PACKS=prisma
PRISMA_CLIENT_STAMP=api/client.stamp
EOF
cp ai-sdlc/sdlc.config.sh "$T/cloud.config.sh"
printf 'ai-sdlc/\napi/client.stamp\n' > .gitignore
printf 'datasource db {\n  provider = "postgresql"\n}\n' > api/prisma/schema.prisma
cat > api/prisma/migrations/001_init/migration.sql <<'EOF'
CREATE TABLE "User" ("id" TEXT NOT NULL, CONSTRAINT "User_pkey" PRIMARY KEY ("id"));
CREATE TABLE "Post" ("id" TEXT NOT NULL, "ownerId" TEXT, CONSTRAINT "Post_pkey" PRIMARY KEY ("id"));
ALTER TABLE "Post" ADD CONSTRAINT "Post_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id");
EOF
printf 'export const a = 1;\n' > api/src/a.ts
printf 'resource "aws_db_instance" "main" {}\n' > infra/old.tf
git add -A && git commit -qm base && git checkout -qb feat/cloud; touch api/client.stamp
cfd() { bash "$CORE/bin/sdlc" checklists-for-diff 2>&1; }

printf 'export const b = "https://fonts.googleapis.com/css";\n' > api/src/a.ts
check "a font URL loads no cloud checklist" 0 '^core $' 0 "$(cfd)"
git checkout -q -- api/src/a.ts
printf 'terraform {\n  required_providers {\n    vngcloud = { source = "vngcloud/vngcloud" }\n  }\n}\n' > infra/vng.tf
check "another provider whose name ends in gcloud is not Google Cloud" 0 '^core $' 0 "$(cfd)"
printf 'gcloud run deploy api\n' > infra/deploy.txt
check "a gcloud command loads cloud-gcp" 0 '^cloud-gcp core $' 0 "$(cfd)"; rm infra/vng.tf infra/deploy.txt
printf '{ "dependencies": { "@aws-sdk/client-s3": "3" } }\n' > api/package.json; printf 'Use boto3 and gcloud here\n' > notes.md
check "package.json and docs load no cloud checklist" 0 '^core $' 0 "$(cfd)"; rm api/package.json notes.md
printf 'import { S3Client } from "@aws-sdk/client-s3";\n' > api/src/a.ts
check "an AWS SDK import loads cloud-aws without a config line" 0 '^cloud-aws core $' 0 "$(cfd)"
printf 'import { BigQuery } from "@google-cloud/bigquery";\n' > "api/src/big query.ts"
check "a Google Cloud import loads cloud-gcp too (file name with a space)" 0 '^cloud-aws cloud-gcp core $' 0 "$(cfd)"
echo 'SDLC_CLOUD_CHECKLISTS=off' >> ai-sdlc/sdlc.config.sh
check "SDLC_CLOUD_CHECKLISTS=off loads none" 0 '^core $' 0 "$(cfd)"; cp "$T/cloud.config.sh" ai-sdlc/sdlc.config.sh
rm "api/src/big query.ts"; git checkout -q -- api/src/a.ts
git rm -q infra/old.tf
check "a deleted Terraform file still loads its cloud's checklist" 0 '^cloud-aws core $' 0 "$(cfd)"
git reset -q --hard; mkdir -p infra
for c in cloud-aws cloud-gcp cloud-k8s; do out="$(bash "$CORE/bin/sdlc" checklist "$c" 2>&1)"; ec=$?; check "checklist $c loads" 0 '^BLOCK if:' "$ec" "$out"; done

printf 'services:\n  db:\n    image: postgres\n' > infra/compose.yaml
out="$(bash "$CORE/bin/sdlc" ready 2>&1)"; ec=$?
check "a plain YAML file is still no source file" 0 'no source file changed' "$ec" "$out"; rm infra/compose.yaml
printf 'apiVersion: apps/v1\nkind: Deployment\n' > infra/deployment.yaml
check "a Kubernetes manifest loads cloud-k8s" 0 '^cloud-k8s core $' 0 "$(cfd)"
out="$(bash "$CORE/bin/sdlc" ready 2>&1)"; ec=$?
check "ready: a manifest-only branch needs a gate and a review" 1 'no green gate --full on this code' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" review tier 2>&1)"; ec=$?
check "review tier: a one-line manifest goes to the gatekeeper" 3 'infrastructure file: infra/deployment.yaml \(SDLC_INFRA_REVIEW\)' "$ec" "$out"
rm infra/deployment.yaml; printf 'resource "google_storage_bucket" "b" {}\n' > infra/new.tf
out="$(bash "$CORE/bin/sdlc" review needed 2>&1)"; ec=$?
check "review needed: a Terraform-only change is code" 0 'no recorded review' "$ec" "$out"
out="$(bash "$CORE/gate/sdlc-gate.sh" --full --no-cache 2>&1)"; ec=$?
check "gate --full is green on a Terraform-only change" 0 'G2: no secrets found' "$ec" "$out"
echo 'SDLC_INFRA_REVIEW=off' >> ai-sdlc/sdlc.config.sh
out="$(bash "$CORE/bin/sdlc" ready 2>&1)"; ec=$?
check "SDLC_INFRA_REVIEW=off: Terraform counts as before" 0 'no source file changed' "$ec" "$out"
cp "$T/cloud.config.sh" ai-sdlc/sdlc.config.sh; rm infra/new.tf

mkdir -p api/prisma/migrations/002_add; M2=api/prisma/migrations/002_add/migration.sql
cat > "$M2" <<'EOF'
-- FOREIGN KEY ("commentedOut") REFERENCES
CREATE TABLE "Tag" ("id" TEXT PRIMARY KEY, "slug" TEXT UNIQUE, "postId" TEXT, "userId" TEXT, "secondId" TEXT, "ginId" TEXT, "createdById" TEXT);
CREATE INDEX "Tag_userId_idx" ON "Tag"("userId", "secondId");
CREATE INDEX "Tag_ginId_idx" ON "Tag" USING GIN ("ginId");
ALTER TABLE "Tag" ADD CONSTRAINT "f1" FOREIGN KEY ("postId") REFERENCES "Post"("id");
ALTER TABLE "Tag" ADD CONSTRAINT "f2" FOREIGN KEY ("userId") REFERENCES "User"("id");
ALTER TABLE "Tag" ADD CONSTRAINT "f3" FOREIGN KEY ("secondId") REFERENCES "User"("id");
ALTER TABLE "Tag" ADD CONSTRAINT "f4" FOREIGN KEY ("createdById") REFERENCES "User"("id");
ALTER TABLE "Tag" ADD CONSTRAINT "f5" FOREIGN KEY ("slug") REFERENCES "User"("id");
ALTER TABLE "Tag" ADD CONSTRAINT "f6" FOREIGN KEY ("ginId") REFERENCES "User"("id");
ALTER TABLE "Post" DROP CONSTRAINT "Post_ownerId_fkey";
ALTER TABLE "Post" ADD CONSTRAINT "Post_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE CASCADE;
EOF
printf '// tag\n' >> api/prisma/schema.prisma; touch api/client.stamp
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --quiet --no-cache 2>&1)"; ec=$?
check "G8 WARNs on a new foreign key no index starts with, not on indexed, audit or existing ones" 0 'WARN . G8 \(api\): new foreign key without an index that starts with it: Tag\.postId, Tag\.secondId, Tag\.ginId ⇒' "$ec" "$out"
sed 's/postgresql/mysql/' api/prisma/schema.prisma > s.t && mv s.t api/prisma/schema.prisma; touch api/client.stamp
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"
if printf '%s\n' "$out" | grep -q 'new foreign key'; then echo "FAIL  G8 WARNs on MySQL, which indexes foreign keys itself"; rc=1; else echo "PASS  G8 says nothing about foreign keys on MySQL"; fi
sed 's/mysql/postgresql/' api/prisma/schema.prisma > s.t && mv s.t api/prisma/schema.prisma; touch api/client.stamp
printf 'CREATE INDEX "a" ON "Tag"("postId");\nCREATE INDEX "b" ON "Tag"("secondId");\nCREATE INDEX "c" ON "Tag"("ginId");\n' >> "$M2"
out="$(bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1)"; ec=$?
if printf '%s\n' "$out" | grep -q 'new foreign key'; then echo "FAIL  G8 still WARNs once the indexes exist"; rc=1
else check "G8 is quiet once the indexes exist" 0 'G8 \(api\): schema change ships migration' "$ec" "$out"; fi

# ── DB design (0.44.0): a new table is designed with the user first; G8 WARNs when the approved design does not name it ──
g8() { bash "$CORE/gate/sdlc-gate.sh" --fast --no-cache 2>&1; }
D=ai-sdlc/tasks/cloud/db-design.md
printf '%s\n' '-- CREATE TABLE "Ghost" (' 'CREATE TABLE IF NOT EXISTS "public"."Vote" ("id" TEXT PRIMARY KEY);' 'CREATE TABLE "_PostToTag" ("A" TEXT, "B" TEXT);' >> "$M2"
out="$(g8)"; ec=$?
check "G8 WARNs on new tables without a DB design (comments and implicit join tables do not count)" 0 'WARN . G8 \(api\): new table without an approved DB design — Tag, Vote: no ai-sdlc/tasks/cloud/db-design\.md ⇒' "$ec" "$out"
mkdir -p "$(dirname "$D")"; cp "$CORE/templates/task/db-design.md" "$D"
out="$(g8)"; ec=$?; check "G8: the template as copied is a draft, not an approved design" 0 'Tag, Vote: .*db-design\.md is not approved yet' "$ec" "$out"
printf 'Status: approved 2026-12-23\n\nOne row of `Tag` = a label on a post.\n' > "$D"
out="$(g8)"; ec=$?; check "G8 names the table the approved design leaves out" 0 'approved DB design — Vote: not in ai-sdlc/tasks/cloud/db-design\.md' "$ec" "$out"
printf 'One row of `Vote` = one vote.\n' >> "$D"
out="$(g8)"
if printf '%s\n' "$out" | grep -q 'DB design'; then echo "FAIL  G8 still WARNs although the approved design names every table"; rc=1; else echo "PASS  G8 is quiet once the approved design names every table"; fi
out="$(bash "$CORE/bin/sdlc" review context 2>&1)"; ec=$?
check "review context points the gatekeeper to the DB design" 0 'ai-sdlc/tasks/cloud/db-design\.md · Status: approved 2026-12-23 — compare' "$ec" "$out"
out="$(bash "$CORE/bin/sdlc" status 2>&1)"; ec=$?
check "a folder with only db-design.md does not make the task FULL" 0 'task:    no task folder' "$ec" "$out"
rm "$D"; echo 'SDLC_DB_DESIGN=off' >> ai-sdlc/sdlc.config.sh
out="$(g8)"
if printf '%s\n' "$out" | grep -q 'DB design'; then echo "FAIL  SDLC_DB_DESIGN=off still WARNs"; rc=1; else echo "PASS  SDLC_DB_DESIGN=off: no DB design WARN"; fi
cp "$T/cloud.config.sh" ai-sdlc/sdlc.config.sh

# evals/run.py: `run` costs money, so an unknown option or no name must not mean "every scenario"
for a in "--help" "run --help" "run" "run nope"; do
  # shellcheck disable=SC2086
  out="$(PATH="$T/none:/usr/bin:/bin" python3 "$CORE/evals/run.py" $a 2>&1)"; check "evals/run.py $a prints the usage and runs nothing" 0 'runs Claude: costs money' 0 "$out"
done
cd "$T" || exit 1

exit $rc
