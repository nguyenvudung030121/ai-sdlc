#!/usr/bin/env bash
# SubagentStop: record the gatekeeper's verdict for the code it reviewed, so a forgotten `sdlc review mark` cannot trigger a second review.
. "$(dirname "$0")/lib.sh"
hook_off REVIEWMARK && exit 0
case "$(jget agent_type)" in gatekeeper|*:gatekeeper) ;; *) exit 0 ;; esac
[ "$SDLC_ACTIVE" = 1 ] || [ -n "$(child_projects)" ] || exit 0
msg="$(jget last_assistant_message)"
if [ -z "$msg" ]; then   # older Claude Code: read the last assistant text from the subagent transcript
  tp="$(jget agent_transcript_path)"; case "$tp" in "~"*) tp="$HOME${tp#\~}" ;; esac
  [ -f "$tp" ] && msg="$(python3 -c 'import json,sys
last = ""
for line in open(sys.argv[1], errors="replace"):
    try: m = json.loads(line)
    except Exception: continue
    c = (m.get("message") or {}).get("content")
    if m.get("type") == "assistant" and isinstance(c, list):
        t = " ".join(x.get("text", "") for x in c if isinstance(x, dict) and x.get("type") == "text")
        last = t or last
print(last)' "$tp" 2>/dev/null)"
fi
v="$(printf '%s' "$msg" | grep -oE 'VERDICT:[[:space:]]*(PASS|BLOCK)' | tail -1 | grep -oE 'PASS|BLOCK')"
[ -n "$v" ] || exit 0
# Above several projects the gatekeeper names the one it reviewed ("Project: <folder>"); without that line its own mark is the record.
p="$(printf '%s\n' "$msg" | sed -nE 's/^[[:space:]*`]*Project:[[:space:]*`]*([^[:space:]`*]+).*/\1/p' | tail -1)"
if [ -n "$p" ]; then
  case "$p" in "~"*) p="$HOME${p#\~}" ;; /*) ;; *) p="$CWD/$p" ;; esac
  [ -d "$p" ] && retarget "$(cd "$p" && pwd)"
fi
[ "$SDLC_ACTIVE" = 1 ] || exit 0
(cd "$ROOT" && bash "$CORE/bin/sdlc" review mark "$v") >/dev/null 2>&1
exit 0
