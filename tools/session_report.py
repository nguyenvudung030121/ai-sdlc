#!/usr/bin/env python3
"""Measure a real Claude Code session: time, tokens, and the repetition the workflow is meant to remove.

    bash ai-sdlc/bin/sdlc report                         # most recent session of this project
    bash ai-sdlc/bin/sdlc report --host antigravity      # most recent Antigravity session touching this project
    bash ai-sdlc/bin/sdlc report <session-id-prefix>     # one session
    bash ai-sdlc/bin/sdlc report <id> --since 2026-10-14T03:00 --until 2026-10-14T09:00   # one task inside a long session (UTC)
    bash ai-sdlc/bin/sdlc report --compare <idA> <idB>   # side by side
    bash ai-sdlc/bin/sdlc report --list                  # sessions of this project

Reads ~/.claude/projects/<project>/<session>.jsonl (or ~/.gemini/antigravity/brain/<id>/.system_generated/logs/transcript.jsonl). Nothing is sent anywhere.
"Redundant runs" = a test / typecheck / lint / gate command executed again with no file edit in between.
"""
import glob, json, os, re, sys
from datetime import datetime

IDLE = 300  # gaps longer than this (seconds) are the human away, not work

TEST_RE = re.compile(r"\b(jest|vitest|node --test|pytest|flutter test|xcodebuild test|mvn test|npm (run )?test|gradlew\b[^|;&]*\b(test|check)\w*)\b")
TYPE_RE = re.compile(r"\b(tsc|dart analyze|flutter analyze|compile\w*Kotlin|mypy)\b")
LINT_RE = re.compile(r"\b(eslint|ktlint|detekt|swiftlint|ruff|flake8)\b")
GATE_RE = re.compile(r"sdlc\s+gate|sdlc-gate\.sh")
E2E_RE = re.compile(r"\b(playwright test|test:e2e|connected\w*AndroidTest|integration_test|maestro test|sdlc\s+e2e\s+run)\b")
DIRTY_BASH = re.compile(r"<<\s*['\"]?\w+|(^|[^2&>0-9])>{1,2}\s*(?!/dev/null)[^&\s]|\bsed -i|\btee\b|\bcp \b|\bmv \b|\brm \b|\bgit (checkout|switch|stash|reset|merge|rebase|apply|restore|pull|add|commit)\b|\bnpm (i|install|ci)\b|prisma (generate|migrate)")
EDIT_TOOLS = {"Edit", "Write", "MultiEdit", "NotebookEdit", "edit_file", "write_file", "replace"}
READ_TOOLS = {"Read", "read_file"}
AGENT_TOOLS = {"Agent", "Task", "invoke_subagent"}
BASH_TOOLS = {"Bash", "run_command", "run_shell_command"}
CHECKS = (("gate", GATE_RE), ("e2e", E2E_RE), ("test", TEST_RE), ("typecheck", TYPE_RE), ("lint", LINT_RE))   # one kind per command, first wins
# A command counts as a check only where a runner starts one of its segments: `cat vitest.config.ts`, `grep -E "jest|vitest"` or a
# heredoc that writes a .spec.ts file mention a runner but run nothing. Heredoc bodies are file content, never commands.
HEREDOC = re.compile(r"<<-?[ \t]*(['\"]?)(\w+)\1([^\n]*)\n(?:.*?\n)?[ \t]*\2[ \t]*(?=\n|$)", re.S)
QUOTED = re.compile(r"\"(?:[^\"\\]|\\.)*\"|'[^']*'")
SEGMENT_SEP = re.compile(r"&&|\|\||[;|\n(){}]")
ENV_ASSIGN = re.compile(r"^(\w+=\S*\s+)+")
WRAPPER = re.compile(r"^(?:(?:npx|bunx|pnpm\s+(?:exec|dlx)|yarn\s+(?:exec|dlx)|time|env|exec|command|nohup|bash|sh|zsh|timeout\s+\S+|python3?\s+-m)\s+(?:-{1,2}[\w-]+(?:=\S+)?\s+)*)+")
RUNNER_HEAD = re.compile(r"(jest|vitest|node|pytest|flutter|dart|xcodebuild|mvn|npm|pnpm|yarn|bun|gradlew|tsc|mypy|eslint|ktlint|detekt|swiftlint|ruff|flake8|playwright|maestro|sdlc|sdlc-gate\.sh)\b")


def ts(s):
    return datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()


def norm_cmd(c):
    c = re.sub(r"\s*2>&1", "", c)
    # a filter on the output (quoted arguments included) does not make it another run: `jest a | grep "✓|✕"` = `jest a | grep Expected`
    c = re.sub(r"\s*\|\s*(tail|head|grep|cut|wc|tee|sed|awk|sort|uniq)\b(?:\"(?:[^\"\\]|\\.)*\"|'[^']*'|[^|;&'\"])*", "", c)
    return re.sub(r"\s+", " ", c).strip()


def segment_head(seg):
    s = WRAPPER.sub("", ENV_ASSIGN.sub("", seg.strip()))
    tok = s.split(" ", 1)
    return os.path.basename(tok[0]) + (" " + tok[1] if len(tok) > 1 else "")


def classify(command):
    """(check kind or None, wrote before the check, wrote after it, command without heredoc bodies) for one Bash command."""
    cmd = HEREDOC.sub(r"<<\2\3", command)
    order = [k for k, _ in CHECKS]
    kind, before, after = None, False, False
    for seg in SEGMENT_SEP.split(QUOTED.sub("''", cmd)):
        found = next((k for k, rx in CHECKS if rx.search(seg)), None) if RUNNER_HEAD.match(segment_head(seg)) else None
        if found:
            if kind is None or order.index(found) < order.index(kind):
                kind = found
        elif DIRTY_BASH.search(seg):
            after = after or bool(kind)
            before = before or not kind
    return kind, before, after, cmd


def project_dir(path):
    return os.path.expanduser("~/.claude/projects/" + re.sub(r"[^A-Za-z0-9]", "-", os.path.abspath(path)))


def read_jsonl(f):
    out = []
    for line in open(f, errors="replace"):
        try:
            out.append(json.loads(line))
        except Exception:
            pass
    return out


def result_text(c):
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return " ".join(x.get("text", "") for x in c if isinstance(x, dict))
    return ""


def _unq(v):
    if isinstance(v, str) and len(v) >= 2 and v[0] == '"' and v[-1] == '"':
        try:
            return json.loads(v)
        except Exception:
            return v[1:-1]
    return v


def _norm_args(args):
    return {k: _unq(v) for k, v in (args or {}).items()} if isinstance(args, dict) else {}


def _session_id_of(session_file):
    parts = os.path.normpath(session_file).split(os.sep)
    if parts[-1] == "transcript.jsonl" and len(parts) >= 4 and parts[-3] == ".system_generated":
        return parts[-4][:8]
    return os.path.basename(session_file[:-6])[:8]


def _antigravity_brain_dir():
    return os.path.expanduser(os.environ.get("AGY_BRAIN_DIR", "~/.gemini/antigravity/brain"))


def _parse_antigravity_records(f, recs, is_sub, lo, hi, stamps, usage_by_msg, first_ctx, events, results, sub_ids):
    first_seen = False
    pending = []
    for idx, m in enumerate(recs):
        t = m.get("created_at") or m.get("timestamp")
        tt = ts(t) if t else None
        if tt is None or (lo and tt < lo) or (hi and tt > hi):
            continue
        stamps.append(tt)
        mtype = m.get("type")
        if mtype == "PLANNER_RESPONSE":
            pending = []
            i_tok = m.get("input_tokens", 0) or 0
            cr_tok = m.get("cache_read_tokens", 0) or 0
            o_tok = m.get("output_tokens", 0) or 0
            if i_tok or cr_tok or o_tok:
                u = {"input_tokens": i_tok, "cache_creation_input_tokens": 0, "cache_read_input_tokens": cr_tok, "output_tokens": o_tok}
                usage_by_msg[(f, m.get("step_index", idx))] = (u, is_sub)
                if not first_seen:
                    first_seen = True
                    first_ctx[f] = (i_tok + cr_tok, is_sub)
            for ci, tc in enumerate(m.get("tool_calls") or []):
                tid = f"{f}:{m.get('step_index', idx)}:{ci}"
                inp = _norm_args(tc.get("args"))
                events.append(dict(t=tt, id=tid, name=tc.get("name", ""), input=inp, sub=is_sub))
                pending.append((tid, tc.get("name", "")))
        elif mtype == "GENERIC" and pending:
            tid, tname = pending.pop(0)
            txt = str(m.get("content") or "")
            results[tid] = (txt, m.get("status") == "ERROR")
            if tname == "invoke_subagent" and not is_sub:
                for cid in re.findall(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", txt):
                    if cid not in sub_ids:
                        sub_ids.append(cid)


def analyze(session_file, since=None, until=None):
    base = session_file[:-6]
    recs0 = read_jsonl(session_file)
    is_agy = any(m.get("type") in ("PLANNER_RESPONSE", "USER_INPUT") for m in recs0[:10])
    lo = ts(since) if since else None
    hi = ts(until) if until else None
    events, stamps, usage_by_msg, first_ctx = [], [], {}, {}
    results = {}
    cost_state = None
    if is_agy:
        sub_ids = []
        _parse_antigravity_records(session_file, recs0, False, lo, hi, stamps, usage_by_msg, first_ctx, events, results, sub_ids)
        brain_root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(session_file)))))
        for cid in sub_ids:
            sf = os.path.join(brain_root, cid, ".system_generated", "logs", "transcript.jsonl")
            if os.path.isfile(sf) and os.path.abspath(sf) != os.path.abspath(session_file):
                _parse_antigravity_records(sf, read_jsonl(sf), True, lo, hi, stamps, usage_by_msg, first_ctx, events, results, [])
    else:
        files = [(session_file, False)] + [(f, True) for f in sorted(glob.glob(os.path.join(base, "subagents", "agent-*.jsonl")))]
        for f, is_sub in files:
            recs = recs0 if (f == session_file and not is_sub) else read_jsonl(f)
            first_seen = False
            for m in recs:
                t = m.get("timestamp")
                tt = ts(t) if t else None
                if m.get("type") == "cost-state" and not is_sub:
                    cost_state = m
                if tt is None or (lo and tt < lo) or (hi and tt > hi):
                    continue
                stamps.append(tt)
                msg = m.get("message") or {}
                if m.get("type") == "assistant":
                    u = msg.get("usage")
                    mid = msg.get("id") or m.get("uuid")
                    if u:
                        usage_by_msg[(f, mid)] = (u, is_sub)
                        if not first_seen:
                            first_seen = True
                            first_ctx[f] = (u.get("input_tokens", 0) + u.get("cache_creation_input_tokens", 0) + u.get("cache_read_input_tokens", 0), is_sub)
                    for c in msg.get("content", []) if isinstance(msg.get("content"), list) else []:
                        if c.get("type") == "tool_use":
                            events.append(dict(t=tt, id=c["id"], name=c["name"], input=c.get("input", {}), sub=is_sub))
                elif m.get("type") == "user" and isinstance(msg.get("content"), list):
                    for c in msg["content"]:
                        if c.get("type") == "tool_result":
                            results[c.get("tool_use_id")] = (result_text(c.get("content")), bool(c.get("is_error")))
    events.sort(key=lambda e: e["t"])
    stamps.sort()

    tok = dict(input=0, cache_write=0, cache_read=0, output=0, sub_fresh=0)
    for (_, _), (u, is_sub) in usage_by_msg.items():
        i, cw, cr, o = u.get("input_tokens", 0), u.get("cache_creation_input_tokens", 0), u.get("cache_read_input_tokens", 0), u.get("output_tokens", 0)
        tok["input"] += i; tok["cache_write"] += cw; tok["cache_read"] += cr; tok["output"] += o
        if is_sub:
            tok["sub_fresh"] += i + cw + o

    active = sum(b - a for a, b in zip(stamps, stamps[1:]) if b - a <= IDLE)
    span = (stamps[-1] - stamps[0]) if len(stamps) > 1 else 0

    calls, kinds = {}, dict(not_run=0, test=0, typecheck=0, lint=0, gate=0, gate_cached=0, e2e=0, gatekeeper=0, scout=0, agents=0, hook_blocks=0, edits=0, commits=0)
    seen_since_edit, redundant, red_examples = {}, 0, []
    cat_since_write, rerun = {}, 0
    reads, rereads = {}, 0
    for e in events:
        n = e["name"]
        calls[n] = calls.get(n, 0) + 1
        res, err = results.get(e["id"], ("", False))
        if "[ai-sdlc]" in res:
            kinds["hook_blocks"] += 1
        if n in EDIT_TOOLS:
            kinds["edits"] += 1
            seen_since_edit.clear(); cat_since_write.clear()
            p = e["input"].get("file_path") or e["input"].get("Path") or e["input"].get("path") or ""
            reads.pop(p, None)
        elif n in READ_TOOLS:
            p = e["input"].get("file_path") or e["input"].get("Path") or e["input"].get("path") or ""
            if p in reads:
                rereads += 1
            reads[p] = True
        elif n in AGENT_TOOLS:
            kinds["agents"] += 1
            blob = json.dumps(e["input"])
            if "gatekeeper" in blob:
                kinds["gatekeeper"] += 1
            if "scout" in blob:
                kinds["scout"] += 1
        elif n in BASH_TOOLS and (("doesn't want to proceed" in res) or ("tool use was rejected" in res) or ("hook error" in res and "[ai-sdlc]" in res)):
            kinds["not_run"] += 1      # rejected by the user or denied by a hook: it never executed
        elif n in BASH_TOOLS:
            cat, wrote_before, wrote_after, c = classify(e["input"].get("command") or e["input"].get("CommandLine") or "")
            if "git commit" in c:
                kinds["commits"] += 1
            if wrote_before:           # `sed -i … && npx jest`: the run sees new code, it is not a repeat
                seen_since_edit.clear(); cat_since_write.clear()
            if cat:
                kinds[cat] += 1
                if cat_since_write.get(cat) and cat != "e2e":
                    rerun += 1
                cat_since_write[cat] = True
                if cat == "gate" and "cached" in res:
                    kinds["gate_cached"] += 1
                key = (cat, norm_cmd(c))
                if key in seen_since_edit and "cached" not in res:
                    redundant += 1
                    if len(red_examples) < 4:
                        red_examples.append(re.sub(r"^cd \S+ && ", "", key[1])[:70] + (" [subagent]" if e["sub"] else ""))
                seen_since_edit[key] = True
            if wrote_after:
                seen_since_edit.clear(); cat_since_write.clear()

    ctx_main = [v for v, s in first_ctx.values() if not s]
    ctx_sub = [v for v, s in first_ctx.values() if s]
    return dict(
        session=_session_id_of(session_file),
        window=bool(since or until),
        span_min=span / 60, active_min=active / 60,
        api_min=(cost_state or {}).get("totalAPIDuration", 0) / 60000 if not (since or until) else None,
        cost_usd=(cost_state or {}).get("totalCostUSD") if not (since or until) else None,
        turns=len(usage_by_msg), tool_calls=sum(calls.values()),
        tokens=tok, ctx_start=ctx_main[0] if ctx_main else 0,
        ctx_sub_avg=int(sum(ctx_sub) / len(ctx_sub)) if ctx_sub else 0, subagents=len(ctx_sub),
        kinds=kinds, redundant=redundant, rerun=rerun, red_examples=red_examples, rereads=rereads,
        top_tools=sorted(calls.items(), key=lambda kv: -kv[1])[:6],
    )


def k(n):
    return f"{n/1000:,.1f}k" if n >= 1000 else str(n)


def show(r):
    t, kd = r["tokens"], r["kinds"]
    print(f"\n=== session {r['session']}" + ("  (time window)" if r["window"] else ""))
    print(f"time        wall {r['span_min']:.0f} min · active (gaps ≤ 5 min) {r['active_min']:.0f} min" + (f" · model API {r['api_min']:.0f} min" if r["api_min"] else ""))
    if r["cost_usd"] is not None:
        print(f"cost        ${r['cost_usd']:.2f} (session total from Claude Code)")
    print(f"tokens      fresh input {k(t['input'] + t['cache_write'])} · cache read {k(t['cache_read'])} · output {k(t['output'])} · in subagents (fresh) {k(t['sub_fresh'])}")
    print(f"startup     context at the first message: {k(r['ctx_start'])} tokens" + (f" · avg subagent start {k(r['ctx_sub_avg'])} ({r['subagents']} subagents)" if r["subagents"] else ""))
    print(f"activity    {r['turns']} model turns · {r['tool_calls']} tool calls · {kd['edits']} edits · {kd['commits']} commits · tools: " + ", ".join(f"{a} {b}" for a, b in r["top_tools"]))
    print(f"checks run  tests {kd['test']} · typecheck {kd['typecheck']} · lint {kd['lint']} · gate {kd['gate']} ({kd['gate_cached']} cached) · e2e {kd['e2e']}")
    print(f"REPEATS     re-run with nothing written in between: {r['rerun']} (same kind of check, any arguments — usually re-running to see more output) · of which identical command: {r['redundant']}" + (" e.g. " + "; ".join(r["red_examples"]) if r["red_examples"] else ""))
    print(f"            re-reads of an unchanged file: {r['rereads']}")
    if kd["not_run"]:
        print(f"not run     {kd['not_run']} command(s) rejected by you or denied by a hook (not counted above)")
    print(f"review      gatekeeper runs {kd['gatekeeper']} · scout runs {kd['scout']} · workflow hook blocks {kd['hook_blocks']}")


def compare(a, b):
    rows = [("wall min", "span_min"), ("active min", "active_min"), ("model turns", "turns"), ("tool calls", "tool_calls"), ("startup context", "ctx_start"),
            ("re-runs, no write between", "rerun"), ("  identical command", "redundant"), ("re-reads", "rereads")]
    print(f"\n{'':22s}{a['session']:>12s}{b['session']:>12s}{'change':>10s}")
    for label, key in rows:
        x, y = a[key], b[key]
        pct = "" if not x else f"{(y - x) / x * 100:+.0f}%"
        print(f"{label:22s}{x:12,.0f}{y:12,.0f}{pct:>10s}")
    for label, key in [("fresh input tokens", None), ("output tokens", "output")]:
        x = a["tokens"]["input"] + a["tokens"]["cache_write"] if key is None else a["tokens"][key]
        y = b["tokens"]["input"] + b["tokens"]["cache_write"] if key is None else b["tokens"][key]
        pct = "" if not x else f"{(y - x) / x * 100:+.0f}%"
        print(f"{label:22s}{x:12,.0f}{y:12,.0f}{pct:>10s}")
    for label, key in [("tests run", "test"), ("gate runs", "gate"), ("gate cached", "gate_cached"), ("gatekeeper runs", "gatekeeper")]:
        x, y = a["kinds"][key], b["kinds"][key]
        print(f"{label:22s}{x:12,.0f}{y:12,.0f}")
    print("\nTips: compare tasks of a similar size; use --since/--until to cut one task out of a long session; judge several tasks, not one.")


def find(pdir, prefix):
    fs = sorted(glob.glob(os.path.join(pdir, "*.jsonl")), key=os.path.getmtime)
    if not prefix:
        return fs[-1] if fs else None
    for f in fs:
        if os.path.basename(f).startswith(prefix):
            return f
    return None


def antigravity_sessions(proj):
    bdir = _antigravity_brain_dir()
    if not os.path.isdir(bdir):
        return []
    needle = os.path.abspath(proj)
    matched = []
    for f in sorted(glob.glob(os.path.join(bdir, "*", ".system_generated", "logs", "transcript.jsonl")), key=os.path.getmtime):
        try:
            with open(f, "rb") as fh:
                if needle.encode("utf-8") in fh.read(524288):
                    matched.append(f)
        except Exception:
            pass
    return matched


def find_agy(proj, prefix):
    fs = antigravity_sessions(proj)
    if not prefix:
        return fs[-1] if fs else None
    for f in fs:
        if _session_id_of(f).startswith(prefix[:8]) or os.path.basename(os.path.dirname(os.path.dirname(os.path.dirname(f)))).startswith(prefix):
            return f
    return None


def main():
    a = sys.argv[1:]
    proj = os.getcwd()
    host = "auto"
    if a and a[0] == "--project-dir":
        proj = a[1]; a = a[2:]
    if "--host" in a:
        i = a.index("--host"); host = a[i + 1]; del a[i:i + 2]
    since = until = None
    if "--since" in a:
        i = a.index("--since"); since = a[i + 1]; del a[i:i + 2]
    if "--until" in a:
        i = a.index("--until"); until = a[i + 1]; del a[i:i + 2]
    pdir = project_dir(proj)
    use_agy = (host == "antigravity") or (host == "auto" and not os.path.isdir(pdir) and bool(antigravity_sessions(proj)))
    if use_agy:
        fs = antigravity_sessions(proj)
        if not fs:
            print(f"no Antigravity sessions recorded for {proj} ({_antigravity_brain_dir()})"); sys.exit(1)
        if a and a[0] == "--list":
            for f in fs:
                recs = read_jsonl(f)
                st = [m.get("created_at") for m in recs[:20] if m.get("created_at")]
                u0 = next((m.get("content", "") for m in recs if m.get("type") == "USER_INPUT"), "")
                m_req = re.search(r"<USER_REQUEST>\s*(.*?)\s*</USER_REQUEST>", u0, re.S)
                title = (m_req.group(1) if m_req else u0).replace("\n", " ").strip()
                print(f"{_session_id_of(f)}  {st[0][:16] if st else '?':16s}  {os.path.getsize(f)//1024:7d} KB  [antigravity] {title[:56]}")
            return
        if a and a[0] == "--compare":
            fa, fb = find_agy(proj, a[1]), find_agy(proj, a[2])
            if not fa or not fb:
                print("session not found"); sys.exit(1)
            ra, rb = analyze(fa, since, until), analyze(fb, since, until)
            show(ra); show(rb); compare(ra, rb); return
        f = find_agy(proj, a[0] if a else None)
        if not f:
            print("session not found"); sys.exit(1)
        show(analyze(f, since, until)); return
    if not os.path.isdir(pdir):
        print(f"no Claude Code sessions recorded for {proj} ({pdir})"); sys.exit(1)
    if a and a[0] == "--list":
        for f in sorted(glob.glob(os.path.join(pdir, "*.jsonl")), key=os.path.getmtime):
            recs = [m for m in read_jsonl(f) if m.get("type") == "ai-title"]
            title = recs[-1].get("aiTitle", "") if recs else ""
            st = [m.get("timestamp") for m in read_jsonl(f)[:50] if m.get("timestamp")]
            print(f"{os.path.basename(f)[:8]}  {st[0][:16] if st else '?':16s}  {os.path.getsize(f)//1024:7d} KB  {title[:70]}")
        return
    if a and a[0] == "--compare":
        fa, fb = find(pdir, a[1]), find(pdir, a[2])
        if not fa or not fb:
            print("session not found"); sys.exit(1)
        ra, rb = analyze(fa, since, until), analyze(fb, since, until)
        show(ra); show(rb); compare(ra, rb); return
    f = find(pdir, a[0] if a else None)
    if not f:
        print("session not found"); sys.exit(1)
    show(analyze(f, since, until))


if __name__ == "__main__":
    main()
