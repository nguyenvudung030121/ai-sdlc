#!/usr/bin/env bash
# PreToolUse(Edit|Write|MultiEdit|NotebookEdit): secrets, baseline ratchet, immutable files, protected branch.
HOOK_FILE_TOOL=1
. "$(dirname "$0")/lib.sh"
[ "$FOREIGN_WORKSPACE" = 1 ] && allow
hook_off EDIT && allow
FILE="$HOOK_FILE"; [ -z "$FILE" ] && allow
case "$(basename "$FILE")" in
  .env.example|.env.sample|.env.template) ;;
  .env|.env.*) deny "Editing $(basename "$FILE") is blocked (secrets). Ask the user to change it." ;;
esac
[ -z "$ROOT" ] && allow   # ROOT = the project holding the file (lib.sh), which may not be the session's
case "$FILE" in "$ROOT"/*) REL="${FILE#"$ROOT"/}" ;; *) allow ;; esac
[ "$SDLC_ACTIVE" = 1 ] || allow
in_root() { local pr; pr="$(proj_rel)"; printf '%s' "${pr:+cd $pr && }"; }   # how the session's folder reaches this project's tools

if ! hook_off DEPS; then
  case "$(basename "$REL")" in
    package.json|pubspec.yaml|build.gradle|build.gradle.kts|libs.versions.toml|Podfile|Package.swift|pyproject.toml|requirements*.txt|go.mod|Gemfile)
      NEWD="$(jget tool_input.new_string)$(jget tool_input.content)$(jget toolCall.args.Replacement)$(jget toolCall.args.Content)"
      if printf '%s\n' "$NEWD" | grep -vE '"(version|name|engines|node|requires-python)"' | grep -vE '^[[:space:]]*(version|name|requires-python)[[:space:]]*=' \
         | grep -qE '"[@a-z0-9/_.-]+"[[:space:]]*:[[:space:]]*"[~^<>=*]?[0-9]|^[[:space:]]+[a-z_0-9]+:[[:space:]]*[\^<>=]?[0-9]|(implementation|api|kapt|ksp|classpath|testImplementation|androidTestImplementation)[[:space:]("]|^[a-z0-9_.-]+[[:space:]]*=[[:space:]]*["'\''][\^~<>=]?[0-9]|^[[:space:]]*pod[[:space:]]|\.package\(|^[a-z0-9_.-]+(==|>=|<=|~=)[0-9]|["'\''][A-Za-z0-9_.-]+(\[[^]]+\])?[[:space:]]*(==|>=|<=|~=|!=|>|<)[[:space:]]*[0-9]'; then
        want_ask "Adding or changing a dependency in $(basename "$REL") needs the user's OK. Say which package, why, and what already in the repo does not cover it."
      fi ;;
  esac
fi

case "$REL" in
  ai-sdlc/rules/*.md|ai-sdlc/specs/*.md)
    NEW="$(jget tool_input.new_string)$(jget tool_input.content)$(jget tool_input.edits)$(jget toolCall.args.Replacement)$(jget toolCall.args.Content)$(jget toolCall.args.Edits)"
    if printf '%s' "$NEW" | grep -qE 'status:[[:space:]]*confirmed'; then
      CUR=""; [ -f "$FILE" ] && CUR="$(awk 'NR==1&&$0!="---"{exit} NR>1&&$0=="---"{exit} /^status:/{print $2; exit}' "$FILE")"
      [ "$CUR" = confirmed ] || deny "Leave status as draft here. To confirm, run  $(in_root)bash ai-sdlc/bin/sdlc <rules|specs> confirm <name>  — the user approves it in one click."
    fi ;;
esac

case "$REL" in ai-sdlc/.state/*) deny "ai-sdlc/.state/ is written only by the sdlc tools (gate, review, e2e, rules). Run the sdlc command instead of editing its state." ;; esac

if [ "$REL" = "${SDLC_BASELINE_FILE:-ai-sdlc/baseline.env}" ] && [ "${SDLC_ALLOW_BASELINE_EDIT:-0}" != 1 ]; then
  deny "baseline.env holds measured numbers, written only by the sdlc tools. First baseline (or a key it lacks): '$(in_root)bash ai-sdlc/bin/sdlc baseline init' (measures with the gate's commands). Tighten: '$(in_root)bash ai-sdlc/bin/sdlc gate --full --update-baseline'. Raising a baseline is the user's call (--reset-baseline)."
fi

edit_path_checks "$REL"   # immutable files, rules read first, protected branch (shared with shell writes: lib.sh)
finish
