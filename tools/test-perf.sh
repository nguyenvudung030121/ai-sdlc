#!/usr/bin/env bash
# Deterministic checks for gate/perf.sh (sdlc perf) on a throw-away repo, with a fake k6 — no load is generated, no network beyond localhost.
set -uo pipefail
CORE="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'kill "${SRV:-0}" 2>/dev/null; rm -rf "$T"' EXIT
rc=0
check() { # <name> <expected exit> <grep pattern> <actual exit> <output>
  if [ "$4" = "$2" ] && printf '%s\n' "$5" | grep -qE -- "$3"; then echo "PASS  $1"
  else echo "FAIL  $1 (exit $4, want $2; want /$3/)"; printf '%s\n' "$5" | sed 's/^/      /'; rc=1; fi
}

# A fake k6: writes a summary export in k6's format; FAKE_K6_EXIT=99 plays "thresholds crossed".
mkdir -p "$T/bin" "$T/repo"
cat > "$T/bin/k6" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = version ] && { echo "k6 v0.0.0-fake"; exit 0; }
out=""; while [ $# -gt 0 ]; do [ "$1" = "--summary-export" ] && out="$2"; shift; done
cat > "$out" <<'JSON'
{"metrics": {"http_req_duration{scenario:steady}": {"med": 10, "p(95)": 20, "p(99)": 30, "max": 40, "thresholds": {"max>=0": false, "p(95)<15": true}},
 "http_reqs{scenario:steady}": {"count": 300, "rate": 7.5}, "http_req_failed{scenario:steady}": {"passes": 0, "fails": 300, "value": 0},
 "checks": {"passes": 300, "fails": 0, "value": 1}}}
JSON
exit "${FAKE_K6_EXIT:-0}"
EOF
chmod +x "$T/bin/k6"

PORT=$(( 20000 + $$ % 20000 ))
python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1 & SRV=$!

cd "$T/repo" && git init -q -b main . && git config user.email t@t && git config user.name t
mkdir -p ai-sdlc/bin api web mobile
printf '{"name":"api","dependencies":{"@nestjs/core":"10"}}\n' > api/package.json
printf '{"name":"web","dependencies":{"next":"15","react":"19"}}\n' > web/package.json
printf 'name: mobile\n' > mobile/pubspec.yaml
cat > ai-sdlc/sdlc.config.sh <<EOF
SDLC_CORE="$CORE"
SDLC_APPS="api web mobile"
APP_api_DIR=api
APP_web_DIR=web
APP_mobile_DIR=mobile
APP_api_PERF_URL='http://127.0.0.1:$PORT'
APP_web_PERF_URL='https://shop.example.com'
EOF
cp "$CORE/templates/project/sdlc-shim" ai-sdlc/bin/sdlc
printf 'ai-sdlc/\n' > .gitignore && git add -A && git commit -qm base
S() { PATH="$T/bin:$PATH" bash ai-sdlc/bin/sdlc perf "$@" 2>&1; }
for _ in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null "http://127.0.0.1:$PORT" && break; sleep 0.3; done

out="$(S detect api/src/orders/service.ts)"; check "detect: a NestJS app is backend, with its checklist" 0 'app=api dir=api stacks=backend url=http://127.0.0.1:[0-9]+ checklists=backend-nestjs$' 0 "$out"
out="$(S detect web/app/page.tsx)"; check "detect: a Next.js app is web" 0 'app=web .*stacks=web .*checklists=web-react-next' 0 "$out"
out="$(S detect mobile/lib/main.dart)"; check "detect: a Flutter app is mobile-flutter" 0 'app=mobile .*stacks=mobile-flutter' 0 "$out"
out="$(PATH="/usr/bin:/bin" bash ai-sdlc/bin/sdlc perf check api 2>&1)"; ec=$?
check "check: no k6 is NOT READY, and the agent is told not to install it" 3 'k6 not found.*the agent does not' "$ec" "$out"
out="$(S check web)"; ec=$?; check "check: a host outside SDLC_PERF_HOSTS is refused" 3 'shop.example.com is not in SDLC_PERF_HOSTS' "$ec" "$out"
out="$(S check api)"; ec=$?; check "check: k6 present and the app answering is ready" 0 'answers' "$ec" "$out"

out="$(S new orders http list api)"; check "new: module file and scenario from the templates" 0 'created ai-sdlc/perf/orders.md.*' 0 "$(printf '%s' "$out" | tr '\n' ' ')"
out="$(S new orders http list api)"; check "new: never overwrites" 0 'keep +ai-sdlc/perf/orders/list.js' 0 "$out"
out="$(S run orders list --label baseline --repeat 3 --steady 30s)"; ec=$?
check "run: medians and steady-state req/s (count / steady seconds)" 1 'p95 20.0 ms .*10.0 req/s' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
check "run: a crossed threshold is reported" 1 'crossed: p\(95\)<15' "$ec" "$out"
check "run: the row is appended to the module file" 0 '\| baseline \| list \| [0-9a-f]+ \| 10.0 \| 20.0 \| 30.0 \| 10.0 \| 0.00% .*crossed' 0 "$(tail -1 ai-sdlc/perf/orders.md)"
out="$(FAKE_K6_EXIT=99 S run orders list --label tight --repeat 1)"; ec=$?; check "run: k6 exit 99 (thresholds) is still a measurement" 1 'recorded in' "$ec" "$out"
out="$(FAKE_K6_EXIT=107 S run orders list --label broken --repeat 1)"; ec=$?; check "run: any other k6 failure stops with its log" 2 'k6 failed \(exit 107\)' "$ec" "$out"
printf '// docs: https://grafana.com/docs/k6/\nimport http from "k6/http";\nexport default function () { http.get("https://api.example.com/orders"); }\n' > ai-sdlc/perf/orders/prod.js
out="$(S run orders prod --repeat 1)"; ec=$?; check "run: a hard-coded host outside SDLC_PERF_HOSTS is refused (comments may cite docs)" 3 'REFUSED: .*api.example.com' "$ec" "$out"

# ── Data & Disk I/O mode (0.36.0): detect, check without k6, new io, run, scale-ladder O(1) vs O(N), max-rss-mb, summary ──
mkdir -p pipe
printf '[project]\nname = "pipe"\ndependencies = ["pyarrow", "opensearch-py"]\n' > pipe/pyproject.toml
cat >> ai-sdlc/sdlc.config.sh <<'EOF'
SDLC_APPS="api web mobile pipe"
APP_pipe_DIR=pipe
EOF
out="$(S detect pipe/src/ingest.py)"; check "detect: a Python OpenSearch app is data-io with python-data-io and opensearch-ecs checklists" 0 'app=pipe dir=pipe stacks=data-io url= checklists=opensearch-ecs python-data-io$' 0 "$out"
out="$(PATH="/usr/bin:/bin" bash ai-sdlc/bin/sdlc perf check pipe 2>&1)"; ec=$?
check "check: data-io app is ready without k6 or PERF_URL" 0 'python: Python 3' "$ec" "$out"
out="$(S new ingest io parse pipe)"; ec=$?
check "new io: scaffolds io_module.md and parse.py" 0 'created ai-sdlc/perf/ingest\.md.*created ai-sdlc/perf/ingest/parse\.py \(io\)' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
out="$(S new ingest io parse pipe)"; ec=$?
check "new io: never overwrites existing scenario" 0 'keep +ai-sdlc/perf/ingest/parse\.py' "$ec" "$out"

# Constant-memory O(1) scenario across 1m -> 10m ladder passes
cat > ai-sdlc/perf/ingest/stream_ok.py <<'PY'
import argparse, json
from pathlib import Path
p = argparse.ArgumentParser()
p.add_argument("--scale", default="1m")
p.add_argument("--cold-cache", action="store_true")
p.add_argument("--summary-export", required=True)
a = p.parse_args()
b = 10 * 1024 * 1024 if a.scale == "10m" else 1 * 1024 * 1024
Path(a.summary_export).write_text(json.dumps({
    "wall_ms": 50.0 if a.scale == "10m" else 5.0,
    "bytes_processed": b,
    "rows_processed": b // 100,
    "peak_rss_mb": 42.0 if a.scale == "10m" else 40.0,
    "peak_uss_mb": 31.0 if a.scale == "10m" else 30.0,
    "thresholds": {},
}), encoding="utf-8")
PY
out="$(S run ingest stream_ok --label o1 --repeat 1 --ladder 1m,10m --cold-cache)"; ec=$?
check "run io --ladder: O(1) memory passes and records scale ladder held" 0 'scale ladder +O\(1\) held: 1\.03x .* over 10\.0x input' "$ec" "$out"
check "run io --ladder: appends Data/IO markdown rows to ingest.md" 0 '\| o1 \| stream_ok \| [0-9a-f]+\+? \| 10m \| 50\.0 \| 200\.0 \| .* \| 42\.0 \| 31\.0 \| .* \| ok \|' 0 "$(tail -1 ai-sdlc/perf/ingest.md)"

# Linear-memory O(N) scenario across 1m -> 10m ladder crosses O(N) threshold (exit 1)
cat > ai-sdlc/perf/ingest/leaky.py <<'PY'
import argparse, json
from pathlib import Path
p = argparse.ArgumentParser()
p.add_argument("--scale", default="1m")
p.add_argument("--cold-cache", action="store_true")
p.add_argument("--summary-export", required=True)
a = p.parse_args()
b = 10 * 1024 * 1024 if a.scale == "10m" else 1 * 1024 * 1024
Path(a.summary_export).write_text(json.dumps({
    "wall_ms": 100.0 if a.scale == "10m" else 10.0,
    "bytes_processed": b,
    "rows_processed": b // 100,
    "peak_rss_mb": 320.0 if a.scale == "10m" else 40.0,
    "peak_uss_mb": 300.0 if a.scale == "10m" else 30.0,
    "thresholds": {},
}), encoding="utf-8")
PY
out="$(S run ingest leaky --label leak --repeat 1 --ladder 1m,10m)"; ec=$?
check "run io --ladder: O(N) memory growth exits 1 and flags crossed" 1 'scale ladder +crossed — O\(N\) memory growth: 10\.00x' "$ec" "$out"
check "run io --ladder: records crossed (O(N) memory growth) in ingest.md" 0 '\| crossed \(O\(N\) memory growth\) \|' 0 "$(tail -1 ai-sdlc/perf/ingest.md)"

out="$(S run ingest stream_ok --label cap --repeat 1 --scale 1m --max-rss-mb 20)"; ec=$?
check "run io --max-rss-mb: flags crossed when peak memory exceeds ceiling" 1 'crossed: peak_mem>20MB' "$ec" "$out"
first_io_json="$(ls ai-sdlc/perf/ingest/runs/*-o1-1m-1.json | head -1)"
out="$(S summary "$first_io_json")"; ec=$?
check "summary: auto-detects and prints Data/IO JSON summary" 0 'scale 1m .*memory peak RSS 40\.0 MB' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"

# 0.38.2: summary sorts scales numerically by bytes (2m before 15m before 30m, not lexical 15m < 2m) and runner rejects missing --summary-export
printf '{"kind":"io","scale":"15m","scale_bytes":15728640,"wall_ms":10,"mb_per_s":1500,"rows_per_s":1000,"peak_rss_mb":50,"thresholds":{}}\n' > "$T/s_15m.json"
printf '{"kind":"io","scale":"2m","scale_bytes":2097152,"wall_ms":2,"mb_per_s":1000,"rows_per_s":1000,"peak_rss_mb":20,"thresholds":{}}\n' > "$T/s_2m.json"
printf '{"kind":"io","scale":"30m","scale_bytes":31457280,"wall_ms":30,"mb_per_s":1000,"rows_per_s":1000,"peak_rss_mb":120,"thresholds":{}}\n' > "$T/s_30m.json"
out="$(S summary "$T/s_15m.json" "$T/s_2m.json" "$T/s_30m.json")"; ec=$?
check "summary io: sorts scales numerically (2m -> 15m -> 30m) and detects O(N) over 15.0x input" 0 'scale 2m .*scale 15m .*scale 30m .*crossed — O\(N\) memory growth: 6\.00x .* over 15\.0x input' "$ec" "$(printf '%s' "$out" | tr '\n' ' ')"
printf 'print("noop")\n' > ai-sdlc/perf/ingest/noop_bad.py
out="$(S run ingest noop_bad --repeat 1 --scale 1m)"; ec=$?
check "run io: exits 2 when scenario exits 0 without writing --summary-export" 2 'exited 0 without writing --summary-export' "$ec" "$out"

# 0.39.0: perf check on a uv-workspace sub-app picks up the repo-root .venv/bin/python when sub-app has no local .venv
mkdir -p .venv/bin && printf '#!/bin/sh\nexec python3 "$@"\n' > .venv/bin/python && chmod +x .venv/bin/python
out="$(S check pipe)"; ec=$?
check "check io: sub-app uses repo-root .venv/bin/python in a uv workspace monorepo" 0 '\.venv/bin/python\)' "$ec" "$out"
rm -rf .venv

# 0.41.0: perf run auto-creates missing runs/ dir for ad-hoc scenarios written without perf new
mkdir -p ai-sdlc/perf/adhoc_io
cp ai-sdlc/perf/ingest/stream_ok.py ai-sdlc/perf/adhoc_io/direct.py
out="$(S run adhoc_io direct --repeat 1 --scale 1m)"; ec=$?
check "run io: auto-creates missing runs/ directory for ad-hoc scenario" 0 'thresholds: ok' "$ec" "$out"

exit $rc
