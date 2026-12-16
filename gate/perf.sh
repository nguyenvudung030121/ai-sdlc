#!/usr/bin/env bash
# Performance measurement on demand — the /ai-sdlc:perf skill drives it. Never part of the gate: nothing here blocks a change.
#   perf.sh detect [path|app]                                           app, dir, stack(s) and base URL of the code at <path>
#   perf.sh check  [app] [--kind http|browser|io]                       k6 + URL ready (http/browser) or Python runner ready (io — no k6 needed)
#   perf.sh new    <module> <http|browser|io> <scenario> [app]          ai-sdlc/perf/<module>.md + scenario (.js for k6, .py for Data/IO; never overwrites)
#   perf.sh run    <module> <scenario> [--label L] [--repeat N] [--warmup 10s] [--steady 30s] [--scale S] [--ladder S1,S2,...] [--cold-cache] [--max-rss-ratio R] [--max-rss-mb N] [--memcap MB] [--app id]
#                                                                       runs N times (default 3), saves summaries, prints medians and appends to <module>.md
#   perf.sh summary <summary.json>...                                   medians of k6 or Data/IO summary exports, as a compact block
# Config (ai-sdlc/sdlc.config.sh): SDLC_PERF_HOSTS (hosts k6 may target; default "localhost 127.0.0.1 ::1") ·
#   APP_<id>_PERF_URL (default: the first of APP_<id>_E2E_URLS) · SDLC_PERF_NOTE (how to start the app for measuring).
# Exit: 0 ok · 1 thresholds or O(N) memory ladder crossed · 2 usage, config or runner error · 3 not ready (k6/python missing, host not allowed, app not answering)
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not inside a git repo"; exit 2; }
cd "$ROOT" || exit 2
CORE="$(cd "$(dirname "$0")/.." && pwd)"
PD="ai-sdlc/perf"
HOSTS="${SDLC_PERF_HOSTS:-localhost 127.0.0.1 ::1}"

PY_BIN=""
for _p in "${SDLC_PYTHON:-}" python3 python; do
  [ -n "$_p" ] || continue
  _pp="$(command -v "$_p" 2>/dev/null || true)"
  [ -n "$_pp" ] || continue
  case "$_pp" in *WindowsApps*) continue ;; esac
  PY_BIN="$_pp"; break
done
[ -n "$PY_BIN" ] || PY_BIN="python3"

ev() { eval "printf '%s' \"\${APP_$1_$2:-}\""; }
adir() { local d; d="$(ev "$1" DIR)"; printf '%s' "${d:-$1}"; }
first_app() { set -- ${SDLC_APPS:-}; printf '%s' "${1:-}"; }
app_of() { # <path or app id> → app whose DIR is the longest prefix of the path
  local t="${1#./}" a d best="" len=-1
  for a in ${SDLC_APPS:-}; do [ "$a" = "$t" ] && { printf '%s' "$a"; return; }; done
  for a in ${SDLC_APPS:-}; do
    d="$(adir "$a")"
    if [ "$d" = "." ]; then [ "$len" -lt 0 ] && { best="$a"; len=0; }
    else case "$t" in "$d"|"$d"/*) [ "${#d}" -gt "$len" ] && { best="$a"; len="${#d}"; } ;; esac; fi
  done
  printf '%s' "${best:-$(first_app)}"
}
url_of() { local u; u="$(ev "$1" PERF_URL)"; [ -z "$u" ] && { set -- $(ev "$1" E2E_URLS); u="${1:-}"; }; printf '%s' "$u"; }
host_of() { printf '%s' "$1" | sed -E 's#^[a-zA-Z]+://##; s#^\[([^]]+)\].*#\1#; s#[:/?].*$##'; }
allowed() { case " $HOSTS " in *" $(host_of "$1") "*) return 0 ;; esac; return 1; }
app_python() { # <dir> → app or monorepo-root virtualenv python if present, else PY_BIN
  local d="$1"
  if [ -x "$d/.venv/bin/python" ]; then printf '%s' "$ROOT/$d/.venv/bin/python"
  elif [ -x "$d/.venv/bin/python3" ]; then printf '%s' "$ROOT/$d/.venv/bin/python3"
  elif [ -f "$d/.venv/Scripts/python.exe" ]; then printf '%s' "$ROOT/$d/.venv/Scripts/python.exe"
  elif [ -x "$d/venv/bin/python" ]; then printf '%s' "$ROOT/$d/venv/bin/python"
  elif [ -x "$ROOT/.venv/bin/python" ]; then printf '%s' "$ROOT/.venv/bin/python"
  elif [ -x "$ROOT/.venv/bin/python3" ]; then printf '%s' "$ROOT/.venv/bin/python3"
  elif [ -f "$ROOT/.venv/Scripts/python.exe" ]; then printf '%s' "$ROOT/.venv/Scripts/python.exe"
  elif [ -x "$ROOT/venv/bin/python" ]; then printf '%s' "$ROOT/venv/bin/python"
  else printf '%s' "$PY_BIN"; fi
}

node_stacks_of() {
  "$PY_BIN" - "$1" <<'PY'
import json, sys
p = json.load(open(sys.argv[1])); d = {**p.get("dependencies", {}), **p.get("devDependencies", {})}
out = []
if any(k in d for k in ("@nestjs/core", "express", "fastify", "koa", "hono", "@hapi/hapi", "@prisma/client")): out.append("backend")
if any(k in d for k in ("next", "react", "vue", "@angular/core", "svelte", "vite", "nuxt")): out.append("web")
print(" ".join(out) or "backend")
PY
}

node_checklists_of() {
  "$PY_BIN" - "$1" <<'PY2'
import json, sys
p = json.load(open(sys.argv[1])); d = {**p.get("dependencies", {}), **p.get("devDependencies", {})}
out = (["backend-nestjs"] if "@nestjs/core" in d else []) + (["db-prisma"] if "@prisma/client" in d or "prisma" in d else []) \
    + (["web-react-next"] if "react" in d or "next" in d else [])
print(" ".join(out))
PY2
}

stacks_of() { # <dir> → backend web data-io mobile-flutter mobile-android mobile-ios (any that apply)
  local d="$1" s=""
  [ -f "$d/pubspec.yaml" ] && s="$s mobile-flutter"
  { [ -f "$d/gradlew" ] || ls "$d"/*/src/main/AndroidManifest.xml >/dev/null 2>&1; } && s="$s mobile-android"
  { ls -d "$d"/*.xcodeproj >/dev/null 2>&1 || [ -f "$d/Package.swift" ]; } && s="$s mobile-ios"
  { [ -f "$d/pyproject.toml" ] || [ -f "$d/requirements.txt" ]; } && s="$s data-io"
  [ -f "$d/package.json" ] && s="$s $(node_stacks_of "$d/package.json")"
  printf '%s' "$s" | tr -s ' ' '\n' | grep -v '^$' | sort -u | tr '\n' ' ' | sed 's/ $//'
}

checklists_of() { # <dir> → the review checklists with perf lines for this app (names for: sdlc checklist <name>)
  local d="$1" c=""
  [ -f "$d/pubspec.yaml" ] && c="$c mobile-flutter"
  { [ -f "$d/gradlew" ] || ls "$d"/*/src/main/AndroidManifest.xml >/dev/null 2>&1; } && c="$c mobile-android"
  { ls -d "$d"/*.xcodeproj >/dev/null 2>&1 || [ -f "$d/Package.swift" ]; } && c="$c mobile-ios"
  if [ -f "$d/pyproject.toml" ] || [ -f "$d/requirements.txt" ]; then
    c="$c python-data-io"
    grep -qiE 'opensearch|elasticsearch' "$d/pyproject.toml" "$d"/requirements*.txt 2>/dev/null && c="$c opensearch-ecs"
  fi
  [ -f "$d/package.json" ] && c="$c $(node_checklists_of "$d/package.json")"
  printf '%s' "$c" | tr -s ' ' '\n' | grep -v '^$' | sort -u | tr '\n' ' ' | sed 's/ $//'
}

check_io() { # <app> → 0 ready, 3 not ready (Python runner ready; no k6 or HTTP URL needed)
  local app="$1" d py ver has_psutil has_duckdb
  d="$(adir "$app")"; py="$(app_python "$d")"
  if ! ver="$("$py" --version 2>&1)"; then
    echo "NOT READY: Python interpreter not usable ($py) — install Python 3 or create .venv"
    return 3
  fi
  echo "python: $ver ($py)"
  has_psutil="$("$py" -c 'import psutil; print(psutil.__version__)' 2>/dev/null || true)"
  has_duckdb="$("$py" -c 'import duckdb; print(duckdb.__version__)' 2>/dev/null || true)"
  if [ -n "$has_psutil" ]; then echo "psutil: $has_psutil (RSS + USS + I/O sampling)"
  else echo "psutil: not installed (falling back to stdlib resource.getrusage Peak RSS)"; fi
  if [ -n "$has_duckdb" ]; then echo "duckdb: $has_duckdb (fast synthetic dataset generation)"
  else echo "duckdb: not installed (optional — scenario template uses fast chunked fallback)"; fi
  [ -f "$CORE/gate/memcap.sh" ] && bash "$CORE/gate/memcap.sh" check
  return 0
}

check() { # <app> [kind] → 0 ready, 3 not ready (reasons printed)
  local app="$1" kind="${2:-}" u rc=0 code st
  u="$(url_of "$app")"
  if [ -z "$kind" ] && [ -z "$u" ]; then
    st="$(stacks_of "$(adir "$app")")"
    [ "$st" = "data-io" ] && kind="io"
  fi
  [ "$kind" = "io" ] && { check_io "$app"; return $?; }
  if command -v k6 >/dev/null 2>&1; then echo "k6:    $(k6 version 2>/dev/null | head -1)"
  else echo "NOT READY: k6 not found — the user installs it (https://grafana.com/docs/k6/latest/set-up/install-k6/: brew install k6 · choco install k6 · the k6 apt/rpm repo); the agent does not"; rc=3; fi
  if [ -z "$u" ]; then echo "NOT READY: no base URL for app '$app' — set APP_${app}_PERF_URL in ai-sdlc/sdlc.config.sh"; return 3; fi
  if ! allowed "$u"; then echo "NOT READY: $(host_of "$u") is not in SDLC_PERF_HOSTS ($HOSTS) — perf never targets production; add a host only for a dedicated test environment"; return 3; fi
  code="$(curl -s -o /dev/null -m 5 -w '%{http_code}' "$u" 2>/dev/null)"
  if [ -z "$code" ] || [ "$code" = 000 ]; then echo "NOT READY: no response from $u — start the app as built for production (not dev mode)${SDLC_PERF_NOTE:+ · $SDLC_PERF_NOTE}"; rc=3
  else echo "app:   $u answers ($code)"; fi
  return $rc
}

summarize() { # <label> <warmup> <steady> <json>... → compact block on stdout; "ROW|…" line last (for the module table)
  "$PY_BIN" - "$@" <<'PY'
import json, re, statistics, sys
label, warm, steady, files = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
def secs(v):
    m = re.fullmatch(r"(\d+(?:\.\d+)?)(ms|s|m|h)?", v or "")
    return float(m[1]) * {"ms": 0.001, "s": 1, "m": 60, "h": 3600, None: 1}[m[2]] if m else None
runs = [json.load(open(f))["metrics"] for f in files]
def pick(m, name):  # steady-state submetric when the scenario defines one, else the whole run
    return (m.get(name + "{scenario:steady}"), True) if name + "{scenario:steady}" in m else (m.get(name), False)
def med(vals):
    vals = [v for v in vals if v is not None]
    return statistics.median(vals) if vals else None
rows = {}
for key, stat in (("p50", "med"), ("p95", "p(95)"), ("p99", "p(99)"), ("max", "max")):
    rows[key] = med([(pick(m, "http_req_duration")[0] or {}).get(stat) for m in runs])
steady_used = any(pick(m, "http_req_duration")[1] for m in runs)
st = secs(steady)
rps = []
for m in runs:
    r, sub = pick(m, "http_reqs")
    if r: rps.append(r["count"] / st if sub and st else r.get("rate"))
rows["rps"] = med(rps)
rows["failed"] = med([(pick(m, "http_req_failed")[0] or {}).get("value") for m in runs])
rows["checks"] = med([(m.get("checks") or {}).get("value") for m in runs])
vit = {k: med([(m.get("browser_web_vital_" + k) or {}).get("p(75)") for m in runs]) for k in ("lcp", "inp", "cls", "fcp", "ttfb")}
crossed = sorted({t for m in runs for v in m.values() if isinstance(v, dict) for t, bad in (v.get("thresholds") or {}).items() if bad})
browser_only = rows["p95"] is None and any(v is not None for v in vit.values())
print(f"runs: {len(runs)} (medians) · " + ("browser scenario" if browser_only else f"steady state {steady} after {warm} warm-up" if steady_used else "whole run (no 'steady' scenario in the script)"))
f = lambda v, d=0: "-" if v is None else f"{v:.{d}f}"
pct = lambda v: "-" if v is None else f"{100 * v:.2f}%"
if rows["p95"] is not None:
    print(f"http_req_duration   p50 {f(rows['p50'], 1)} ms · p95 {f(rows['p95'], 1)} ms · p99 {f(rows['p99'], 1)} ms · max {f(rows['max'], 1)} ms")
    print(f"throughput          {f(rows['rps'], 1)} req/s · failed {pct(rows['failed'])} · checks {pct(rows['checks'])}")
if any(v is not None for v in vit.values()):
    print("web vitals (p75)    " + " · ".join(f"{k.upper()} {f(v, 3 if k == 'cls' else 0)}{'' if k == 'cls' else ' ms'}" for k, v in vit.items() if v is not None))
print("thresholds          " + ("crossed: " + ", ".join(crossed) if crossed else "all held (or none set)"))
print("ROW|" + "|".join([f(rows["p50"], 1), f(rows["p95"], 1), f(rows["p99"], 1), f(rows["rps"], 1), pct(rows["failed"]),
                        f(vit["lcp"]), f(vit["inp"]), f(vit["cls"], 3), "crossed" if crossed else "ok"]))
PY
}

summarize_io() { # <max_rss_ratio> <max_rss_mb> <min_delta_mb> <json>... → compact block; one "ROW|<scale>|..." per scale
  "$PY_BIN" - "$@" <<'PY'
import json, statistics, sys

max_ratio = float(sys.argv[1])
max_rss_mb = float(sys.argv[2])
min_delta_mb = float(sys.argv[3])
files = sys.argv[4:]

def med(vals):
    vals = [v for v in vals if v is not None]
    return statistics.median(vals) if vals else None

def fmt(v, d=1):
    return "-" if v is None else f"{v:.{d}f}"

grouped = {}
order = []
for fpath in files:
    d = json.load(open(fpath, encoding="utf-8"))
    sc = str(d.get("scale") or "default")
    if sc not in grouped:
        grouped[sc] = []
        order.append(sc)
    grouped[sc].append(d)

stats_by_scale = {}
for sc in order:
    runs = grouped[sc]
    crossed = sorted({t for r in runs for t, bad in (r.get("thresholds") or {}).items() if bad})
    rss = med([r.get("peak_rss_mb") for r in runs])
    uss = med([r.get("peak_uss_mb") for r in runs])
    mem = uss if uss is not None else rss
    if max_rss_mb > 0 and mem is not None and mem > max_rss_mb:
        crossed.append(f"peak_mem>{max_rss_mb:g}MB")
    stats_by_scale[sc] = {
        "n": len(runs),
        "bytes": med([r.get("scale_bytes") or r.get("bytes_processed") or 0 for r in runs]) or 0,
        "wall_ms": med([r.get("wall_ms") for r in runs]),
        "mb_s": med([r.get("mb_per_s") for r in runs]),
        "rows_s": med([r.get("rows_per_s") for r in runs]),
        "rss": rss,
        "uss": uss,
        "mem": mem,
        "io_read": med([r.get("io_read_mb") for r in runs]),
        "cold": any(r.get("cold_cache") for r in runs),
        "crossed": crossed,
    }

order.sort(key=lambda sc: (stats_by_scale[sc]["bytes"], sc))

ladder_note = ""
ladder_crossed = False
if len(order) >= 2:
    s0, s1 = stats_by_scale[order[0]], stats_by_scale[order[-1]]
    b0, b1 = s0["bytes"], s1["bytes"]
    m0, m1 = s0["mem"], s1["mem"]
    if b0 > 0 and b1 > b0 and m0 is not None and m1 is not None and m0 > 0:
        scale_ratio = b1 / b0
        mem_ratio = m1 / m0
        delta_mb = m1 - m0
        if scale_ratio >= 3.0 and mem_ratio > max_ratio and delta_mb >= min_delta_mb:
            ladder_crossed = True
            ladder_note = f"O(N) memory growth: {mem_ratio:.2f}x (+{delta_mb:.1f} MB) over {scale_ratio:.1f}x input (limit {max_ratio:g}x)"
            s1["crossed"].append(ladder_note)
        else:
            ladder_note = f"O(1) held: {mem_ratio:.2f}x (+{delta_mb:.1f} MB) over {scale_ratio:.1f}x input (limit {max_ratio:g}x)"

for sc in order:
    st = stats_by_scale[sc]
    cold_s = " · cold-cache" if st["cold"] else ""
    print(f"scale {sc} ({st['n']} run(s), medians{cold_s})")
    print(f"  wall {fmt(st['wall_ms'], 1)} ms · throughput {fmt(st['mb_s'], 1)} MB/s · {fmt(st['rows_s'], 0)} rows/s")
    print(f"  memory peak RSS {fmt(st['rss'], 1)} MB · peak USS {fmt(st['uss'], 1)} MB · I/O read {fmt(st['io_read'], 1)} MB")
    print("  thresholds: " + ("crossed: " + "; ".join(st["crossed"]) if st["crossed"] else "ok"))

if ladder_note:
    print(f"scale ladder        {'crossed — ' if ladder_crossed else ''}{ladder_note}")

for sc in order:
    st = stats_by_scale[sc]
    status = "crossed" if st["crossed"] else "ok"
    if status == "crossed" and ladder_crossed and sc == order[-1]:
        status = "crossed (O(N) memory growth)"
    print("ROW|" + "|".join([
        sc,
        fmt(st["wall_ms"], 1),
        fmt(st["mb_s"], 1),
        fmt(st["rows_s"], 0),
        fmt(st["rss"], 1),
        fmt(st["uss"], 1),
        fmt(st["io_read"], 1),
        status,
    ]))
PY
}

sub="${1:-}"; shift || true
case "$sub" in
  detect)
    t="${1:-.}"; app="$(app_of "$t")"; [ -n "$app" ] || { echo "no app in SDLC_APPS"; exit 2; }
    d="$(adir "$app")"
    echo "app=$app dir=$d stacks=$(stacks_of "$d") url=$(url_of "$app") checklists=$(checklists_of "$d")" ;;
  check)
    app_arg="."; kind_arg=""
    while [ $# -gt 0 ]; do
      case "$1" in --kind) kind_arg="$2"; shift 2 ;; *) app_arg="$1"; shift ;; esac
    done
    app="$(app_of "$app_arg")"; check "$app" "$kind_arg"; exit $? ;;
  new)
    mod="${1:-}"; kind="${2:-}"; scen="${3:-}"; app="$(app_of "${4:-.}")"
    case "$mod$scen" in *[!a-z0-9_-]*|"") echo "usage: new <module> <http|browser|io> <scenario> [app] — names: lowercase letters, digits, - and _"; exit 2 ;; esac
    case "$kind" in http|browser|io) ;; *) echo "kind must be http, browser, or io (mobile on-device numbers come from the platform tools: see the mobile reference)"; exit 2 ;; esac
    mkdir -p "$PD/$mod/runs"
    mod_tpl="$CORE/templates/perf/module.md"; [ "$kind" = io ] && mod_tpl="$CORE/templates/perf/io_module.md"
    if [ -f "$PD/$mod.md" ]; then echo "keep    $PD/$mod.md"
    else
      sed -e "s|__MODULE__|$mod|g" -e "s|__APP__|$app|g" -e "s|__STACK__|$(stacks_of "$(adir "$app")")|g" -e "s|__DATE__|$(date +%Y-%m-%d)|g" \
          -e "s|__MACHINE__|$(uname -sm) · $(getconf _NPROCESSORS_ONLN 2>/dev/null || echo '?') CPUs|g" "$mod_tpl" > "$PD/$mod.md"
      echo "created $PD/$mod.md"
    fi
    if [ "$kind" = io ]; then
      if [ -f "$PD/$mod/$scen.py" ]; then echo "keep    $PD/$mod/$scen.py"
      else sed -e "s|__MODULE__|$mod|g" -e "s|__SCENARIO__|$scen|g" "$CORE/templates/perf/io.py" > "$PD/$mod/$scen.py"; chmod +x "$PD/$mod/$scen.py"; echo "created $PD/$mod/$scen.py (io)"; fi
    else
      if [ -f "$PD/$mod/$scen.js" ]; then echo "keep    $PD/$mod/$scen.js"
      else sed -e "s|__MODULE__|$mod|g" -e "s|__SCENARIO__|$scen|g" "$CORE/templates/perf/$kind.js" > "$PD/$mod/$scen.js"; echo "created $PD/$mod/$scen.js ($kind)"; fi
    fi ;;
  run)
    mod="${1:-}"; scen="${2:-}"; shift 2 2>/dev/null || { echo "usage: run <module> <scenario> [--label L] [--repeat N] [--warmup 10s] [--steady 30s] [--scale S] [--ladder S1,S2] [--cold-cache] [--max-rss-ratio R] [--max-rss-mb N] [--memcap MB] [--app id]"; exit 2; }
    label="run"; rep=3; warm="10s"; steady="30s"; app=""; scale="default"; ladder=""; cold=0; max_ratio="1.8"; max_rss="0"; min_delta="20"; memcap="0"
    while [ $# -gt 0 ]; do case "$1" in
      --label) label="$2"; shift 2 ;; --repeat) rep="$2"; shift 2 ;; --warmup) warm="$2"; shift 2 ;; --steady) steady="$2"; shift 2 ;; --app) app="$2"; shift 2 ;;
      --scale) scale="$2"; shift 2 ;; --ladder) ladder="$2"; shift 2 ;; --cold-cache) cold=1; shift ;;
      --max-rss-ratio) max_ratio="$2"; shift 2 ;; --max-rss-mb) max_rss="$2"; shift 2 ;; --min-delta-mb) min_delta="$2"; shift 2 ;; --memcap) memcap="$2"; shift 2 ;;
      *) echo "unknown option $1"; exit 2 ;; esac; done
    [ -n "$app" ] || app="$(sed -n 's/^app: *//p' "$PD/$mod.md" 2>/dev/null | head -1)"; [ -n "$app" ] || app="$(first_app)"

    if [ -f "$PD/$mod/$scen.py" ]; then
      script="$PD/$mod/$scen.py"
      check_io "$app" >/dev/null || { check_io "$app"; exit 3; }
      mkdir -p "$PD/$mod/runs"
      py="$(app_python "$(adir "$app")")"
      ts="$(date +%Y%m%d-%H%M%S)"; files=""; worst=0
      if [ -n "$ladder" ]; then scales="$(printf '%s' "$ladder" | tr ',' ' ')"; else scales="$scale"; fi
      echo "io · $script · label $label · scales [$scales] · $rep run(s) each$([ "$cold" = 1 ] && echo ' · cold-cache')$([ "$memcap" -gt 0 ] && echo " · memcap ${memcap}M")"
      for sc in $scales; do
        for i in $(seq 1 "$rep"); do
          out="$PD/$mod/runs/$ts-$label-$sc-$i.json"; log="$PD/$mod/runs/$ts-$label-$sc-$i.log"
          cold_flag=""; [ "$cold" = 1 ] && cold_flag="--cold-cache"
          # shellcheck disable=SC2086
          "$PY_BIN" "$CORE/tools/io_bench_runner.py" --python "$py" --script "$script" --scale "$sc" --summary-export "$out" \
            --memcap-sh "$CORE/gate/memcap.sh" --memcap-mb "$memcap" $cold_flag >"$log" 2>&1; rc=$?
          if [ "$rc" != 0 ]; then
            echo "io benchmark failed (scale $sc, exit $rc) — $log"; tail -15 "$log" | sed 's/^/    /'; exit 2
          fi
          [ -f "$out" ] && files="$files $out"
        done
      done
      # shellcheck disable=SC2086
      block="$(summarize_io "$max_ratio" "$max_rss" "$min_delta" $files)" || exit 2
      printf '%s\n' "$block" | grep -v '^ROW|'
      commit_sha="$(git rev-parse --short HEAD 2>/dev/null)$(git diff --quiet 2>/dev/null || echo '+')"
      while IFS= read -r row; do
        [ -n "$row" ] || continue
        case "$row" in *"|crossed"*) worst=1 ;; esac
        if [ -f "$PD/$mod.md" ]; then
          printf '| %s | %s | %s | %s | %s |\n' "$(date '+%Y-%m-%d %H:%M')" "$label" "$scen" "$commit_sha" \
            "$(printf '%s' "$row" | sed 's/|/ | /g')" >> "$PD/$mod.md"
        fi
      done <<< "$(printf '%s\n' "$block" | sed -n 's/^ROW|//p')"
      [ -f "$PD/$mod.md" ] && echo "recorded in $PD/$mod.md"
      exit $worst
    fi

    script="$PD/$mod/$scen.js"; [ -f "$script" ] || { echo "no scenario $script (or $PD/$mod/$scen.py) — create it: sdlc perf new $mod <http|browser|io> $scen"; exit 2; }
    check "$app" >/dev/null || { check "$app"; exit 3; }
    for h in $(grep -vE '^[[:space:]]*(//|\*)' "$script" | grep -oE "https?://[^/\"'\` \$]+" | sed -E 's#^https?://##; s#:.*$##' | sort -u); do   # comments may cite docs
      case " $HOSTS " in *" $h "*) ;; *) echo "REFUSED: $script names host $h, which is not in SDLC_PERF_HOSTS — use \${__ENV.BASE_URL}; perf never targets production"; exit 3 ;; esac
    done
    url="$(url_of "$app")"; ts="$(date +%Y%m%d-%H%M%S)"; files=""; worst=0
    mkdir -p "$PD/$mod/runs"
    echo "k6 · $script · $url · label $label · $rep run(s)"
    for i in $(seq 1 "$rep"); do
      out="$PD/$mod/runs/$ts-$label-$i.json"; log="$PD/$mod/runs/$ts-$label-$i.log"
      k6 run --quiet --no-color --summary-trend-stats "avg,min,med,max,p(75),p(90),p(95),p(99)" --summary-export "$out" \
        -e BASE_URL="$url" -e WARMUP="$warm" -e STEADY="$steady" "$script" >"$log" 2>&1; rc=$?
      case "$rc" in
        0) ;; 99) worst=1 ;;   # thresholds crossed: still a measurement
        *) echo "k6 failed (exit $rc) — $log"; tail -15 "$log" | sed 's/^/    /'; exit 2 ;;
      esac
      [ -f "$out" ] && files="$files $out"
    done
    # shellcheck disable=SC2086
    block="$(summarize "$label" "$warm" "$steady" $files)" || exit 2
    printf '%s\n' "$block" | grep -v '^ROW|'
    row="$(printf '%s\n' "$block" | sed -n 's/^ROW|//p')"
    case "$row" in *"|crossed") worst=1 ;; esac   # the summary is the record, whatever k6's exit code said
    if [ -f "$PD/$mod.md" ] && [ -n "$row" ]; then
      printf '| %s | %s | %s | %s | %s |\n' "$(date '+%Y-%m-%d %H:%M')" "$label" "$scen" "$(git rev-parse --short HEAD 2>/dev/null)$(git diff --quiet 2>/dev/null || echo '+')" \
        "$(printf '%s' "$row" | sed 's/|/ | /g')" >> "$PD/$mod.md"
      echo "recorded in $PD/$mod.md"
    fi
    exit $worst ;;
  summary)
    [ $# -ge 1 ] || { echo "usage: summary <summary.json>..."; exit 2; }
    if grep -q '"kind": *"io"' "$1" 2>/dev/null; then
      summarize_io "1.8" "0" "20" "$@" | grep -v '^ROW|'
    else
      summarize "summary" "?" "${STEADY:-30s}" "$@" | grep -v '^ROW|'
    fi ;;
  *) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; [ -n "$sub" ] && exit 2; exit 0 ;;
esac
