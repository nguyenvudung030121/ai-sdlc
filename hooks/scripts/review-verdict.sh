#!/usr/bin/env bash
# SubagentStop: record the gatekeeper's verdict for the code it reviewed, so a forgotten `sdlc review mark` cannot trigger a second review.
. "$(dirname "$0")/lib.sh"
hook_off REVIEWMARK && exit 0
case "$(jget agent_type)" in gatekeeper|*:gatekeeper) ;; *) exit 0 ;; esac
[ "$SDLC_ACTIVE" = 1 ] || [ -n "$(child_projects)" ] || exit 0
msg="$(jget last_assistant_message)"
verdict_of() { printf '%s' "$1" | grep -oE 'VERDICT:[[:space:]]*(PASS|BLOCK)' | tail -1 | grep -oE 'PASS|BLOCK'; }
v="$(verdict_of "$msg")"
if [ -z "$v" ]; then
  # The last message holds no verdict: an older Claude Code sent none, a newer one ends with a plain summary after handing the report back
  # through a tool call (SubagentHandback, the report in its input). Take the last text or tool input in the transcript that has a VERDICT line.
  tp="$(jget agent_transcript_path)"; case "$tp" in "~"*) tp="$HOME${tp#\~}" ;; esac
  [ -f "$tp" ] && msg="$("$PY_BIN" -c 'import json,sys
last = ""
for line in open(sys.argv[1], errors="replace"):
    try: m = json.loads(line)
    except Exception: continue
    c = (m.get("message") or {}).get("content")
    if m.get("type") != "assistant" or not isinstance(c, list): continue
    for x in c:
        if not isinstance(x, dict): continue
        if x.get("type") == "text": t = x.get("text", "")
        elif x.get("type") == "tool_use" and isinstance(x.get("input"), dict): t = "\n".join(v for v in x["input"].values() if isinstance(v, str))
        else: continue
        if "VERDICT:" in t: last = t
print(last)' "$tp" 2>/dev/null)"
  v="$(verdict_of "$msg")"
fi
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
