#!/usr/bin/env bash
# PreToolUse(Read|Grep): keep secret files out of the transcript (the Bash guard covers shell reads, this covers the file tools).
. "$(dirname "$0")/lib.sh"
[ "$FOREIGN_WORKSPACE" = 1 ] && allow
hook_off READ && allow
is_secret_name() { # basename → 0 when it is an env/secret file (examples/templates are fine)
  case "$1" in
    .env.example|.env.sample|.env.template|.env.defaults|baseline.env) return 1 ;;
    .env|.env.*|*.env|.envrc|.npmrc|.pypirc|*.pem|*.p12|*.pfx|id_rsa|id_ed25519|credentials.json|service-account*.json|*serviceAccount*.json|google-services.json.bak) return 0 ;;
  esac
  return 1
}
tool="$(jget tool_name)"; [ -z "$tool" ] && tool="$(jget toolCall.name)"
case "$tool" in
  Read|read_file)
    f="$(jget tool_input.file_path)"; [ -z "$f" ] && f="$(jget tool_input.path)"; [ -z "$f" ] && f="$(jget toolCall.args.Path)"
    [ -n "$f" ] && f="$(norm_path "$f")"
    [ "$SDLC_ACTIVE" = 0 ] && [ -n "$f" ] && is_foreign_workspace "$(dirname "$f")" && allow
    is_secret_name "$(basename "$f")" && deny "Reading $(basename "$f") would put secrets into the transcript. Refer to variable names only, or ask the user for the value." ;;
  Grep|grep_search|glob)
    p="$(jget tool_input.path)"; [ -z "$p" ] && p="$(jget tool_input.dir_path)"
    [ -n "$p" ] && p="$(norm_path "$p")"
    [ "$SDLC_ACTIVE" = 0 ] && [ -n "$p" ] && is_foreign_workspace "$p" && allow
    g="$(jget tool_input.glob)"; [ -z "$g" ] && g="$(jget tool_input.include)"; [ -z "$g" ] && g="$(jget tool_input.pattern)"
    is_secret_name "$(basename "${p:-.}")" && deny "Searching $(basename "$p") would print secrets. Search other files, or ask the user."
    case "$g" in *.env*|*.pem|*.p12) deny "A glob that targets secret files would print secrets. Search other files, or ask the user." ;; esac ;;
esac
allow
