#!/usr/bin/env bash
# ai-sdlc-sync — two Claude Code accounts on one machine: keep both on the same ai-sdlc version, and move a conversation from one to the other
# when the first runs out of usage in the middle of a task. Guide in Vietnamese: docs/two-accounts.vi.md.
#   ai-sdlc-sync                   update: this core clone (only on main, no uncommitted change), then for each account: refresh the marketplace,
#                                  install or update the plugin at user scope, link Antigravity / Gemini CLI and run idempotent host-setup on projects;
#                                  then show the versions (as `status`)
#   ai-sdlc-sync status            versions only: each account's marketplace and plugin, local installs left over, each project's core
#   ai-sdlc-sync switch [--to <account>] [--force] [project dir]
#                                  copy the project's newest conversation into the other account (default: from the account whose copy is
#                                  newest), and print the command that resumes it there; never overwrites a newer copy unless --force
# Accounts: AI_SDLC_ACC1 (default ~/.claude, started as AI_SDLC_ACC1_CMD = claude) and AI_SDLC_ACC2 (default ~/.claude-acc2, started as
# AI_SDLC_ACC2_CMD = claude2, e.g. alias claude2='CLAUDE_CONFIG_DIR=$HOME/.claude-acc2 claude'). AI_SDLC_CORE: the core clone (default: the
# repo holding this script) · AI_SDLC_PROJECTS: where `status` looks for ai-sdlc projects (default: the folder holding the core clone).
# Install: ln -s <this repo>/tools/ai-sdlc-sync.sh ~/.local/bin/ai-sdlc-sync (and an alias or PATH entry). Needs python3; macOS bash 3.2.
set -uo pipefail
SELF="$(python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$0")"
CORE_CLONE="${AI_SDLC_CORE:-$(dirname "$(dirname "$SELF")")}"
PROJECTS_ROOT="${AI_SDLC_PROJECTS:-$(dirname "$CORE_CLONE")}"
ACC1="${AI_SDLC_ACC1:-$HOME/.claude}"; ACC2="${AI_SDLC_ACC2:-$HOME/.claude-acc2}"
AGY_PLUGINS="${AI_SDLC_AGY:-$HOME/.gemini/config/plugins}"
GEM_EXTS="${AI_SDLC_GEMINI_EXT:-$HOME/.gemini/extensions}"
MKT="ai-sdlc-custom"; PLUGIN="ai-sdlc@ai-sdlc-custom"

as_acc() { # <config dir> <command...>: run as that account (the default ~/.claude is CLAUDE_CONFIG_DIR unset)
  local c="$1"; shift
  if [ "$c" = "$HOME/.claude" ]; then env -u CLAUDE_CONFIG_DIR "$@"; else env CLAUDE_CONFIG_DIR="$c" "$@"; fi
}
name() { if [ "$1" = "$ACC1" ]; then echo "${AI_SDLC_ACC1_CMD:-claude}"; else echo "${AI_SDLC_ACC2_CMD:-claude2}"; fi; }
json_ver() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("version", "?"))' "$1" 2>/dev/null || echo "-"; }
mtime() { python3 -c 'import os, sys; print(int(os.path.getmtime(sys.argv[1])))' "$1"; }
when() { date -r "$1" '+%Y-%m-%d %H:%M' 2>/dev/null || date -d "@$1" '+%Y-%m-%d %H:%M' 2>/dev/null; }
installs() { # <config dir> → "scope version project" per ai-sdlc install
  as_acc "$1" claude plugin list --json 2>/dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin); d = d if isinstance(d, list) else d.get("plugins", [])
for p in d:
    if p.get("id") == sys.argv[1]:
        print(p.get("scope", "?"), p.get("version", "?"), p.get("projectPath", "") or "-")' "$PLUGIN"
}

cmd_status() {
  local c v cfg proj core
  echo "core clone: $CORE_CLONE · $(json_ver "$CORE_CLONE/.claude-plugin/plugin.json") · branch $(git -C "$CORE_CLONE" rev-parse --abbrev-ref HEAD 2>/dev/null)"
  for c in "$ACC1" "$ACC2"; do
    v="$(json_ver "$c/plugins/marketplaces/$MKT/.claude-plugin/plugin.json")"
    echo "$(name "$c") ($c): marketplace $v"
    installs "$c" | while read -r sc ver pr; do
      if [ "$sc" = user ]; then echo "  plugin (user scope): $ver"
      else echo "  plugin ($sc scope, left over: the user scope covers it): $ver  $pr"; fi
    done
    [ -n "$(installs "$c" | awk '$1 == "user"')" ] || echo "  plugin (user scope): not installed (run: ai-sdlc-sync)"
  done
  if [ -d "$AGY_PLUGINS" ]; then
    echo "antigravity ($AGY_PLUGINS/ai-sdlc): $(json_ver "$AGY_PLUGINS/ai-sdlc/plugin.json")"
  fi
  if [ -d "$GEM_EXTS/ai-sdlc" ] || command -v gemini >/dev/null 2>&1; then
    echo "gemini-cli ($GEM_EXTS/ai-sdlc): $(json_ver "$GEM_EXTS/ai-sdlc/gemini-extension.json")"
  fi
  echo "projects under $PROJECTS_ROOT (SDLC_CORE: its version):"
  find "$PROJECTS_ROOT" -maxdepth 5 -path '*/ai-sdlc/sdlc.config.sh' -not -path '*/node_modules/*' 2>/dev/null | sort | while read -r cfg; do
    proj="${cfg%/ai-sdlc/sdlc.config.sh}"; core="$(sed -n 's/^SDLC_CORE="\([^"]*\)".*/\1/p' "$cfg" | head -1)"
    hs=""
    if [ -d "$AGY_PLUGINS" ] || [ -d "$GEM_EXTS/ai-sdlc" ] || command -v gemini >/dev/null 2>&1; then
      if (cd "$proj" && bash "$CORE_CLONE/bin/sdlc" host-setup --check) >/dev/null 2>&1; then hs="  [host-setup: ok]"; else hs="  [host-setup: missing]"; fi
    fi
    echo "  ${proj#"$PROJECTS_ROOT"/}: $(json_ver "$core/.claude-plugin/plugin.json")  ($core)$hs"
  done
}

sync_project_hosts() { # run idempotent `sdlc host-setup` on every ai-sdlc project under PROJECTS_ROOT
  local cfg proj core
  echo "-- project host-setup ($PROJECTS_ROOT)"
  find "$PROJECTS_ROOT" -maxdepth 5 -path '*/ai-sdlc/sdlc.config.sh' -not -path '*/node_modules/*' 2>/dev/null | sort | while read -r cfg; do
    proj="${cfg%/ai-sdlc/sdlc.config.sh}"
    git -C "$proj" rev-parse --is-inside-work-tree >/dev/null 2>&1 || continue
    core="$(sed -n 's/^SDLC_CORE="\([^"]*\)".*/\1/p' "$cfg" | head -1)"
    if [ -n "$core" ] && [ -f "$core/bin/sdlc" ] && grep -q 'host-setup)' "$core/bin/sdlc" 2>/dev/null; then
      (cd "$proj" && bash "$core/bin/sdlc" host-setup) >/dev/null 2>&1 && echo "  ${proj#"$PROJECTS_ROOT"/}: ok"
    else
      (cd "$proj" && bash "$CORE_CLONE/bin/sdlc" host-setup) >/dev/null 2>&1 && echo "  ${proj#"$PROJECTS_ROOT"/}: ok (via core clone)"
    fi
  done
}

cmd_update() {
  local c br
  br="$(git -C "$CORE_CLONE" rev-parse --abbrev-ref HEAD 2>/dev/null)"
  if [ "$br" != main ]; then echo "core clone: on '$br', not main: not pulled (projects reading it run that branch's code)"
  elif ! git -C "$CORE_CLONE" diff --quiet || ! git -C "$CORE_CLONE" diff --cached --quiet; then echo "core clone: uncommitted changes: not pulled"
  else git -C "$CORE_CLONE" pull -q --ff-only && echo "core clone: pulled"; fi
  for c in "$ACC1" "$ACC2"; do
    echo "-- $(name "$c")"
    as_acc "$c" claude plugin marketplace update "$MKT" 2>&1 | tail -1
    if [ -n "$(installs "$c" | awk '$1 == "user"')" ]; then as_acc "$c" claude plugin update "$PLUGIN" --scope user 2>&1 | tail -1
    else as_acc "$c" claude plugin install "$PLUGIN" --scope user 2>&1 | tail -1; fi
  done
  if [ -d "$AGY_PLUGINS" ]; then
    echo "-- antigravity"
    ln -sfn "$CORE_CLONE" "$AGY_PLUGINS/ai-sdlc" && echo "linked $AGY_PLUGINS/ai-sdlc -> $CORE_CLONE"
  fi
  if command -v gemini >/dev/null 2>&1; then
    echo "-- gemini-cli"
    gemini extensions link "$CORE_CLONE/adapters/gemini/ai-sdlc" 2>&1 | tail -1 || true
  fi
  if [ -d "$AGY_PLUGINS" ] || [ -d "$GEM_EXTS/ai-sdlc" ] || command -v gemini >/dev/null 2>&1; then
    sync_project_hosts
  fi
  echo; cmd_status
  echo; echo "Restart open Claude Code sessions (or /reload-plugins) and open a new Antigravity chat to load the new version."
}

newest() { # <config dir> <slug> → "<mtime> <id>" of the project's newest conversation, or nothing
  local f; f="$(ls -t "$1/projects/$2"/*.jsonl 2>/dev/null | head -1)"
  [ -n "$f" ] && printf '%s %s\n' "$(mtime "$f")" "$(basename "$f" .jsonl)"
}

cmd_switch() {
  local to="" force=0 dir="." proj slug a b src dst t id sm dm v1 v2
  while [ $# -gt 0 ]; do
    case "$1" in --to) to="${2:-}"; shift 2 ;; --force) force=1; shift ;; *) dir="$1"; shift ;; esac
  done
  proj="$(cd "$dir" 2>/dev/null && pwd -P)" || { echo "no such folder: $dir"; exit 2; }
  slug="$(printf '%s' "$proj" | sed 's/[^A-Za-z0-9]/-/g')"   # how Claude Code names a project's conversation folder
  a="$(newest "$ACC1" "$slug")"; b="$(newest "$ACC2" "$slug")"
  if [ -n "$to" ]; then
    if [ "$to" = "$(name "$ACC1")" ]; then src="$ACC2"; dst="$ACC1"
    elif [ "$to" = "$(name "$ACC2")" ]; then src="$ACC1"; dst="$ACC2"
    else echo "--to $(name "$ACC1") | $(name "$ACC2")"; exit 2; fi
  elif [ -z "$a$b" ]; then echo "no conversation of $proj in either account"; exit 1
  elif [ -z "$b" ] || { [ -n "$a" ] && [ "${a%% *}" -ge "${b%% *}" ]; }; then src="$ACC1"; dst="$ACC2"
  else src="$ACC2"; dst="$ACC1"; fi
  t="$(newest "$src" "$slug")"; [ -n "$t" ] || { echo "no conversation of $proj in $(name "$src")"; exit 1; }
  id="${t#* }"; sm="${t%% *}"
  if [ -f "$dst/projects/$slug/$id.jsonl" ]; then
    dm="$(mtime "$dst/projects/$slug/$id.jsonl")"
    if [ "$dm" -gt "$sm" ] && [ "$force" = 0 ]; then
      echo "$(name "$dst") already has a newer copy of $id: not overwritten (--force overwrites it)"; exit 1
    fi
  fi
  mkdir -p "$dst/projects/$slug"
  cp -p "$src/projects/$slug/$id.jsonl" "$dst/projects/$slug/"
  if [ -d "$src/projects/$slug/$id" ]; then rm -rf "${dst:?}/projects/$slug/$id"; cp -Rp "$src/projects/$slug/$id" "$dst/projects/$slug/"; fi
  echo "copied conversation $id: $(name "$src") -> $(name "$dst")  (last turn $(when "$sm"))"
  v1="$(json_ver "$ACC1/plugins/marketplaces/$MKT/.claude-plugin/plugin.json")"; v2="$(json_ver "$ACC2/plugins/marketplaces/$MKT/.claude-plugin/plugin.json")"
  [ "$v1" = "$v2" ] || echo "note: the accounts run different ai-sdlc versions ($v1, $v2): run ai-sdlc-sync first"
  echo "resume it:  cd \"$proj\" && $(name "$dst") --resume $id"
  echo "(close the session in $(name "$src") first: two sessions writing one conversation lose turns)"
}

case "${1:-update}" in
  update) cmd_update ;;
  status) cmd_status ;;
  host-setup) sync_project_hosts ;;
  switch) shift; cmd_switch "$@" ;;
  -h|--help|help) sed -n '2,15p' "$SELF" | sed 's/^# \{0,1\}//' ;;
  *) echo "usage: ai-sdlc-sync [update | status | host-setup | switch [--to <account>] [--force] [project dir]]"; exit 2 ;;
esac
