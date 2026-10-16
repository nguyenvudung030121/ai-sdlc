#!/usr/bin/env bash
# Performance measurement on demand — the /ai-sdlc:perf skill drives it. Never part of the gate: nothing here blocks a change.
#   perf.sh detect [path|app]                            app, dir, stack(s) and base URL of the code at <path>
#   perf.sh check  [app]                                 k6 present, base URL allowed and answering
#   perf.sh new    <module> <http|browser> <scenario> [app]   ai-sdlc/perf/<module>.md + a k6 scenario from the templates (never overwrites)
#   perf.sh run    <module> <scenario> [--label L] [--repeat N] [--warmup 10s] [--steady 30s] [--app id]
#                                                        k6 N times (default 3), each summary saved, medians printed and appended to <module>.md
#   perf.sh summary <summary.json>...                    medians of k6 summary exports, as a compact block
# Config (ai-sdlc/sdlc.config.sh): SDLC_PERF_HOSTS (hosts k6 may target; default "localhost 127.0.0.1 ::1") ·
#   APP_<id>_PERF_URL (default: the first of APP_<id>_E2E_URLS) · SDLC_PERF_NOTE (how to start the app for measuring).
# Exit: 0 ok · 1 k6 thresholds crossed · 2 usage, config or k6 error · 3 not ready (k6 missing, host not allowed, app not answering)
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not inside a git repo"; exit 2; }
cd "$ROOT" || exit 2
CORE="$(cd "$(dirname "$0")/.." && pwd)"
PD="ai-sdlc/perf"
HOSTS="${SDLC_PERF_HOSTS:-localhost 127.0.0.1 ::1}"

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

stacks_of() { # <dir> → backend web mobile-flutter mobile-android mobile-ios (any that apply)
  local d="$1" s=""
  [ -f "$d/pubspec.yaml" ] && s="$s mobile-flutter"
  { [ -f "$d/gradlew" ] || ls "$d"/*/src/main/AndroidManifest.xml >/dev/null 2>&1; } && s="$s mobile-android"
  { ls -d "$d"/*.xcodeproj >/dev/null 2>&1 || [ -f "$d/Package.swift" ]; } && s="$s mobile-ios"
  if [ -f "$d/package.json" ]; then
    s="$s $(python3 - "$d/package.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1])); d = {**p.get("dependencies", {}), **p.get("devDependencies", {})}
out = []
if any(k in d for k in ("@nestjs/core", "express", "fastify", "koa", "hono", "@hapi/hapi", "@prisma/client")): out.append("backend")
if any(k in d for k in ("next", "react", "vue", "@angular/core", "svelte", "vite", "nuxt")): out.append("web")
print(" ".join(out) or "backend")   # plain Node (no web framework) is a server or a library: the backend reference applies
PY
)"
  fi
  printf '%s' "$s" | tr -s ' ' '\n' | grep -v '^$' | sort -u | tr '\n' ' ' | sed 's/ $//'
}

checklists_of() { # <dir> → the review checklists with perf lines for this app (names for: sdlc checklist <name>)
  local d="$1" c=""
  [ -f "$d/pubspec.yaml" ] && c="$c mobile-flutter"
  { [ -f "$d/gradlew" ] || ls "$d"/*/src/main/AndroidManifest.xml >/dev/null 2>&1; } && c="$c mobile-android"
  { ls -d "$d"/*.xcodeproj >/dev/null 2>&1 || [ -f "$d/Package.swift" ]; } && c="$c mobile-ios"
  [ -f "$d/package.json" ] && c="$c $(python3 - "$d/package.json" <<'PY2'
import json, sys
p = json.load(open(sys.argv[1])); d = {**p.get("dependencies", {}), **p.get("devDependencies", {})}
out = (["backend-nestjs"] if "@nestjs/core" in d else []) + (["db-prisma"] if "@prisma/client" in d or "prisma" in d else []) \
    + (["web-react-next"] if "react" in d or "next" in d else [])
print(" ".join(out))
PY2
)"
  printf '%s' "$c" | tr -s ' ' '\n' | grep -v '^$' | tr '\n' ' ' | sed 's/ $//'
}

check() { # <app> → 0 ready, 3 not ready (reasons printed)
  local app="$1" u rc=0 code
  if command -v k6 >/dev/null 2>&1; then echo "k6:    $(k6 version 2>/dev/null | head -1)"
  else echo "NOT READY: k6 not found — the user installs it (https://grafana.com/docs/k6/latest/set-up/install-k6/: brew install k6 · choco install k6 · the k6 apt/rpm repo); the agent does not"; rc=3; fi
  u="$(url_of "$app")"
  if [ -z "$u" ]; then echo "NOT READY: no base URL for app '$app' — set APP_${app}_PERF_URL in ai-sdlc/sdlc.config.sh"; return 3; fi
  if ! allowed "$u"; then echo "NOT READY: $(host_of "$u") is not in SDLC_PERF_HOSTS ($HOSTS) — perf never targets production; add a host only for a dedicated test environment"; return 3; fi
  code="$(curl -s -o /dev/null -m 5 -w '%{http_code}' "$u" 2>/dev/null)"
  if [ -z "$code" ] || [ "$code" = 000 ]; then echo "NOT READY: no response from $u — start the app as built for production (not dev mode)${SDLC_PERF_NOTE:+ · $SDLC_PERF_NOTE}"; rc=3
  else echo "app:   $u answers ($code)"; fi
  return $rc
}

summarize() { # <label> <warmup> <steady> <json>... → compact block on stdout; "ROW|…" line last (for the module table)
  python3 - "$@" <<'PY'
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

sub="${1:-}"; shift || true
case "$sub" in
  detect)
    t="${1:-.}"; app="$(app_of "$t")"; [ -n "$app" ] || { echo "no app in SDLC_APPS"; exit 2; }
    d="$(adir "$app")"
    echo "app=$app dir=$d stacks=$(stacks_of "$d") url=$(url_of "$app") checklists=$(checklists_of "$d")" ;;
  check)
    app="$(app_of "${1:-.}")"; check "$app"; exit $? ;;
  new)
    mod="${1:-}"; kind="${2:-}"; scen="${3:-}"; app="$(app_of "${4:-.}")"
    case "$mod$scen" in *[!a-z0-9_-]*|"") echo "usage: new <module> <http|browser> <scenario> [app] — names: lowercase letters, digits, - and _"; exit 2 ;; esac
    case "$kind" in http|browser) ;; *) echo "kind must be http or browser (mobile on-device numbers come from the platform tools: see the mobile reference)"; exit 2 ;; esac
    mkdir -p "$PD/$mod/runs"
    if [ -f "$PD/$mod.md" ]; then echo "keep    $PD/$mod.md"
    else
      sed -e "s|__MODULE__|$mod|g" -e "s|__APP__|$app|g" -e "s|__STACK__|$(stacks_of "$(adir "$app")")|g" -e "s|__DATE__|$(date +%Y-%m-%d)|g" \
          -e "s|__MACHINE__|$(uname -sm) · $(getconf _NPROCESSORS_ONLN 2>/dev/null || echo '?') CPUs|g" "$CORE/templates/perf/module.md" > "$PD/$mod.md"
      echo "created $PD/$mod.md"
    fi
    if [ -f "$PD/$mod/$scen.js" ]; then echo "keep    $PD/$mod/$scen.js"
    else sed -e "s|__MODULE__|$mod|g" -e "s|__SCENARIO__|$scen|g" "$CORE/templates/perf/$kind.js" > "$PD/$mod/$scen.js"; echo "created $PD/$mod/$scen.js ($kind)"; fi ;;
  run)
    mod="${1:-}"; scen="${2:-}"; shift 2 2>/dev/null || { echo "usage: run <module> <scenario> [--label L] [--repeat N] [--warmup 10s] [--steady 30s] [--app id]"; exit 2; }
    label="run"; rep=3; warm="10s"; steady="30s"; app=""
    while [ $# -gt 0 ]; do case "$1" in
      --label) label="$2"; shift 2 ;; --repeat) rep="$2"; shift 2 ;; --warmup) warm="$2"; shift 2 ;; --steady) steady="$2"; shift 2 ;; --app) app="$2"; shift 2 ;;
      *) echo "unknown option $1"; exit 2 ;; esac; done
    script="$PD/$mod/$scen.js"; [ -f "$script" ] || { echo "no scenario $script — create it: sdlc perf new $mod <http|browser> $scen"; exit 2; }
    [ -n "$app" ] || app="$(sed -n 's/^app: *//p' "$PD/$mod.md" 2>/dev/null | head -1)"; [ -n "$app" ] || app="$(first_app)"
    check "$app" >/dev/null || { check "$app"; exit 3; }
    for h in $(grep -vE '^[[:space:]]*(//|\*)' "$script" | grep -oE "https?://[^/\"'\` \$]+" | sed -E 's#^https?://##; s#:.*$##' | sort -u); do   # comments may cite docs
      case " $HOSTS " in *" $h "*) ;; *) echo "REFUSED: $script names host $h, which is not in SDLC_PERF_HOSTS — use \${__ENV.BASE_URL}; perf never targets production"; exit 3 ;; esac
    done
    url="$(url_of "$app")"; ts="$(date +%Y%m%d-%H%M%S)"; files=""; worst=0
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
    summarize "summary" "?" "${STEADY:-30s}" "$@" | grep -v '^ROW|' ;;
  *) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; [ -n "$sub" ] && exit 2; exit 0 ;;
esac
