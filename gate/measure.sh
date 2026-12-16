# Counters and cross-OS helpers shared by the gate (G3/G4/G5/G12) and `sdlc baseline` — one definition, so a baseline is measured exactly as the gate judges it.
strip_ansi() { LC_ALL=C sed -e $'s/\x1b\\[[0-9;]*[A-Za-z]//g'; }

# Force deterministic single-line diagnostic output for Ruff and ty whenever the gate or baseline invokes them.
export RUFF_OUTPUT_FORMAT=concise
export TY_OUTPUT_FORMAT=concise

sdlc_python() { # → usable Python 3 binary (skips Windows Microsoft Store WindowsApps redirect stubs)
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
PY_BIN="${PY_BIN:-$(sdlc_python)}"

sdlc_sha1() { # stdin → lowercase hex SHA-1 digest (macOS shasum, minimal Linux sha1sum, Windows Python fallback)
  if command -v shasum >/dev/null 2>&1; then shasum | awk '{print $1}'
  elif command -v sha1sum >/dev/null 2>&1; then sha1sum | awk '{print $1}'
  else "$PY_BIN" -c 'import hashlib,sys; print(hashlib.sha1(sys.stdin.buffer.read()).hexdigest())'; fi
}

type_err_count() { # <err_re> <log> <exit code> → type errors: lines matching err_re, else 0/1 from the exit code
  if [ -n "$1" ]; then strip_ansi < "$2" | grep -cE "$1" || true
  else [ "$3" = 0 ] && echo 0 || echo 1; fi
}

parse_tests() { # <parser> <log> → "failed passed" (passed may be -)
  local p="$1" log="$2" f="" ps=""
  case "$p" in
    jest)
      f="$(strip_ansi < "$log" | grep -E '^Test Suites:' | grep -oE '[0-9]+ failed' | grep -oE '[0-9]+' | head -1)"
      ps="$(strip_ansi < "$log" | grep -E '^Tests:' | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | head -1)" ;;
    vitest)
      f="$(strip_ansi < "$log" | grep -E 'Test Files' | grep -oE '[0-9]+ failed' | grep -oE '[0-9]+' | tail -1)"
      ps="$(strip_ansi < "$log" | grep -E '^ *Tests ' | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | tail -1)" ;;
    flutter)
      local last; last="$(strip_ansi < "$log" | grep -oE '\+[0-9]+( ~[0-9]+)?( -[0-9]+)?:' | tail -1)"
      ps="$(printf '%s' "$last" | grep -oE '^\+[0-9]+' | tr -d '+')"
      f="$(printf '%s' "$last" | grep -oE ' -[0-9]+' | tr -d ' -')" ;;
    pytest)
      local sum nf ne nsf
      sum="$(strip_ansi < "$log" | grep -E '([0-9]+ (failed|passed|errors?|skipped|xfailed|xpassed|deselected|warnings?|subtests (passed|failed|skipped))|no tests ran).* in [0-9]+\.[0-9]+s' | tail -1)"
      if [ -n "$sum" ]; then
        nf="$(printf '%s\n' "$sum" | grep -oE '(^|[[:space:],=])[0-9]+ failed' | grep -oE '[0-9]+' | awk '{s+=$1} END{print s+0}')"
        ne="$(printf '%s\n' "$sum" | grep -oE '(^|[[:space:],=])[0-9]+ errors?' | grep -oE '[0-9]+' | awk '{s+=$1} END{print s+0}')"
        nsf="$(printf '%s\n' "$sum" | grep -oE '[0-9]+ subtests failed' | grep -oE '[0-9]+' | awk '{s+=$1} END{print s+0}')"
        f="$(( ${nf:-0} + ${ne:-0} + ${nsf:-0} ))"
        ps="$(printf '%s\n' "$sum" | grep -oE '(^|[[:space:],=])[0-9]+ passed' | grep -oE '[0-9]+' | head -1)"
        [ -z "$ps" ] && ps="0"
      fi ;;
  esac
  printf '%s %s' "${f:-0}" "${ps:--}"
}
