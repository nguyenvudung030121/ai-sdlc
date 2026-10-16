#!/usr/bin/env bash
# PreToolUse(Edit|Write|MultiEdit|NotebookEdit): secrets, baseline ratchet, immutable files, protected branch.
. "$(dirname "$0")/lib.sh"
hook_off EDIT && exit 0
FILE="$(jget tool_input.file_path)"; [ -z "$FILE" ] && FILE="$(jget tool_input.notebook_path)"
[ -z "$FILE" ] && exit 0
case "$(basename "$FILE")" in
  .env.example|.env.sample|.env.template) ;;
  .env|.env.*) deny "Editing $(basename "$FILE") is blocked (secrets). Ask the user to change it." ;;
esac
[ -z "$ROOT" ] && exit 0
case "$FILE" in "$ROOT"/*) REL="${FILE#"$ROOT"/}" ;; /*) exit 0 ;; *) REL="$FILE" ;; esac
[ "$SDLC_ACTIVE" = 1 ] || exit 0

if ! hook_off DEPS; then
  case "$(basename "$REL")" in
    package.json|pubspec.yaml|build.gradle|build.gradle.kts|libs.versions.toml|Podfile|Package.swift|requirements.txt|go.mod|Gemfile)
      NEWD="$(jget tool_input.new_string)$(jget tool_input.content)"
      if printf '%s\n' "$NEWD" | grep -vE '"(version|name|engines|node)"' \
         | grep -qE '"[@a-z0-9/_.-]+"[[:space:]]*:[[:space:]]*"[~^<>=*]?[0-9]|^[[:space:]]+[a-z_0-9]+:[[:space:]]*[\^<>=]?[0-9]|(implementation|api|kapt|ksp|classpath|testImplementation|androidTestImplementation)[[:space:]("]|^[a-z0-9-]+[[:space:]]*=[[:space:]]*"[0-9]|^[[:space:]]*pod[[:space:]]|\.package\(|^[a-z0-9_.-]+(==|>=)[0-9]'; then
        ask_dep "Adding or changing a dependency in $(basename "$REL") needs the user's OK. Say which package, why, and what already in the repo does not cover it."
      fi ;;
  esac
fi

case "$REL" in
  ai-sdlc/rules/*.md|ai-sdlc/specs/*.md)
    NEW="$(jget tool_input.new_string)$(jget tool_input.content)$(jget tool_input.edits)"
    if printf '%s' "$NEW" | grep -qE 'status:[[:space:]]*confirmed'; then
      CUR=""; [ -f "$FILE" ] && CUR="$(awk 'NR==1&&$0!="---"{exit} NR>1&&$0=="---"{exit} /^status:/{print $2; exit}' "$FILE")"
      [ "$CUR" = confirmed ] || deny "Only the user marks rule/spec files confirmed. Leave status as draft; the user runs: ! bash ai-sdlc/bin/sdlc <rules|specs> confirm <name>."
    fi ;;
esac

case "$REL" in ai-sdlc/.state/*) deny "ai-sdlc/.state/ is written only by the sdlc tools (gate, review, e2e, rules). Run the sdlc command instead of editing its state." ;; esac

if [ "$REL" = "${SDLC_BASELINE_FILE:-ai-sdlc/baseline.env}" ] && [ "${SDLC_ALLOW_BASELINE_EDIT:-0}" != 1 ]; then
  deny "baseline.env is ratchet-only: run 'bash ai-sdlc/bin/sdlc gate --full --update-baseline' (it never loosens). Raising a baseline needs the user's OK."
fi

IMMUTABLE="${SDLC_IMMUTABLE_GLOBS:-}"
[ -n "${PRISMA_MIGRATIONS:-}" ] && IMMUTABLE="$IMMUTABLE $PRISMA_MIGRATIONS/*/migration.sql"
if [ -n "$IMMUTABLE" ]; then
  # Immutable = already on the base branch; files added on this feature branch stay editable until merged.
  REF="$(git -C "$ROOT" merge-base HEAD "${SDLC_BASE_BRANCH:-main}" 2>/dev/null || echo HEAD)"
  for g in $IMMUTABLE; do
    # shellcheck disable=SC2254
    case "$REL" in $g)
      git -C "$ROOT" cat-file -e "$REF:$REL" 2>/dev/null && deny "$REL is already on ${SDLC_BASE_BRANCH:-main} and immutable. Add a new migration instead." ;;
    esac
  done
fi

git -C "$ROOT" check-ignore -q "$REL" 2>/dev/null && exit 0
if ! hook_off RULESREAD && [ -d "$ROOT/ai-sdlc/rules" ]; then
  case "$REL" in
    *.md|*.txt|ai-sdlc/*|*.json|*.yml|*.yaml|*.lock) ;;
    *)
      if grep -rqE '^status:[[:space:]]*(draft|confirmed)' "$ROOT/ai-sdlc/rules" 2>/dev/null \
         && [ ! -f "$ROOT/ai-sdlc/.state/rules-read.$(printf '%s' "$BRANCH" | tr '/' '_')" ]; then
        deny "Read this project's rules before changing code: run  bash ai-sdlc/bin/sdlc rules $REL  (and  bash ai-sdlc/bin/sdlc specs $REL ), follow the golden files and conventions it lists, then retry this edit."
      fi ;;
  esac
fi
if [ -n "$BRANCH" ] && is_protected "$BRANCH"; then
  case "$REL" in *.md) exit 0 ;; esac
  deny "On protected branch '$BRANCH'. First: git checkout -b ${SDLC_BRANCH_PREFIX:-feat/}<slug> (from an up-to-date ${SDLC_BASE_BRANCH:-main})."
fi
exit 0
