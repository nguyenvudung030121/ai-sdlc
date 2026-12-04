#!/usr/bin/env bash
# Release rule, checked on every PR: the version goes up, both manifests agree, and CHANGELOG.md starts with that version's section.
#   bash tools/check-version.sh [<base ref>]     (default: origin/main)
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
base="${1:-origin/main}"
ver() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(d["version"] if "version" in d else d["plugins"][0]["version"])'; }
v="$(ver < .claude-plugin/plugin.json)"; m="$(ver < .claude-plugin/marketplace.json)"
ap="$( [ -f plugin.json ] && ver < plugin.json || echo "$v" )"
ge="$( [ -f adapters/gemini/ai-sdlc/gemini-extension.json ] && ver < adapters/gemini/ai-sdlc/gemini-extension.json || echo "$v" )"
b="$(git show "$base:.claude-plugin/plugin.json" 2>/dev/null | ver 2>/dev/null)"
rc=0
fail() { echo "::error::$1"; rc=1; }
case "$v" in [0-9]*.[0-9]*.[0-9]*) ;; *) fail "plugin.json version '$v' is not x.y.z" ;; esac
[ "$v" = "$m" ] || fail "plugin.json says $v, marketplace.json says $m: bump both"
[ "$v" = "$ap" ] || fail ".claude-plugin/plugin.json says $v, root plugin.json says $ap: bump all manifests"
[ "$v" = "$ge" ] || fail ".claude-plugin/plugin.json says $v, gemini-extension.json says $ge: bump all manifests"
if [ -z "$b" ]; then fail "cannot read the version on $base"
elif ! python3 -c 'import sys; k = lambda s: tuple(int(x) for x in s.split(".")); sys.exit(0 if k(sys.argv[1]) > k(sys.argv[2]) else 1)' "$v" "$b" 2>/dev/null; then
  fail "version $v is not above $b on $base: bump .claude-plugin/plugin.json and marketplace.json"
fi
top="$(grep -m1 '^## ' CHANGELOG.md)"
printf '%s\n' "$top" | grep -qE "^## ${v//./\\.} — [0-9]{4}-[0-9]{2}-[0-9]{2}\$" || fail "CHANGELOG.md must start with '## $v — <yyyy-mm-dd>' (found: '$top')"
[ "$rc" = 0 ] && echo "version ok: $b → $v"
exit $rc
