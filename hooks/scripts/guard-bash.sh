#!/usr/bin/env bash
# PreToolUse(Bash|PowerShell): deny gate-bypassing, secret-leaking or irreversible commands; ask the user (permission prompt) for decisions that are theirs to make.
. "$(dirname "$0")/lib.sh"
[ "$FOREIGN_WORKSPACE" = 1 ] && allow
hook_off BASH && allow
c="$(jget tool_input.command)"; [ -z "$c" ] && c="$(jget tool_input.script)"; [ -z "$c" ] && c="$(jget toolCall.args.CommandLine)"; [ -z "$c" ] && allow
S='[[:space:]]'; E='([[:space:]]|$)'

strip_heredocs() { # stdin → the command line without its heredoc bodies (one heredoc per line)
  awk -v q="'" '
    d != "" { t = $0; gsub(/^[ \t]+|[ \t]+$/, "", t); if (t == d) d = ""; next }
    { print; if (match($0, "<<-?[ \t]*[\"" q "]?[A-Za-z_][A-Za-z0-9_]*")) { d = substr($0, RSTART, RLENGTH); sub("^<<-?[ \t]*[\"" q "]?", "", d) } }'
}
split_cmds() { # stdin → one simple command per line: split at ; | & && || $( and ` outside quotes ("a|b" in a grep pattern is text;
  # $( and ` start a command inside "…" too). A newline always ends one and closes an open quote, so an unbalanced quote cannot hide what follows.
  awk -v q="'" '{
    seg = ""; inq = ""; n = length($0)
    for (i = 1; i <= n; i++) {
      ch = substr($0, i, 1); two = substr($0, i, 2)
      if (inq == q) { seg = seg ch; if (ch == q) inq = ""; continue }
      if (ch == "\\") { seg = seg two; i++; continue }
      if (two == "$(" || ch == "`") { print seg; seg = ""; if (two == "$(") i++; continue }
      if (inq == "\"") { seg = seg ch; if (ch == "\"") inq = ""; continue }
      if (ch == q || ch == "\"") { inq = ch; seg = seg ch; continue }
      if (two == "&&" || two == "||") { print seg; seg = ""; i++; continue }
      if (ch == ";" || ch == "|" || ch == "&") { print seg; seg = ""; continue }
      seg = seg ch
    }
    print seg
  }'
}
# What the rules read: a heredoc body is text for its command (a commit message, a PR body, a file's content) unless something that runs code
# reads it (python3 - <<EOF, cat <<EOF | sh) — then it stays, as before. Quoted words (a PR title saying "bash") do not count as such a reader.
INTERP_RE='(^|[^A-Za-z0-9_.-])(python[0-9.]*|node|nodejs|bash|sh|zsh|dash|ksh|fish|pwsh|powershell|ruby|perl|php|deno|bun|osascript|awk|gawk|mawk|psql|mysql|sqlite3|ssh|source|eval|exec|xargs)([^A-Za-z0-9_.-]|$)'
SCAN="$c"
CP_="$(printf '%s\n' "$c" | strip_heredocs)"
[ "$CP_" != "$c" ] && ! printf '%s\n' "$CP_" | sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g" | grep -qE "$INTERP_RE" && SCAN="$CP_"
m()  { printf '%s' "$SCAN" | grep -qE -- "$1"; }
mi() { printf '%s' "$SCAN" | grep -qiE -- "$1"; }

# Which repo does this command actually run in?
tdir="$(printf '%s' "$c" | sed -nE 's/^[[:space:]]*cd[[:space:]]+("([^"]+)"|\x27([^\x27]+)\x27|([^[:space:];&|]+))[[:space:]]*(&&|;).*/\2\3\4/p' | head -1)"
[ -z "$tdir" ] && tdir="$(printf '%s' "$c" | grep -oE 'git[[:space:]]+-C[[:space:]]+[^[:space:]]+' | head -1 | awk '{print $3}')"
if [ -n "$tdir" ]; then
  case "$tdir" in "~"*) tdir="$HOME${tdir#\~}" ;; /*) ;; *) tdir="$CWD/$tdir" ;; esac
  if [ -d "$tdir" ]; then
    _tdir_abs="$(cd "$tdir" && pwd)"
    retarget "$_tdir_abs"
    [ "$SDLC_ACTIVE" = 0 ] && is_foreign_workspace "$_tdir_abs" && allow
  fi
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
m "git$S+reset$S+[^;&|]*--hard" && want_ask "git reset --hard discards uncommitted work. Approve only if that work can go."
m "git$S+(checkout|restore)$S+(--[a-z-]+$S+)*(--$S+)?\.$E" && want_ask "This discards all uncommitted changes. Approve only if they can go."
m "git$S+clean$S+-[a-zA-Z]*f" && want_ask "git clean -f deletes untracked files. Approve only if they can go."
m "git$S+stash$S+(drop|clear)" && want_ask "Dropping a stash loses that work. Approve only if it can go."

# ── the user's decisions (confirm, waive, accept debt, wipe the test DB): one click in the permission prompt, recorded in ai-sdlc/decisions.log ──
# ── the gatekeeper's verdict stays the gatekeeper's ─
m "(sdlc|sdlc-gate)[^;&|]*--reset-baseline" && want_ask "Accept what the gate measures now (type errors, failing tests) as the new baseline? They stop failing the gate from now on. Recorded in ai-sdlc/decisions.log."
m "(sdlc[^;&|]*[[:space:]]baseline|baseline\.sh)[[:space:]]+init[^;&|]*--accept" && want_ask "Record the type errors / failing tests just measured as this project's starting baseline? They are existing debt in the code (not the environment), and they stop failing the gate. Recorded in ai-sdlc/decisions.log."
m "SDLC_(SELF_REVIEW[A-Z_]*|REVIEW_RISK_RE|REVIEW_PROVENANCE|SECURITY_RE|INFRA_REVIEW|CLOUD_CHECKLISTS)=" && deny "Who reviews a diff and how verdicts are verified is the project's config (ai-sdlc/sdlc.config.sh), not a command's. Run  bash ai-sdlc/bin/sdlc review tier  and follow it."
if m "sdlc[^;&|]*[[:space:]]review[[:space:]]+mark"; then   # agent_type is set by Claude Code when the call comes from a subagent; Gemini/Antigravity subagents pass SDLC_CALLER=gatekeeper
  case "$(jget agent_type)" in
    gatekeeper|*:gatekeeper) ;;
    "") { [ "$HOST" = gemini ] || [ "$HOST" = antigravity ]; } && m "(^|$S)SDLC_CALLER=gatekeeper$S" || deny "Only the gatekeeper agent records a review verdict. Spawn ai-sdlc:gatekeeper; it marks the review it did." ;;
    *) deny "Only the gatekeeper agent records a review verdict. Spawn ai-sdlc:gatekeeper; it marks the review it did." ;;
  esac
fi
m "sdlc[^;&|]*[[:space:]]testdb[[:space:]]+refresh" && want_ask "Wipe the test database and migrate + seed it again? Only the test DB in <app>/.env.e2e (with --int: <app>/.env.int) is touched. Recorded in ai-sdlc/decisions.log."
m "sdlc[^;&|]*[[:space:]]testdb[[:space:]]+reset" && want_ask "Replace the e2e test database with a fresh copy of its template (what create left: migrated and seeded)? Only the test DB in <app>/.env.e2e is touched. With SDLC_TESTDB_RESET=run, e2e does this itself before each run."
m "sdlc[^;&|]*[[:space:]]e2e[[:space:]]+waive" && want_ask "Skip e2e on this branch? G10 then passes as WAIVED with the reason given. Recorded in ai-sdlc/decisions.log."
m "sdlc[^;&|]*[[:space:]]e2e[[:space:]]+known-red" && want_ask "Record the e2e tests that failed again alone in the last run as already red on the base branch? Every branch then gets a WARN for exactly those tests instead of a FAIL, until they pass again; any other failing test still fails. Recorded in ai-sdlc/decisions.log."
m "sdlc[^;&|]*[[:space:]](rules|specs)[[:space:]]+confirm" && want_ask "Mark these rule/spec files confirmed? Confirmed files bind the agents, and the gatekeeper can block on them. Recorded in ai-sdlc/decisions.log."
m "sed[^;&|]*status:[[:space:]]*confirmed" && m "ai-sdlc/(rules|specs)" && deny "Do not edit status by shell: run  bash ai-sdlc/bin/sdlc <rules|specs> confirm <name>  — the user approves it in one click."
m "sdlc[^;&|]*[[:space:]]night[[:space:]]+approve" && want_ask "Approve the night plan as it is now (ai-sdlc/night/plan.md)? Its tasks then run unattended with  sdlc night start, and every choice the plan leaves open is the agent's, logged for the morning. Recorded in ai-sdlc/decisions.log."

# ── a night run (SDLC_NIGHT=1, set by sdlc night): nobody checks what leaves this machine, and the run is the user's to start ──
if [ "${SDLC_NIGHT:-0}" = 1 ]; then
  m "git($S+-[Cc]$S+[^[:space:]]+)*$S+push$E" && deny "Night run: nothing is pushed. Commit on the task branch; the user pushes in the morning."
  m "sdlc[^;&|]*[[:space:]]bb[[:space:]]+(create-pr|merge|comment)" && deny "Night run: no PR, merge or PR comment; the user does that in the morning."
  m "sdlc[^;&|]*[[:space:]]night[[:space:]]+(start|run|approve)" && deny "Night run: starting or approving a night run is the user's call."
fi

# ── load tests never target production: k6 only against SDLC_PERF_HOSTS (sdlc perf run checks the same) ──
if m "(^|[;&|(]$S*|$S)k6$S+(run|cloud)$S"; then
  m "(^|[;&|(]$S*|$S)k6$S+cloud$S" && deny "k6 cloud generates load from the internet. Ask the user; local measurements go through: bash ai-sdlc/bin/sdlc perf run <module> <scenario>."
  ph_="${SDLC_PERF_HOSTS:-localhost 127.0.0.1 ::1}"
  for h_ in $(printf '%s' "$SCAN" | grep -oE "https?://[^/\"' \`$]+" | sed -E 's#^https?://##; s#^\[([^]]+)\].*#\1#; s#:.*$##' | sort -u); do
    case " $ph_ " in *" $h_ "*) ;; *) deny "k6 against $h_: not in SDLC_PERF_HOSTS ($ph_) — load tests never target production. Use: bash ai-sdlc/bin/sdlc perf run <module> <scenario>." ;; esac
  done
fi

# ── filesystem / database destruction ────────────────────────────────────────
m "rm$S+(-[a-zA-Z]*[rR][a-zA-Z]*$S+)*(-[a-zA-Z]*$S+)*(/|/\*|~/?|\\\$HOME/?|\./?|\.\./?|\*|\.git/?)$E" && deny "Refusing a recursive delete of a root/home/repo-level path."
mi "(^|[;&|(]$S*|$S)(remove-item|ri|del|rd|rmdir)$S+[^;&|]*(-recurse|-r($S|$))[^;&|]*$S+([A-Za-z]:[/\\\\]\*?|/|/\*|~[/\\\\]?|\\\$HOME[/\\\\]?|\.[/\\\\]?|\.\.[/\\\\]?|\*|\.git[/\\\\]?)$E" && deny "Refusing a recursive PowerShell delete of a root/home/repo-level path."
mi "(^|[;&|(]$S*|$S)(remove-item|ri|del|rd|rmdir)$S+(-path$S+)?['\"]?([A-Za-z]:[/\\\\]\*?|/|/\*|~[/\\\\]?|\\\$HOME[/\\\\]?|\.[/\\\\]?|\.\.[/\\\\]?|\*|\.git[/\\\\]?)['\"]?$S+[^;&|]*(-recurse|-r($S|$))" && deny "Refusing a recursive PowerShell delete of a root/home/repo-level path."
mi "prisma$S+migrate$S+reset" && want_ask "prisma migrate reset wipes the database it points at. Approve only for a database whose data can go (the test DB has: sdlc testdb refresh)."
mi "prisma$S+db$S+push[^;&|]*(--force-reset|--accept-data-loss)" && want_ask "This prisma db push can drop data. Approve only if that data can go."
mi "(drop$S+(table|database|schema)|truncate$S+(table$S+)?[a-z_\"]+)" && want_ask "Destructive SQL (DROP/TRUNCATE). Approve only if that data can go."

# ── secrets (.env*) and workflow state (ai-sdlc/.state, baseline) in shell commands ──
# Best effort on the command text: each simple command is judged by its name. A segment naming a secret file may only
# list/test it; one naming workflow state may only read it. Interpreters, copies and redirects into either are denied.
SEGS="$(printf '%s\n' "$SCAN" | sed -E 's/[0-9]*>&[0-9-]+//g; s/&?[0-9]*>[[:space:]]*\/dev\/null//g' | split_cmds)"
BLN="$(basename "${SDLC_BASELINE_FILE:-ai-sdlc/baseline.env}")"
here() { case "$1" in "~"*) printf '%s' "$HOME${1#\~}" ;; /*) printf '%s' "$1" ;; *) printf '%s' "${tdir:-$CWD}/$1" ;; esac; }
is_secret() { # <word> → 0 when it names an env/secret file (examples and templates are fine; <name>.env only if it exists — not process.env)
  local w="${1%.}"
  case "${w##*/}" in .env.example|.env.sample|.env.template|.env.defaults|baseline.env) return 1 ;; esac
  case "$w" in ai-sdlc/*|*/ai-sdlc/*) return 1 ;; esac
  case "${w##*/}" in .env|.env.*) return 0 ;; *.env) [ -f "$(here "$w")" ] ;; *) return 1 ;; esac
}
PROJ_NEAR=""
is_state() { # <word> → 0 when it names state that only the sdlc tools write (in a project, or in a folder above several)
  [ -n "$PROJ_NEAR" ] || { PROJ_NEAR="$SDLC_ACTIVE"; [ "$PROJ_NEAR" = 1 ] || [ -z "$(child_projects)" ] || PROJ_NEAR=1; }
  [ "$PROJ_NEAR" = 1 ] || return 1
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
    case "$h1" in
      ls|stat|test|"["|"[["|file|wc|du) ok_sec=1 ;;
      git) case "$h2" in check-ignore|ls-files|status|commit) ok_sec=1 ;; *) ok_sec=0 ;; esac ;;
      echo|printf)
        # Writing an ignore pattern like '.env.sdlc' to .git/info/exclude or .gitignore never reads the secret file
        ok_sec=0
        case "$seg" in *".git/info/exclude"*|*".gitignore"*) [ -z "$tgt" ] && ok_sec=1 ;; esac ;;
      *) ok_sec=0 ;;
    esac
    { [ "$ok_sec" = 0 ] || [ -n "$tgt" ] || m "(^|$S|[|;&])xargs$E"; } \
      && deny "'$sec' holds secrets: reading, copying or writing it by shell would put them into the transcript. Use the variable names only, or ask the user."
  fi
  if [ -n "$st" ]; then
    case "$h1" in cat|ls|head|tail|wc|stat|file|grep|rg|diff|less|more|test|"["|"[[") ok_st=1 ;; *) ok_st=0 ;; esac
    { [ "$ok_st" = 0 ] || [ -n "$tgt" ]; } \
      && deny "'$st' is workflow state that only the sdlc tools write (gate, review, e2e, rules). Run the sdlc command; baselines are written by  baseline init  (first measurement), move only with  gate --update-baseline  (tightens) or the user's  --reset-baseline ."
  fi
done <<< "$SEGS"

# ── shell writes into project files follow the Edit/Write path rules (protected branch, rules read first, immutable files) ──
# Targets: redirects, tee, touch, cp/mv/install destinations, sed/perl -i files. Heredoc bodies and quoted text are not commands.
cw_="$(printf '%s' "$c" | sed -E 's/[0-9]*>&[0-9-]+//g; s/&?[0-9]*>[[:space:]]*\/dev\/null//g')"
# Each target is judged by the project holding it, so a session opened above several repos (or in one of them) cannot write around another's rules.
if printf '%s' "$cw_" | grep -qE ">|(^|[;&|(]|$S)(tee|touch|cp|mv|install|sed|perl)$S"; then
  m "git$S+(checkout$S+-[bB]|switch$S+-[cC])$S" && EDIT_SKIP_BRANCH=1
  m "sdlc[^;&|]*[[:space:]](rules|preflight)($S|$)" && EDIT_SKIP_RULES=1
  args_after() { printf '%s\n' "$1" | tr -s '[:space:]' '\n' | awk -v w="$2" 'f && !/^-/ && $0 != "" {print} $0 == w {f=1}'; }
  WSEGS="$(printf '%s\n' "$cw_" | strip_heredocs | sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g" | awk '{ gsub(/\$\(|`|\|\||&&|[;|&]/, "\n"); print }')"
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
      path_checks_at "$t"
    done <<< "$tg"
  done <<< "$WSEGS"
fi

# ── dependencies: adding a package needs the user's OK (asks, does not forbid) ──
if ! hook_off DEPS; then
  cd_="$(printf '%s' "$SCAN" | sed -E 's/[0-9]*>&[0-9-]+//g; s/&?[0-9]*>>?[[:space:]]*[^[:space:];&|]+//g')"   # redirections are not package names
  md() { printf '%s' "$cd_" | grep -qE -- "$1"; }
  if md "(^|[;&|(]$S*|$S)(npm|pnpm|bun)$S+(i|install|add)$S+(-[^[:space:]]+$S+)*[@A-Za-z0-9_.]" \
     || md "(^|[;&|(]$S*|$S)(yarn|uv|poetry)$S+add$S+(-[^[:space:]]+$S+)*[A-Za-z0-9_.]" \
     || md "(^|[;&|(]$S*|$S)(uv$S+pip|pip3?|python3?$S+-m$S+pip)$S+install$S+(-[^[:space:]]+$S+)*[A-Za-z0-9_.]" \
     || md "(flutter|dart)$S+pub$S+add$S" || md "go$S+get$S+[a-z]"; then
    md "(uv$S+pip|pip3?|python3?$S+-m$S+pip)$S+install$S+(-[^[:space:]]+$S+)*-r$S" || md "(npm|pnpm|bun)$S+(i|install)$S+(-[^[:space:]]+$S*)*($|[;&|])" \
      || want_ask "Adding a dependency needs the user's OK. Say which package, why, and what already in the repo does not cover it (search the repo first)."
  fi
fi

# ── project-specific denies: lines "dir|regex|reason" (dir '*' = anywhere; regex may contain '|') ───
# A pattern names what must not run (deploy.sh, npm run deploy); a line that only shows text — cat, grep, git log … — runs nothing it names.
viewer_only() {
  local seg h1 h2
  while IFS= read -r seg; do
    [ -z "${seg//[[:space:]]/}" ] && continue
    read -r h1 h2 <<< "$(head2 "$seg")"
    case "$h1" in
      cat|less|more|head|tail|grep|egrep|fgrep|rg|ag|wc|ls|stat|file|diff|cmp|nl|sort|uniq|cut|tr|column|jq|echo|printf|cd|true|test|"["|"[[") ;;
      sed) printf '%s' "$seg" | grep -qE "(^|$S)-[a-zA-Z]*i" && return 1 ;;
      git) case "$h2" in log|show|diff|blame|grep|status|ls-files) ;; *) return 1 ;; esac ;;
      *) return 1 ;;
    esac
  done <<< "$SEGS"
  return 0
}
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
    [ "$in_dir" = 1 ] && m "$re" && ! viewer_only && deny "$reason"
  done <<< "$SDLC_DENY_BASH"
fi

# ── snapshot updates: overwriting expected test outputs needs the user's OK (denied in unattended night runs) ──
SNAP_RE="(^|[[:space:]\"'=(;])(--snapshot-update|--update-snapshots|--updateSnapshot)([[:space:]\"';&|)]|$)"
SNAP_UNQ="$(printf '%s\n' "$SCAN" | sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g")"
if ! viewer_only && { printf '%s\n' "$SNAP_UNQ" | grep -qE -- "$SNAP_RE" \
   || { printf '%s\n' "$SNAP_UNQ" | grep -qE "$INTERP_RE" && m "$SNAP_RE"; }; }; then
  if [ "${SDLC_NIGHT:-0}" = 1 ]; then
    deny "Night run: updating test snapshots (--snapshot-update / --update-snapshots) is blocked unattended — fix the code or let the user review snapshot diffs in the morning."
  else
    want_ask "Updating test snapshots overwrites expected outputs. Approve only if the new output is genuinely intended (never to hide a failing test)."
  fi
fi
finish
