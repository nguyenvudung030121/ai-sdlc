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
mark_args=("$v")
if [ "$v" = PASS ]; then
  pre_line="$(printf '%s\n' "$msg" | sed -nE 's/.*Machine gate:[[:space:]]*RED[[:space:]]*(—|--|-)[[:space:]]*pre-existing:[[:space:]]*(.*)/\2/p' | tail -1)"
  [ -n "$pre_line" ] && { mark_args[${#mark_args[@]}]="--pre-existing"; mark_args[${#mark_args[@]}]="$pre_line"; }
elif [ "$v" = BLOCK ] && [ -n "${PY_BIN:-}" ]; then
  while IFS= read -r ev; do
    [ -n "$ev" ] || continue
    mark_args[${#mark_args[@]}]="--evidence"
    mark_args[${#mark_args[@]}]="$ev"
  done <<< "$("$PY_BIN" - "$msg" <<'PY' 2>/dev/null
import re, sys
text = sys.argv[1]
seen = set()
for line in text.splitlines():
    if "must-fix" not in line.lower():
        continue
    for m in re.finditer(r"(?<![A-Za-z0-9_./:-])([A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)+\.[A-Za-z0-9_+-]+:[0-9]+(?:-[0-9]+)?|[A-Za-z0-9_.-]+\.[A-Za-z0-9_+-]+:[0-9]+(?:-[0-9]+)?)", line):
        ref = m.group(1)
        if ref not in seen:
            seen.add(ref)
            print(ref)
PY
)"
fi
(cd "$ROOT" && bash "$CORE/bin/sdlc" review mark "${mark_args[@]}") >/dev/null 2>&1
exit 0
