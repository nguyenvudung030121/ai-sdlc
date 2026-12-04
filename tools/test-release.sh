#!/usr/bin/env bash
# Checks for tools/check-version.sh (the release rule CI applies to every PR), on a throw-away repo.
set -uo pipefail
CORE="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
rc=0
check() { # <name> <expected exit> <grep pattern> <actual exit> <output>
  if [ "$4" = "$2" ] && printf '%s\n' "$5" | grep -qE -- "$3"; then echo "PASS  $1"
  else echo "FAIL  $1 (exit $4, want $2; want /$3/)"; printf '%s\n' "$5" | sed 's/^/      /'; rc=1; fi
}
release() { # <plugin.json version> <marketplace.json version> <CHANGELOG first heading>
  printf '{"name": "ai-sdlc", "version": "%s"}\n' "$1" > .claude-plugin/plugin.json
  printf '{"name": "m", "plugins": [{"name": "ai-sdlc", "version": "%s"}]}\n' "$2" > .claude-plugin/marketplace.json
  printf '# Changelog\n\n%s\n- a change\n\n## 1.2.3 — 2026-01-01\n- older\n' "$3" > CHANGELOG.md
}
run() { out="$(bash tools/check-version.sh main 2>&1)"; ec=$?; }

cd "$T" && git init -q -b main . && git config user.email t@t && git config user.name t
mkdir -p tools .claude-plugin && cp "$CORE/tools/check-version.sh" tools/
release 1.2.3 1.2.3 "## 1.2.3 — 2026-01-01"
git add -A && git commit -qm base && git checkout -qb feature

run
check "no bump is refused" 1 'version 1\.2\.3 is not above 1\.2\.3 on main' "$ec" "$out"
release 1.2.4 1.2.4 "## 1.2.4 — 2026-01-02"; run
check "a patch bump with its CHANGELOG section passes" 0 'version ok: 1\.2\.3 → 1\.2\.4' "$ec" "$out"
release 1.10.0 1.10.0 "## 1.10.0 — 2026-01-02"; run
check "versions compare as numbers, not text" 0 'version ok: 1\.2\.3 → 1\.10\.0' "$ec" "$out"
release 1.2.4 1.2.3 "## 1.2.4 — 2026-01-02"; run
check "manifests that disagree are refused" 1 'plugin\.json says 1\.2\.4, marketplace\.json says 1\.2\.3' "$ec" "$out"
release 1.2.4 1.2.4 "## Unreleased"; run
check "an Unreleased CHANGELOG top is refused" 1 "CHANGELOG\.md must start with '## 1\.2\.4" "$ec" "$out"
release 1.2.4 1.2.4 "## 1.2.40 — 2026-01-02"; run
check "a CHANGELOG section for another version is refused" 1 "found: '## 1\.2\.40" "$ec" "$out"
release 1.2.2 1.2.2 "## 1.2.2 — 2026-01-02"; run
check "a lower version is refused" 1 'version 1\.2\.2 is not above 1\.2\.3' "$ec" "$out"
release v1.3 v1.3 "## v1.3 — 2026-01-02"; run
check "a version that is not x.y.z is refused" 1 "version 'v1\.3' is not x\.y\.z" "$ec" "$out"

# Root Antigravity plugin.json and Gemini CLI gemini-extension.json must agree too when present.
mkdir -p adapters/gemini/ai-sdlc
release 1.3.0 1.3.0 "## 1.3.0 — 2026-01-02"
printf '{"name": "ai-sdlc", "version": "1.2.9"}\n' > plugin.json
printf '{"name": "ai-sdlc", "version": "1.3.0"}\n' > adapters/gemini/ai-sdlc/gemini-extension.json
run
check "root plugin.json disagreement is refused" 1 'root plugin\.json says 1\.2\.9' "$ec" "$out"
printf '{"name": "ai-sdlc", "version": "1.3.0"}\n' > plugin.json
printf '{"name": "ai-sdlc", "version": "1.2.9"}\n' > adapters/gemini/ai-sdlc/gemini-extension.json
run
check "gemini-extension.json disagreement is refused" 1 'gemini-extension\.json says 1\.2\.9' "$ec" "$out"
printf '{"name": "ai-sdlc", "version": "1.3.0"}\n' > adapters/gemini/ai-sdlc/gemini-extension.json
run
check "all four manifests in sync pass" 0 'version ok: 1\.2\.3 → 1\.3\.0' "$ec" "$out"

exit $rc
