#!/usr/bin/env bash
# PreToolUse(Bash): deny destructive, gate-bypassing or secret-leaking commands.
. "$(dirname "$0")/lib.sh"
hook_off BASH && exit 0
c="$(jget tool_input.command)"; [ -z "$c" ] && exit 0
m()  { printf '%s' "$c" | grep -qE -- "$1"; }
mi() { printf '%s' "$c" | grep -qiE -- "$1"; }
S='[[:space:]]'; E='([[:space:]]|$)'

# Which repo does this command actually run in?
tdir="$(printf '%s' "$c" | sed -nE 's/^[[:space:]]*cd[[:space:]]+("([^"]+)"|\x27([^\x27]+)\x27|([^[:space:];&|]+))[[:space:]]*(&&|;).*/\2\3\4/p' | head -1)"
[ -z "$tdir" ] && tdir="$(printf '%s' "$c" | grep -oE 'git[[:space:]]+-C[[:space:]]+[^[:space:]]+' | head -1 | awk '{print $3}')"
if [ -n "$tdir" ]; then
  case "$tdir" in "~"*) tdir="$HOME${tdir#\~}" ;; /*) ;; *) tdir="$CWD/$tdir" ;; esac
  [ -d "$tdir" ] && retarget "$(cd "$tdir" && pwd)"
fi

# ── gate bypass & history rewriting ──────────────────────────────────────────
m "(^|$S)--no-verify$E" && deny "--no-verify bypasses the gate. Fix what the gate reports; only the user may bypass it."
m "git($S+-[Cc]$S+[^[:space:]]+)*$S+commit($S[^;&|]*)?$S-[a-zA-Z]*n[a-zA-Z]*$E" && deny "git commit -n is --no-verify: it bypasses the gate. Fix what the gate reports; only the user may bypass it."
m "SKIP_SDLC_GATE" && deny "SKIP_SDLC_GATE switches the gate's git hooks off — it is the user's emergency switch. Fix what the gate reports."
m "core\.hooksPath" && deny "Changing core.hooksPath switches the gate's git hooks off. Fix what the gate reports; only the user may bypass it."
m "git$S+push($S[^;&|]*)?$S(-f|--force)$E" && deny "Force push is blocked. If the user explicitly asked, use --force-with-lease on your own feature branch."
if [ "$SDLC_ACTIVE" = 1 ]; then
  for b in ${SDLC_PROTECTED_BRANCHES:-main master}; do
    m "git$S+push$S[^;&|]*[[:space:]:+]$b$E" && deny "Pushing to protected branch '$b' is blocked — changes reach '$b' through a PR."
  done
fi
if [ "$SDLC_ACTIVE" = 1 ] && [ -n "$BRANCH" ] && is_protected "$BRANCH"; then
  m "git$S+push($E|$S)" && ! m "${SDLC_BRANCH_PREFIX:-feat/}" && deny "You are on protected branch '$BRANCH'; pushing it is blocked. Work on ${SDLC_BRANCH_PREFIX:-feat/}<slug>."
  m "git$S+(merge|rebase|cherry-pick)$S" && deny "Merging/rebasing into protected branch '$BRANCH' is a PR step, not a local one."
fi
m "git$S+reset$S+[^;&|]*--hard" && deny "git reset --hard discards work. Ask the user to run it if intended."
m "git$S+(checkout|restore)$S+(--[a-z-]+$S+)*(--$S+)?\.$E" && deny "This discards all uncommitted changes. Ask the user to run it if intended."
m "git$S+clean$S+-[a-zA-Z]*f" && deny "git clean -f deletes untracked files. Ask the user to run it if intended."
m "git$S+stash$S+(drop|clear)" && deny "Dropping stashes loses work. Ask the user."

# ── steps reserved for the user (confirm, waive, reset) or for the gatekeeper (review verdict) ─
m "(sdlc|sdlc-gate)[^;&|]*--reset-baseline" && deny "Only the user can accept existing debt by resetting the baseline. Say which gate is red, that it is identical on the base branch, and let the user run the command."
if m "sdlc[^;&|]*[[:space:]]review[[:space:]]+mark"; then   # agent_type is set by Claude Code when the call comes from a subagent
  case "$(jget agent_type)" in gatekeeper|*:gatekeeper) ;; *) deny "Only the gatekeeper agent records a review verdict. Spawn ai-sdlc:gatekeeper; it marks the review it did." ;; esac
fi
m "sdlc[^;&|]*[[:space:]]testdb[[:space:]]+refresh" && deny "Only the user wipes the test database. Say why it needs a refresh; they run: ! bash ai-sdlc/bin/sdlc testdb refresh <app>"
m "sdlc[^;&|]*[[:space:]]e2e[[:space:]]+waive" && deny "Only the user can waive e2e. Report what is blocking it (NEEDS_HUMAN) instead."
m "sdlc[^;&|]*[[:space:]](rules|specs)[[:space:]]+confirm" && deny "Only the user confirms rule/spec files. Tell them to run it themselves (in Claude Code: ! bash ai-sdlc/bin/sdlc <rules|specs> confirm <name|all>)."
m "sed[^;&|]*status:[[:space:]]*confirmed" && m "ai-sdlc/(rules|specs)" && deny "Do not edit status by shell; only the user confirms rule/spec files."

# ── load tests never target production: k6 only against SDLC_PERF_HOSTS (sdlc perf run checks the same) ──
if m "(^|[;&|(]$S*|$S)k6$S+(run|cloud)$S"; then
  m "(^|[;&|(]$S*|$S)k6$S+cloud$S" && deny "k6 cloud generates load from the internet. Ask the user; local measurements go through: bash ai-sdlc/bin/sdlc perf run <module> <scenario>."
  ph_="${SDLC_PERF_HOSTS:-localhost 127.0.0.1 ::1}"
  for h_ in $(printf '%s' "$c" | grep -oE "https?://[^/\"' \`$]+" | sed -E 's#^https?://##; s#^\[([^]]+)\].*#\1#; s#:.*$##' | sort -u); do
    case " $ph_ " in *" $h_ "*) ;; *) deny "k6 against $h_: not in SDLC_PERF_HOSTS ($ph_) — load tests never target production. Use: bash ai-sdlc/bin/sdlc perf run <module> <scenario>." ;; esac
  done
fi

# ── filesystem / database destruction ────────────────────────────────────────
m "rm$S+(-[a-zA-Z]*[rR][a-zA-Z]*$S+)*(-[a-zA-Z]*$S+)*(/|/\*|~/?|\\\$HOME/?|\./?|\.\./?|\*|\.git/?)$E" && deny "Refusing a recursive delete of a root/home/repo-level path."
mi "prisma$S+migrate$S+reset" && deny "prisma migrate reset wipes the database. Ask the user."
mi "prisma$S+db$S+push[^;&|]*(--force-reset|--accept-data-loss)" && deny "This prisma db push can drop data. Ask the user."
mi "(drop$S+(table|database|schema)|truncate$S+(table$S+)?[a-z_\"]+)" && deny "Destructive SQL (DROP/TRUNCATE) needs explicit user approval."

# ── secrets (.env*) and workflow state (ai-sdlc/.state, baseline) in shell commands ──
# Best effort on the command text: each simple command is judged by its name. A segment naming a secret file may only
# list/test it; one naming workflow state may only read it. Interpreters, copies and redirects into either are denied.
SEGS="$(printf '%s\n' "$c" | sed -E 's/[0-9]*>&[0-9-]+//g; s/&?[0-9]*>[[:space:]]*\/dev\/null//g' | awk '{ gsub(/\$\(|`|\|\||&&|[;|&]/, "\n"); print }')"
BLN="$(basename "${SDLC_BASELINE_FILE:-ai-sdlc/baseline.env}")"
here() { case "$1" in "~"*) printf '%s' "$HOME${1#\~}" ;; /*) printf '%s' "$1" ;; *) printf '%s' "${tdir:-$CWD}/$1" ;; esac; }
is_secret() { # <word> → 0 when it names an env/secret file (examples and templates are fine; <name>.env only if it exists — not process.env)
  local w="${1%.}"
  case "${w##*/}" in .env.example|.env.sample|.env.template|.env.defaults|baseline.env) return 1 ;; esac
  case "$w" in ai-sdlc/*|*/ai-sdlc/*) return 1 ;; esac
  case "${w##*/}" in .env|.env.*) return 0 ;; *.env) [ -f "$(here "$w")" ] ;; *) return 1 ;; esac
}
is_state() { # <word> → 0 when it names state that only the sdlc tools write
  [ "$SDLC_ACTIVE" = 1 ] || return 1
  case "$1" in *ai-sdlc/.state|*ai-sdlc/.state/*|"$BLN"|*/"$BLN") return 0 ;; esac
  case "$1" in .state|.state/*|./.state|./.state/*) case "${tdir:-$CWD}" in */ai-sdlc) return 0 ;; esac ;; esac
  return 1
}
head2() { # <segment> → "name arg1", without leading ( { ! and VAR=value prefixes
  local s re='^[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+(.*)$'
  s="$(printf '%s' "$1" | sed -E 's/^[[:space:](){!]+//')"
  while [[ $s =~ $re ]]; do s="${BASH_REMATCH[1]}"; done
  printf '%s' "$s" | awk '{print $1, $2}'
}
while IFS= read -r seg; do
  case "$seg" in *.env*|*.state*|*"$BLN"*) ;; *) continue ;; esac
  sec=""; st=""; tgt=""
  for w in $(printf '%s\n' "$seg" | LC_ALL=C tr -c 'A-Za-z0-9_./~@+-' '\n'); do
    [ -z "$sec" ] && is_secret "$w" && sec="$w"
    [ -z "$st" ] && is_state "$w" && st="$w"
  done
  [ -z "$sec$st" ] && continue
  for t in $(printf '%s\n' "$seg" | grep -oE '>>?[[:space:]]*[^[:space:]<>|;&]+' | sed -E "s/^>>?[[:space:]]*//; s/[\"']//g"); do
    { is_secret "$t" || is_state "$t"; } && tgt="$t"
  done
  read -r h1 h2 <<< "$(head2 "$seg")"
  if [ -n "$sec" ]; then
    case "$h1" in ls|stat|test|"["|"[["|file|wc|du) ok_sec=1 ;; git) case "$h2" in check-ignore|ls-files|status|commit) ok_sec=1 ;; *) ok_sec=0 ;; esac ;; *) ok_sec=0 ;; esac
    { [ "$ok_sec" = 0 ] || [ -n "$tgt" ] || m "(^|$S|[|;&])xargs$E"; } \
      && deny "'$sec' holds secrets: reading, copying or writing it by shell would put them into the transcript. Use the variable names only, or ask the user."
  fi
  if [ -n "$st" ]; then
    case "$h1" in cat|ls|head|tail|wc|stat|file|grep|rg|diff|less|more|test|"["|"[[") ok_st=1 ;; *) ok_st=0 ;; esac
    { [ "$ok_st" = 0 ] || [ -n "$tgt" ]; } \
      && deny "'$st' is workflow state that only the sdlc tools write (gate, review, e2e, rules). Run the sdlc command; baselines move only with  gate --update-baseline  (tightens) or the user's  --reset-baseline ."
  fi
done <<< "$SEGS"

# ── shell writes into project files follow the Edit/Write path rules (protected branch, rules read first, immutable files) ──
# Targets: redirects, tee, touch, cp/mv/install destinations, sed/perl -i files. Heredoc bodies and quoted text are not commands.
cw_="$(printf '%s' "$c" | sed -E 's/[0-9]*>&[0-9-]+//g; s/&?[0-9]*>[[:space:]]*\/dev\/null//g')"
if [ "$SDLC_ACTIVE" = 1 ] && printf '%s' "$cw_" | grep -qE ">|(^|[;&|(]|$S)(tee|touch|cp|mv|install|sed|perl)$S"; then
  m "git$S+(checkout$S+-[bB]|switch$S+-[cC])$S" && EDIT_SKIP_BRANCH=1
  m "sdlc[^;&|]*[[:space:]]rules($S|$)" && EDIT_SKIP_RULES=1
  args_after() { printf '%s\n' "$1" | tr -s '[:space:]' '\n' | awk -v w="$2" 'f && !/^-/ && $0 != "" {print} $0 == w {f=1}'; }
  WSEGS="$(printf '%s\n' "$cw_" | awk -v q="'" '
      d != "" { t = $0; gsub(/^[ \t]+|[ \t]+$/, "", t); if (t == d) d = ""; next }
      { print; if (match($0, "<<-?[ \t]*[\"" q "]?[A-Za-z_][A-Za-z0-9_]*")) { d = substr($0, RSTART, RLENGTH); sub("^<<-?[ \t]*[\"" q "]?", "", d) } }' \
    | sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g" | awk '{ gsub(/\$\(|`|\|\||&&|[;|&]/, "\n"); print }')"
  while IFS= read -r seg; do
    [ -z "${seg//[[:space:]]/}" ] && continue
    read -r h1 _ <<< "$(head2 "$seg")"
    tg="$(printf '%s\n' "$seg" | grep -oE '>>?[[:space:]]*[^[:space:]<>|;&()]+' | sed -E 's/^>>?[[:space:]]*//')"
    case "$h1" in
      tee|touch) tg="$tg
$(args_after "$seg" "$h1")" ;;
      cp|mv|install) tg="$tg
$(printf '%s\n' "$seg" | tr -s '[:space:]' '\n' | grep -v '^$' | tail -1)" ;;
      sed|perl) printf '%s' "$seg" | grep -qE "(^|$S)-[a-zA-Z]*i" && tg="$tg
$(printf '%s\n' "$seg" | tr -s '[:space:]' '\n' | grep -v '^$' | tail -1)" ;;
    esac
    while IFS= read -r t; do
      printf '%s' "$t" | grep -qE '^[A-Za-z0-9_.~/-]*[./][A-Za-z0-9_.~/-]*$' || continue   # a file path, not `]` or an arithmetic operand
      case "$t" in .|..|./|../) continue ;; "~"*) t="$HOME${t#\~}" ;; esac
      case "$t" in /*) ;; *) t="${tdir:-$CWD}/$t" ;; esac
      case "$t" in "$ROOT"/*) edit_path_checks "${t#"$ROOT"/}" ;; esac
    done <<< "$tg"
  done <<< "$WSEGS"
fi

# ── dependencies: adding a package needs the user's OK (asks, does not forbid) ──
if ! hook_off DEPS; then
  cd_="$(printf '%s' "$c" | sed -E 's/[0-9]*>&[0-9-]+//g; s/&?[0-9]*>>?[[:space:]]*[^[:space:];&|]+//g')"   # redirections are not package names
  md() { printf '%s' "$cd_" | grep -qE -- "$1"; }
  if md "(^|[;&|(]$S*|$S)(npm|pnpm|bun)$S+(i|install|add)$S+(-[^[:space:]]+$S+)*[@A-Za-z0-9_.]" \
     || md "(^|[;&|(]$S*|$S)yarn$S+add$S" \
     || md "(^|[;&|(]$S*|$S)(pip3?|python3? -m pip)$S+install$S+(-[^[:space:]]+$S+)*[A-Za-z0-9_.]" \
     || md "(flutter|dart)$S+pub$S+add$S" || md "go$S+get$S+[a-z]"; then
    md "(pip3?|python3? -m pip)$S+install$S+(-[^[:space:]]+$S+)*-r$S" || md "(npm|pnpm|bun)$S+(i|install)$S+(-[^[:space:]]+$S*)*($|[;&|])" \
      || ask_dep "Adding a dependency needs the user's OK. Say which package, why, and what already in the repo does not cover it (search the repo first)."
  fi
fi

# ── project-specific denies: lines "dir|regex|reason" (dir '*' = anywhere; regex may contain '|') ───
if [ "$SDLC_ACTIVE" = 1 ] && [ -n "${SDLC_DENY_BASH:-}" ]; then
  REL_CWD="${CWD#"$ROOT"}"; REL_CWD="${REL_CWD#/}"
  while IFS= read -r line; do
    case "$line" in *"|"*"|"*) ;; *) continue ;; esac
    dir="${line%%|*}"; rest="${line#*|}"; reason="${rest##*|}"; re="${rest%|*}"
    dir="$(printf '%s' "$dir" | tr -d '[:space:]')"; [ -z "$dir" ] && continue
    case "$dir" in \#*) continue ;; esac
    in_dir=0
    if [ "$dir" = "*" ]; then in_dir=1
    elif m "cd$S+(\./)?$dir([/[:space:];&]|$)"; then in_dir=1
    else case "$REL_CWD" in "$dir"|"$dir"/*) in_dir=1 ;; esac; fi
    [ "$in_dir" = 1 ] && m "$re" && deny "$reason"
  done <<< "$SDLC_DENY_BASH"
fi
exit 0
