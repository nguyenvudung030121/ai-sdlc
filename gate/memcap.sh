#!/usr/bin/env bash
# OS-level physical memory containment — wraps a command in a hard RAM ceiling without using ulimit -m (Linux no-op) or ulimit -v (breaks PyArrow/Polars mmap).
#   memcap.sh check
#   memcap.sh <MB> [--timeout <secs>] [--strict] -- <command...>
# Backends:
#   Linux (cgroup v2): systemd-run --user --scope --quiet --collect -p MemoryHigh=... -p MemoryMax=... -p MemorySwapMax=0 -p OOMPolicy=kill
#   Windows (Win32):   tools/run_capped_win.py (Win32 Job Objects JOB_OBJECT_LIMIT_JOB_MEMORY + IOCP watchdog, exit 137 on OOM)
#   macOS / fallback:  advisory only (exports SDLC_MEMCAP_MB; use pytest-memray on macOS; --strict exits 3 when no OS hard cap is available)
# Exit: child exit code (137 on OS OOM kill, 124 on timeout) · 2 usage · 3 strict mode with no OS hard cap
# Bash 3.2 compatible.
set -uo pipefail
CORE="$(cd "$(dirname "$0")/.." && pwd)"

find_py() {
  local p pp
  for p in "${SDLC_PYTHON:-}" python3 python; do
    [ -n "$p" ] || continue
    pp="$(command -v "$p" 2>/dev/null || true)"
    [ -n "$pp" ] || continue
    case "$pp" in *WindowsApps*) continue ;; esac
    printf '%s' "$pp"; return 0
  done
  printf 'python3'
}

detect_backend() { # → linux-cgroup-v2 | windows-job-object | advisory
  if [ -n "${SDLC_MEMCAP_BACKEND:-}" ]; then printf '%s' "$SDLC_MEMCAP_BACKEND"; return 0; fi
  local os; os="$(uname -s 2>/dev/null || echo unknown)"
  case "$os" in
    MINGW*|MSYS*|CYGWIN*) printf 'windows-job-object'; return 0 ;;
    Linux)
      if command -v systemd-run >/dev/null 2>&1 && systemd-run --user --scope --quiet --collect true >/dev/null 2>&1; then
        printf 'linux-cgroup-v2'; return 0
      fi ;;
  esac
  printf 'advisory'
}

wsl2_oom_note() { # warns on WSL2 if user init.scope has OOMPolicy=stop (leaves stopped processes instead of killing the cgroup)
  local pv="${SDLC_PROC_VERSION_FILE:-/proc/version}" pol
  [ -r "$pv" ] && grep -qi 'microsoft' "$pv" 2>/dev/null || return 0
  if [ -n "${SDLC_WSL_OOM_POLICY:-}" ]; then pol="$SDLC_WSL_OOM_POLICY"
  elif command -v systemctl >/dev/null 2>&1; then pol="$(systemctl --user show init.scope -p OOMPolicy --value 2>/dev/null || true)"
  else pol=""; fi
  if [ "$pol" = "stop" ]; then
    echo "memcap:  WARN WSL2 init.scope has OOMPolicy=stop — configure OOMPolicy=kill in systemd user config so OOM tasks exit 137 cleanly"
  fi
}

cmd_check() {
  local b; b="$(detect_backend)"
  case "$b" in
    linux-cgroup-v2) echo "memcap:  linux-cgroup-v2 (systemd-run --user --scope: MemoryMax + MemorySwapMax=0 + OOMPolicy=kill)" ;;
    windows-job-object) echo "memcap:  windows-job-object (tools/run_capped_win.py: JOB_OBJECT_LIMIT_JOB_MEMORY + IOCP watchdog)" ;;
    *) echo "memcap:  advisory ($(uname -s 2>/dev/null || echo unknown) — no rootless cgroup v2 or Win32 Job Object available; use pytest-memray on macOS or Docker --memory == --memory-swap)" ;;
  esac
  wsl2_oom_note
}

case "${1:-}" in
  check) cmd_check; exit 0 ;;
  ""|-h|--help|help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac

MB="${1#-}"; MB="${1%M}"; MB="${MB%m}"; shift || true
case "$MB" in ""|*[!0-9]*|0) echo "usage: memcap.sh <MB> [--timeout <secs>] [--strict] -- <command...>" >&2; exit 2 ;; esac
TIMEOUT=0; STRICT=0
while [ $# -gt 0 ]; do
  case "$1" in
    --timeout) TIMEOUT="${2:-0}"; shift 2 ;;
    --strict) STRICT=1; shift ;;
    --) shift; break ;;
    *) break ;;
  esac
done
[ $# -gt 0 ] || { echo "usage: memcap.sh <MB> [--timeout <secs>] [--strict] -- <command...>" >&2; exit 2; }

BACKEND="$(detect_backend)"
HIGH=$(( MB * 85 / 100 ))
[ "$HIGH" -lt 1 ] && HIGH="$MB"
export SDLC_MEMCAP_MB="$MB"

case "$BACKEND" in
  linux-cgroup-v2)
    if [ "$TIMEOUT" -gt 0 ] && command -v timeout >/dev/null 2>&1; then
      exec systemd-run --user --scope --quiet --collect \
        -p "MemoryHigh=${HIGH}M" -p "MemoryMax=${MB}M" -p "MemorySwapMax=0" -p "OOMPolicy=kill" \
        -- timeout -k 10s "${TIMEOUT}s" "$@"
    else
      exec systemd-run --user --scope --quiet --collect \
        -p "MemoryHigh=${HIGH}M" -p "MemoryMax=${MB}M" -p "MemorySwapMax=0" -p "OOMPolicy=kill" \
        -- "$@"
    fi ;;
  windows-job-object)
    PY="$(find_py)"
    if [ "$TIMEOUT" -gt 0 ]; then
      exec "$PY" "$CORE/tools/run_capped_win.py" --mem-mb "$MB" --timeout "$TIMEOUT" -- "$@"
    else
      exec "$PY" "$CORE/tools/run_capped_win.py" --mem-mb "$MB" -- "$@"
    fi ;;
  *)
    if [ "$STRICT" = 1 ]; then
      echo "[sdlc-memcap] strict mode refused: no OS hard memory cap available (backend=$BACKEND)" >&2
      exit 3
    fi
    echo "[sdlc-memcap] advisory only (${MB} MB, backend=$BACKEND) — running without OS hard memory kill" >&2
    exec "$@" ;;
esac
