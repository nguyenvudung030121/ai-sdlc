# Counters shared by the gate (G4/G5) and `sdlc baseline` — one definition, so a baseline is measured exactly as the gate judges it.
strip_ansi() { LC_ALL=C sed -e $'s/\x1b\\[[0-9;]*[A-Za-z]//g'; }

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
  esac
  printf '%s %s' "${f:-0}" "${ps:--}"
}
