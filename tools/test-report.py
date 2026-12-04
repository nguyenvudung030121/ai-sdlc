#!/usr/bin/env python3
"""Checks for tools/session_report.py: which Bash commands count as checks, and what counts as a re-run. No real session is read."""
import json, os, sys, tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import session_report as sr

rc = 0


def check(name, got, want):
    global rc
    if got == want:
        print(f"PASS  {name}")
    else:
        print(f"FAIL  {name}: got {got!r}, want {want!r}")
        rc = 1


def kind(cmd):
    return sr.classify(cmd)[:3]


# What runs a check, and what only mentions a runner
check("npx jest after cd", kind("cd backend && npx jest src/modules/releases 2>&1 | tail -80"), ("test", False, False))
check("env assignments and npx before playwright", kind('E2E_FIXTURE=1 E2E_BACKEND_ENV_FILES=".env .env.e2e" npx playwright test src/a.e2e.spec.ts'), ("e2e", False, False))
check("the gate through the project shim", kind("bash ai-sdlc/bin/sdlc gate --full --e2e --quiet 2>&1 | tail -6"), ("gate", False, False))
check("tests run through testdb", kind("bash ai-sdlc/bin/sdlc testdb run backend --int -- npx jest src/a.int-spec.ts"), ("test", False, False))
check("gradle through ./gradlew", kind("./gradlew testDebugUnitTest"), ("test", False, False))
check("pytest through python -m", kind("python3 -m pytest tests/"), ("test", False, False))
check("tsc then eslint is one typecheck", kind("npx tsc --noEmit; npx eslint src/a.ts"), ("typecheck", False, False))
check("cat of a runner config runs nothing", kind("cat vitest.config.ts; ls vitest*"), (None, False, False))
check("a grep pattern naming runners runs nothing", kind('grep -rn "\\"vitest\\"\\|\\"jest\\"" package.json'), (None, False, False))
check("a quoted alternation with a runner name runs nothing", kind('npx eslint a.ts 2>&1 | grep -E "jest|vitest" | head'), ("lint", False, False))
check("e2e servers going up is not an e2e run", kind("bash ai-sdlc/bin/sdlc e2e up"), (None, False, False))

# Writes: heredoc bodies are file content, a write before a run makes it a fresh run
spec_heredoc = "cd backend && cat >> src/a.spec.ts <<'EOF'\nit('runs jest', () => { vitest(); });\nEOF"
check("a heredoc writing a spec is a write, not a test", kind(spec_heredoc), (None, True, False))
check("a python heredoc editing a test file is a write", kind("python3 - <<'EOF'\np='src/A.test.tsx'\nopen(p,'w').write('npx vitest run')\nEOF"), (None, True, False))
check("a heredoc then a run on the next line", kind("cat > a.spec.ts <<'EOF'\nx\nEOF\nnpx jest a.spec.ts"), ("test", True, False))
check("sed -i then a run: the write comes first", kind("sed -i '' 's|a|b|' src/A.tsx && npx vitest run src/A.test.tsx"), ("test", True, False))
check("a run then git add: the write comes after", kind("npx jest a.spec.ts && git add -A"), ("test", False, True))
check("output to /dev/null is not a write", kind("bash ai-sdlc/bin/sdlc e2e down >/dev/null; bash ai-sdlc/bin/sdlc gate --full --quiet"), ("gate", False, False))
check("the heredoc body is dropped, the rest of its line kept", sr.classify("python3 - <<'EOF' | tail -3\nbody\nEOF")[3], "python3 - <<EOF | tail -3")


# Counting over a session
def session(cmds):
    d = tempfile.mkdtemp()
    f = os.path.join(d, "s.jsonl")
    with open(f, "w") as out:
        for i, (tool, inp, result) in enumerate(cmds):
            t = f"2026-01-01T00:{i // 60:02d}:{i % 60:02d}Z"
            out.write(json.dumps({"type": "assistant", "timestamp": t, "message": {"id": f"m{i}", "usage": {"input_tokens": 1, "output_tokens": 1},
                      "content": [{"type": "tool_use", "id": f"t{i}", "name": tool, "input": inp}]}}) + "\n")
            out.write(json.dumps({"type": "user", "timestamp": t, "message": {"content": [{"type": "tool_result", "tool_use_id": f"t{i}", "content": result}]}}) + "\n")
    return sr.analyze(f)


def bash(cmd, result="ok"):
    return ("Bash", {"command": cmd}, result)


r = session([
    bash("cd backend && npx jest src/a.spec.ts 2>&1 | grep -E '✓|✕|Tests:'"),                      # run 1
    bash("cd backend && npx jest src/a.spec.ts 2>&1 | grep -E 'Expected|Received'"),               # re-run to see more output
    bash("cat >> src/a.spec.ts <<'EOF'\nit('jest', () => {});\nEOF"),                             # a write mentioning jest
    bash("cd backend && npx jest src/a.spec.ts"),                                                    # fresh run after the write
    bash("cat vitest.config.ts"),                                                                    # reading, not a run
    ("Edit", {"file_path": "src/a.ts"}, "ok"),
    bash("bash ai-sdlc/bin/sdlc gate --full --quiet"),
    bash("bash ai-sdlc/bin/sdlc gate --full --quiet", "G3/G4/G5: cached"),                          # remembered, still a repeat of the kind
])
check("tests counted only where jest ran", r["kinds"]["test"], 3)
check("a re-run with no write between", r["rerun"], 2)
check("an identical command, the cached gate excluded", r["redundant"], 1)
check("gate runs and the cached one", (r["kinds"]["gate"], r["kinds"]["gate_cached"]), (2, 1))

# Antigravity transcript.jsonl (PLANNER_RESPONSE + GENERIC steps, quoted args, and linked subagent conversation)
bdir = tempfile.mkdtemp()
main_id = "11111111-2222-3333-4444-555555555555"
sub_id = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
main_log = os.path.join(bdir, main_id, ".system_generated", "logs", "transcript.jsonl")
sub_log = os.path.join(bdir, sub_id, ".system_generated", "logs", "transcript.jsonl")
os.makedirs(os.path.dirname(main_log))
os.makedirs(os.path.dirname(sub_log))
with open(main_log, "w") as out:
    out.write(json.dumps({"step_index": 0, "type": "USER_INPUT", "created_at": "2026-01-01T00:00:00Z", "content": "<USER_REQUEST>\nFix order total\n</USER_REQUEST>"}) + "\n")
    out.write(json.dumps({"step_index": 1, "type": "PLANNER_RESPONSE", "created_at": "2026-01-01T00:00:10Z", "input_tokens": 12000, "cache_read_tokens": 3000, "output_tokens": 400,
              "tool_calls": [{"name": "read_file", "args": {"Path": json.dumps("/proj/src/a.ts")}},
                             {"name": "read_file", "args": {"Path": json.dumps("/proj/src/a.ts")}},
                             {"name": "edit_file", "args": {"Path": json.dumps("/proj/src/a.ts")}}]}) + "\n")
    for _ in range(3):
        out.write(json.dumps({"step_index": 2, "type": "GENERIC", "status": "DONE", "created_at": "2026-01-01T00:00:12Z", "content": "ok"}) + "\n")
    out.write(json.dumps({"step_index": 5, "type": "PLANNER_RESPONSE", "created_at": "2026-01-01T00:00:20Z", "input_tokens": 2000, "cache_read_tokens": 13000, "output_tokens": 250,
              "tool_calls": [{"name": "run_command", "args": {"CommandLine": json.dumps("bash ai-sdlc/bin/sdlc gate --full --quiet")}},
                             {"name": "invoke_subagent", "args": {"TypeName": json.dumps("gatekeeper"), "Prompt": json.dumps("review")}}]}) + "\n")
    out.write(json.dumps({"step_index": 6, "type": "GENERIC", "status": "DONE", "created_at": "2026-01-01T00:00:25Z", "content": "G3/G4/G5: ok"}) + "\n")
    out.write(json.dumps({"step_index": 7, "type": "GENERIC", "status": "DONE", "created_at": "2026-01-01T00:00:30Z", "content": f"conversationId: {sub_id}"}) + "\n")
with open(sub_log, "w") as out:
    out.write(json.dumps({"step_index": 1, "type": "PLANNER_RESPONSE", "created_at": "2026-01-01T00:00:28Z", "input_tokens": 5000, "cache_read_tokens": 0, "output_tokens": 300,
              "tool_calls": [{"name": "run_command", "args": {"CommandLine": json.dumps("bash ai-sdlc/bin/sdlc gate --full --quiet")}}]}) + "\n")
    out.write(json.dumps({"step_index": 2, "type": "GENERIC", "status": "DONE", "created_at": "2026-01-01T00:00:29Z", "content": "G3/G4/G5: cached"}) + "\n")

ra = sr.analyze(main_log)
check("Antigravity session id comes from conversation folder", ra["session"], "11111111")
check("Antigravity startup context and subagent count", (ra["ctx_start"], ra["subagents"], ra["tokens"]["sub_fresh"]), (15000, 1, 5300))
check("Antigravity edits, rereads, gatekeeper, and cached gate in subagent",
      (ra["kinds"]["edits"], ra["rereads"], ra["kinds"]["gatekeeper"], ra["kinds"]["gate"], ra["kinds"]["gate_cached"]), (1, 1, 1, 2, 1))

sys.exit(rc)
