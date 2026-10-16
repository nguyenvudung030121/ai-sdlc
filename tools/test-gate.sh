#!/usr/bin/env bash
# Deterministic checks for the gate engine, on a throw-away repo (no Claude, no network). Run before committing a change to gate/.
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

exit $rc
