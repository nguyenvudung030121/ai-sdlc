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
m "(^|$S)--no-verify$E" && deny "--no-verify bypasses the gate. Fix what the gate reports; only the user may bypass (SKIP_SDLC_GATE=1)."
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

# ── rules: only the user promotes drafts to confirmed ───────────────────────────
m "(sdlc|sdlc-gate)[^;&|]*--reset-baseline" && deny "Only the user can accept existing debt by resetting the baseline. Say which gate is red, that it is identical on the base branch, and let the user run the command."
m "sdlc[^;&|]*[[:space:]]e2e[[:space:]]+waive" && deny "Only the user can waive e2e. Report what is blocking it (NEEDS_HUMAN) instead."
m "sdlc[^;&|]*[[:space:]](rules|specs)[[:space:]]+confirm" && deny "Only the user confirms rule/spec files. Tell them to run it themselves (in Claude Code: ! bash ai-sdlc/bin/sdlc <rules|specs> confirm <name|all>)."
m "sed[^;&|]*status:[[:space:]]*confirmed" && m "ai-sdlc/(rules|specs)" && deny "Do not edit status by shell; only the user confirms rule/spec files."

# ── filesystem / database destruction ────────────────────────────────────────
m "rm$S+(-[a-zA-Z]*[rR][a-zA-Z]*$S+)*(-[a-zA-Z]*$S+)*(/|/\*|~/?|\\\$HOME/?|\./?|\.\./?|\*|\.git/?)$E" && deny "Refusing a recursive delete of a root/home/repo-level path."
mi "prisma$S+migrate$S+reset" && deny "prisma migrate reset wipes the database. Ask the user."
mi "prisma$S+db$S+push[^;&|]*(--force-reset|--accept-data-loss)" && deny "This prisma db push can drop data. Ask the user."
mi "(drop$S+(table|database|schema)|truncate$S+(table$S+)?[a-z_\"]+)" && deny "Destructive SQL (DROP/TRUNCATE) needs explicit user approval."

# ── secrets: never read .env* into the transcript ────────────────────────────
for tok in $(printf '%s' "$c" | grep -oE '[^[:space:]"'"'"';|&<>]*\.env(\.[A-Za-z0-9_-]+)?([[:space:];|&]|$)' | tr -d ' ;|&'); do
  case "$tok" in *.example|*.sample|*.template|baseline.env|*/baseline.env|ai-sdlc/*|*/ai-sdlc/*) continue ;; esac
  m "(^|[;&|(]$S*|$S)(cat|less|more|head|tail|bat|strings|xxd|od|grep|rg|ag|awk|sed|source|\.|nl|cut|sort|diff|base64)$S[^;&|]*$(printf '%s' "$tok" | sed 's/[.[\*^$/]/\\&/g')" \
    && deny "Reading '$tok' would put secrets into the transcript. Use the variable names only, or ask the user."
done

# ── dependencies: adding a package needs the user's OK (asks, does not forbid) ──
if ! hook_off DEPS; then
  if m "(^|[;&|(]$S*|$S)(npm|pnpm|bun)$S+(i|install|add)$S+(-[^[:space:]]+$S+)*[@A-Za-z0-9_.]" \
     || m "(^|[;&|(]$S*|$S)yarn$S+add$S" \
     || m "(^|[;&|(]$S*|$S)(pip3?|python3? -m pip)$S+install$S+(-[^[:space:]]+$S+)*[A-Za-z0-9_.]" \
     || m "(flutter|dart)$S+pub$S+add$S" || m "go$S+get$S+[a-z]"; then
    m "(pip3?|python3? -m pip)$S+install$S+(-[^[:space:]]+$S+)*-r$S" || m "(npm|pnpm|bun)$S+(i|install)$S+(-[^[:space:]]+$S*)*($|[;&|])" \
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
