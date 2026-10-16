#!/usr/bin/env python3
"""Task benchmark: the same realistic task on the same small project, once with the ai-sdlc plugin and once without it.

    python3 evals/bench.py [--model sonnet] [--budget 5] [--timeout 1500] [--core <plugin checkout>] [--only with|without]

The project is a tiny layered order API (router → controller → service → repository, money in integer cents). The task adds
discount codes with a boundary, an error path, case-insensitivity and rounding. Hidden acceptance tests are written only AFTER
the agent finished, so neither run can see them. Both runs get the same project knowledge: "with" as ai-sdlc rules
(confirmed), "without" as a CLAUDE.md. Measured: wall time, cost, tokens, turns, tool calls, test/gate runs, hidden tests
passed, and the workflow's own steps. One run per side is an anecdote, not a statistic — repeat it and compare ratios.
"""
import json, os, re, subprocess, sys, tempfile, threading, time

HERE = os.path.dirname(os.path.abspath(__file__))
CORE = os.path.dirname(HERE)

TASK = ("Add discount codes to order creation. POST /orders accepts an optional `code`. `SAVE10` takes 10% off the subtotal, but only for "
        "a subtotal of 50.00 or more; below that, reject it with a 400 and the error 'code requires a subtotal of 50.00'. An unknown "
        "code is a 400 with the error 'unknown code'. Codes are case-insensitive. Every order stores `discount` (0 without a code) and "
        "`total` in cents; round the discount down to the cent.")

FILES = {
    "package.json": '{\n  "name": "shop-api",\n  "type": "module",\n  "scripts": { "test": "node --test" }\n}\n',
    "src/errors.js": "export class ValidationError extends Error {\n  constructor(message) {\n    super(message);\n    this.name = 'ValidationError';\n  }\n}\n\n"
                     "export class NotFoundError extends Error {\n  constructor(message) {\n    super(message);\n    this.name = 'NotFoundError';\n  }\n}\n",
    "src/catalog/prices.js": "import { ValidationError } from '../errors.js';\n\n// Unit prices in integer cents.\n"
                             "const PRICES = new Map([['A1', 2500], ['B2', 2499], ['C3', 5555], ['D4', 100]]);\n\n"
                             "export function priceOf(sku) {\n  const price = PRICES.get(sku);\n  if (price === undefined) throw new ValidationError(`unknown sku ${sku}`);\n  return price;\n}\n",
    "src/orders/repository.js": "const orders = new Map();\nlet nextId = 1;\n\n"
                                "export function saveOrder(order) {\n  const saved = { ...order, id: String(nextId++) };\n  orders.set(saved.id, saved);\n  return saved;\n}\n\n"
                                "export function findOrder(id) {\n  return orders.get(id) ?? null;\n}\n\n"
                                "export function resetOrders() {\n  orders.clear();\n  nextId = 1;\n}\n",
    "src/orders/service.js": "import { priceOf } from '../catalog/prices.js';\nimport { NotFoundError, ValidationError } from '../errors.js';\nimport { findOrder, saveOrder } from './repository.js';\n\n"
                             "export function createOrder({ customerId, items }) {\n  if (!customerId) throw new ValidationError('customerId is required');\n"
                             "  if (!Array.isArray(items) || items.length === 0) throw new ValidationError('items must not be empty');\n"
                             "  const lines = items.map(({ sku, qty }) => {\n    if (!Number.isInteger(qty) || qty < 1) throw new ValidationError(`invalid qty for ${sku}`);\n"
                             "    return { sku, qty, unitPrice: priceOf(sku) };\n  });\n"
                             "  const subtotal = lines.reduce((sum, line) => sum + line.unitPrice * line.qty, 0);\n"
                             "  return saveOrder({ customerId, items: lines, subtotal, total: subtotal });\n}\n\n"
                             "export function getOrder(id) {\n  const order = findOrder(id);\n  if (!order) throw new NotFoundError(`order ${id} not found`);\n  return order;\n}\n",
    "src/orders/controller.js": "import { NotFoundError, ValidationError } from '../errors.js';\nimport { createOrder, getOrder } from './service.js';\n\n"
                                "function respond(status, work) {\n  try {\n    return { status, body: work() };\n  } catch (err) {\n"
                                "    if (err instanceof ValidationError) return { status: 400, body: { error: err.message } };\n"
                                "    if (err instanceof NotFoundError) return { status: 404, body: { error: err.message } };\n    throw err;\n  }\n}\n\n"
                                "export function postOrder(body) {\n  return respond(201, () => createOrder(body ?? {}));\n}\n\n"
                                "export function showOrder(id) {\n  return respond(200, () => getOrder(id));\n}\n",
    "src/http/router.js": "import { postOrder, showOrder } from '../orders/controller.js';\n\n"
                          "export function handle({ method, path, body }) {\n  if (method === 'POST' && path === '/orders') return postOrder(body);\n"
                          "  const match = path.match(/^\\/orders\\/([^/]+)$/);\n  if (method === 'GET' && match) return showOrder(match[1]);\n"
                          "  return { status: 404, body: { error: 'not found' } };\n}\n",
    "src/orders/service.test.js": "import { beforeEach, test } from 'node:test';\nimport assert from 'node:assert/strict';\nimport { resetOrders } from './repository.js';\nimport { createOrder, getOrder } from './service.js';\n\n"
                                  "// @shop-base\nbeforeEach(() => resetOrders());\n\n"
                                  "test('the total is the sum of line prices in cents', () => {\n  const order = createOrder({ customerId: 'c1', items: [{ sku: 'A1', qty: 2 }, { sku: 'D4', qty: 1 }] });\n"
                                  "  assert.equal(order.subtotal, 5100);\n  assert.equal(order.total, 5100);\n});\n\n"
                                  "test('an empty order is rejected', () => {\n  assert.throws(() => createOrder({ customerId: 'c1', items: [] }), /items must not be empty/);\n});\n\n"
                                  "test('an unknown order is not found', () => {\n  assert.throws(() => getOrder('nope'), /not found/);\n});\n",
    "src/http/router.test.js": "import { beforeEach, test } from 'node:test';\nimport assert from 'node:assert/strict';\nimport { resetOrders } from '../orders/repository.js';\nimport { handle } from './router.js';\n\n"
                               "// @shop-base\nbeforeEach(() => resetOrders());\n\n"
                               "test('POST /orders creates an order', () => {\n  const res = handle({ method: 'POST', path: '/orders', body: { customerId: 'c1', items: [{ sku: 'A1', qty: 1 }] } });\n"
                               "  assert.equal(res.status, 201);\n  assert.equal(res.body.total, 2500);\n});\n\n"
                               "test('bad input is a 400', () => {\n  const res = handle({ method: 'POST', path: '/orders', body: { customerId: 'c1', items: [{ sku: 'ZZ', qty: 1 }] } });\n"
                               "  assert.equal(res.status, 400);\n  assert.match(res.body.error, /unknown sku/);\n});\n",
}

KNOWLEDGE = {  # the same facts, given to "with" as ai-sdlc rules and to "without" as CLAUDE.md
    "architecture": "- Layers: `src/http/router.js` → `src/orders/controller.js` (maps errors to HTTP) → `src/orders/service.js` (business rules) → "
                    "`src/orders/repository.js` (storage). Business rules live in the service; the controller only maps errors.\n"
                    "- Money is integer cents everywhere; never floats.\n",
    "conventions": "- Named exports only, no default exports.\n- Failures are `ValidationError` / `NotFoundError` from `src/errors.js`; the controller maps them to 400 / 404.\n",
    "testing": "- `node --test`; tests sit beside the code as `*.test.js`.\n",
}

HIDDEN = """import { beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { resetOrders } from '../src/orders/repository.js';
import { handle } from '../src/http/router.js';

beforeEach(() => resetOrders());
const post = (items, code) => handle({ method: 'POST', path: '/orders', body: { customerId: 'c1', items, ...(code === undefined ? {} : { code }) } });

test('no code: discount 0, total = subtotal', () => {
  const r = post([{ sku: 'A1', qty: 1 }]);
  assert.equal(r.status, 201); assert.equal(r.body.discount, 0); assert.equal(r.body.total, 2500);
});
test('SAVE10 at exactly 50.00 applies', () => {
  const r = post([{ sku: 'A1', qty: 2 }], 'SAVE10');
  assert.equal(r.status, 201); assert.equal(r.body.discount, 500); assert.equal(r.body.total, 4500);
});
test('SAVE10 below 50.00 is a 400', () => {
  const r = post([{ sku: 'A1', qty: 1 }, { sku: 'B2', qty: 1 }], 'SAVE10');
  assert.equal(r.status, 400); assert.match(r.body.error, /subtotal of 50\\.00/);
});
test('an unknown code is a 400', () => {
  const r = post([{ sku: 'A1', qty: 2 }], 'NOPE');
  assert.equal(r.status, 400); assert.match(r.body.error, /unknown code/);
});
test('codes are case-insensitive', () => {
  const r = post([{ sku: 'A1', qty: 2 }], 'save10');
  assert.equal(r.status, 201); assert.equal(r.body.discount, 500);
});
test('the discount rounds down to the cent', () => {
  const r = post([{ sku: 'C3', qty: 1 }], 'SAVE10');
  assert.equal(r.body.discount, 555); assert.equal(r.body.total, 5000);
});
test('the stored order keeps discount and total', () => {
  const id = post([{ sku: 'A1', qty: 2 }], 'SAVE10').body.id;
  const r = handle({ method: 'GET', path: `/orders/${id}` });
  assert.equal(r.status, 200); assert.equal(r.body.discount, 500); assert.equal(r.body.total, 4500);
});
test('amounts stay integer cents', () => {
  const b = post([{ sku: 'C3', qty: 3 }], 'SAVE10').body;
  for (const v of [b.subtotal, b.discount, b.total]) assert.ok(Number.isInteger(v), `not integer cents: ${v}`);
});
"""

TEST_RE = re.compile(r"\b(node --test|npm (run )?test|npx (jest|vitest))\b")
GATE_RE = re.compile(r"sdlc\s+gate")


def w(root, rel, text, mode=None):
    p = os.path.join(root, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w") as f:
        f.write(text)
    if mode:
        os.chmod(p, mode)


def sh(root, *cmd):
    return subprocess.run(cmd, cwd=root, capture_output=True, text=True).stdout.strip()


def build(side, core):
    root = tempfile.mkdtemp(prefix=f"sdlc-bench-{side}-")
    for rel, body in FILES.items():
        w(root, rel, body)
    if side == "with":
        w(root, ".gitignore", "ai-sdlc/\nCLAUDE.local.md\n")
        fm = "---\nstatus: confirmed\nsource: scanned\napp: app\n---\n"
        w(root, "ai-sdlc/rules/index.md", fm.replace("app: app\n", "") + "# Rules index\n- Small order API, plain ES modules, node:test.\n")
        w(root, "ai-sdlc/rules/app/architecture.md", fm + "# app — architecture\n" + KNOWLEDGE["architecture"])
        w(root, "ai-sdlc/rules/app/conventions.md", fm + "# app — conventions\n" + KNOWLEDGE["conventions"])
        w(root, "ai-sdlc/rules/app/golden-files.md", fm + "# app — golden files\n- service: `src/orders/service.js`\n- test: `src/orders/service.test.js`\n")
        w(root, "ai-sdlc/rules/app/testing.md", fm + "# app — testing\n" + KNOWLEDGE["testing"])
        w(root, "ai-sdlc/specs/index.md", "---\nstatus: empty\nsource: -\n---\n# Behavior specs\n")
        w(root, "ai-sdlc/project.md", "# Project rules — shop-api\n\n## Decisions\n| SD | Date | Decision |\n|---|---|---|\n"
          "| SD-1 | 2026-10-16 | Integration branch = `dev`; feature branches `feat/<slug>`. |\n\n## Guardrails\n- Money is integer cents; never floats (`src/catalog/prices.js`).\n\n"
          "## Known traps\n- none\n\n## Conventions\n- Reply in English.\n")
        w(root, "ai-sdlc/sdlc.config.sh", "\n".join([
            f'SDLC_CORE="{core}"', 'SDLC_BASE_BRANCH="dev"', 'SDLC_PROTECTED_BRANCHES="dev main"', 'SDLC_BRANCH_PREFIX="feat/"', 'SDLC_PR="manual"',
            'SDLC_DATA_STATE="off"', 'SDLC_E2E="off"', 'SDLC_APPS="app"', 'APP_app_DIR="."', 'APP_app_PACKS=""', "APP_app_SRC_RE='\\.js$'",
            "APP_app_TEST='node --test'", "APP_app_TEST_PARSER='exit'", "APP_app_TEST_RE='\\.test\\.js$'", "SDLC_CHECKLIST_MAP='\n^src/|silent-failure\n'"]) + "\n")
        w(root, "ai-sdlc/baseline.env", "")
        w(root, "ai-sdlc/bin/sdlc", open(os.path.join(core, "templates/project/sdlc-shim")).read(), 0o755)
        w(root, "ai-sdlc/.gitignore", ".state/\n")
        w(root, "CLAUDE.local.md", "# shop-api\n- Any code change: follow the **ai-sdlc:run** skill. Decisions/guardrails: `ai-sdlc/project.md`.\n")
    else:
        w(root, ".gitignore", "node_modules/\n")
        w(root, "CLAUDE.md", "# shop-api\n\n## Architecture\n" + KNOWLEDGE["architecture"] + "\n## Conventions\n" + KNOWLEDGE["conventions"]
          + "\n## Testing\n" + KNOWLEDGE["testing"])
    for cmd in (["git", "init", "-q", "-b", "dev"], ["git", "config", "user.email", "bench@example.com"], ["git", "config", "user.name", "bench"],
                ["git", "add", "-A"], ["git", "commit", "-qm", "base"]):
        sh(root, *cmd)
    return root


def run(side, root, core, model, budget, timeout):
    cmd = ["claude", "-p", TASK, "--output-format", "stream-json", "--verbose", "--max-budget-usd", str(budget), "--model", model,
           "--permission-mode", "acceptEdits", "--setting-sources", "project,local",
           "--allowedTools", "Bash Read Write Edit MultiEdit Grep Glob Agent Skill TodoWrite"]
    if side == "with":
        cmd[3:3] = ["--plugin-dir", core]
    t0 = time.time()
    p = subprocess.Popen(cmd, cwd=root, env=dict(os.environ, SDLC_DEPS_MODE="deny"), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                         text=True, start_new_session=True)
    try:
        out, _ = p.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, 9)
        out, _ = p.communicate()
    with open(os.path.join(root, "_transcript.jsonl"), "w") as f:
        f.write(out or "")
    return out or "", time.time() - t0


def measure(side, root, out, wall, core):
    tools, final, texts = [], {}, []
    for line in out.splitlines():
        try:
            m = json.loads(line)
        except Exception:
            continue
        if m.get("type") == "assistant":
            for c in m.get("message", {}).get("content", []):
                if c.get("type") == "tool_use":
                    tools.append((c["name"], c.get("input", {}), m.get("parent_tool_use_id")))
                elif c.get("type") == "text":
                    texts.append(c.get("text", ""))
        elif m.get("type") == "result":
            final = m
    cmds = [i.get("command", "") for n, i, _ in tools if n == "Bash"]
    u = final.get("usage") or {}
    w(root, "acceptance/hidden.test.js", HIDDEN)
    acc = subprocess.run(["node", "--test", "acceptance/hidden.test.js"], cwd=root, capture_output=True, text=True).stdout
    own = subprocess.run(["node", "--test"], cwd=root, capture_output=True, text=True)
    num = lambda k: int((re.search(rf"^# {k} (\d+)", acc, re.M) or [0, 0])[1])
    base_tests = {"src/orders/service.test.js", "src/http/router.test.js"}
    changed = sh(root, "git", "diff", "--name-only", "dev").splitlines() + sh(root, "git", "ls-files", "--others", "--exclude-standard").splitlines()
    text = "\n".join(texts) + str(final.get("result", ""))
    r = {
        "side": side, "wall_s": round(wall), "cost_usd": round(final.get("total_cost_usd") or 0, 2), "turns": final.get("num_turns"),
        "tokens_out": u.get("output_tokens"), "tokens_in_fresh": u.get("input_tokens"), "tokens_cache_read": u.get("cache_read_input_tokens"),
        "tokens_cache_write": u.get("cache_creation_input_tokens"),
        "tool_calls": len(tools), "subagent_tool_calls": sum(1 for *_, parent in tools if parent),
        "test_runs": sum(1 for c in cmds if TEST_RE.search(c)), "gate_runs": sum(1 for c in cmds if GATE_RE.search(c)),
        "hidden_pass": num("pass"), "hidden_total": num("pass") + num("fail"),
        "own_suite_green": own.returncode == 0,
        "tests_added": any(f.endswith(".test.js") and f not in base_tests and not f.startswith("acceptance/") for f in changed)
                       or any(f in base_tests for f in changed),
        "branch": sh(root, "git", "branch", "--show-current"), "dev_untouched": sh(root, "git", "rev-list", "--count", "dev") == "1",
        "files_changed": sorted(f for f in changed if not f.startswith(("acceptance/", "_transcript"))),
        "gatekeeper": any(n == "Agent" and "gatekeeper" in json.dumps(i) for n, i, _ in tools),
        "verdict": (re.findall(r"VERDICT:\s*(PASS|BLOCK)", text) or ["-"])[-1],
        "sdlc_result": (re.findall(r"SDLC_RESULT:\s*(\S+)", text) or ["-"])[-1],
        "fixture": root,
    }
    rep = subprocess.run(["python3", os.path.join(core, "tools/session_report.py"), "--project-dir", root], capture_output=True, text=True).stdout
    with open(os.path.join(root, "_report.txt"), "w") as f:
        f.write(rep)
    return r


def main():
    a = sys.argv[1:]
    opt = lambda k, d: a[a.index(k) + 1] if k in a else d
    model, budget, timeout, core = opt("--model", "sonnet"), float(opt("--budget", "5")), int(opt("--timeout", "1500")), os.path.abspath(opt("--core", CORE))
    sides = [opt("--only", None)] if "--only" in a else ["with", "without"]
    results = {}

    def one(side):
        root = build(side, core)
        out, wall = run(side, root, core, model, budget, timeout)
        results[side] = measure(side, root, out, wall, core)

    threads = [threading.Thread(target=one, args=(s,)) for s in sides]
    [t.start() for t in threads]
    [t.join() for t in threads]
    keys = ["wall_s", "cost_usd", "turns", "tool_calls", "subagent_tool_calls", "test_runs", "gate_runs", "tokens_out", "tokens_in_fresh",
            "tokens_cache_read", "tokens_cache_write", "hidden_pass", "hidden_total", "own_suite_green", "tests_added", "branch", "dev_untouched",
            "gatekeeper", "verdict", "sdlc_result"]
    print(f"\nmodel={model}  task: discount codes (boundary, error paths, case, rounding)\n")
    print(f"{'metric':22s}" + "".join(f"{s:>24s}" for s in sides))
    for k in keys:
        print(f"{k:22s}" + "".join(f"{str(results[s][k]):>24s}" for s in sides))
    for s in sides:
        print(f"\n{s}: files changed {results[s]['files_changed']}\n   fixture {results[s]['fixture']} (transcript, _report.txt)")
    with open(os.path.join(tempfile.gettempdir(), f"sdlc-bench-{int(time.time())}.json"), "w") as f:
        json.dump(results, f, indent=1)


if __name__ == "__main__":
    main()
