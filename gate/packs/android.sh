# Pack: android — Gradle wrapper and a JDK are usable.
pack_android_env() { # <app> <dir>
  local app="$1" dir="$2"
  [ -f "$dir/gradlew" ] || { bad "G0 ($app): no gradlew in $dir"; return 1; }
  [ -x "$dir/gradlew" ] || { bad "G0 ($app): gradlew not executable ⇒ chmod +x $dir/gradlew"; return 1; }
  if ! java -version >/dev/null 2>&1 && [ -z "${JAVA_HOME:-}" ]; then bad "G0 ($app): no JDK (java/JAVA_HOME)"; return 1; fi
  if [ ! -f "$dir/local.properties" ] && [ -z "${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}" ]; then
    warn "G0 ($app): no local.properties and no ANDROID_HOME — SDK location may be unknown"
  fi
  ok "G0 ($app): Gradle wrapper + JDK available"
}

# Room/SQLDelight style schema exports: an exported schema file that already exists at the merge base must not change.
pack_android_migration() { # <app> <dir>
  local app="$1" dir="$2" edited="" pre=""
  [ "$dir" = "." ] || pre="$dir/"   # FILES are repo-relative: an app at the repo root has no prefix ("./" never matches)
  local re="${ANDROID_SCHEMA_RE:-^${pre}(.+/)?schemas/.+\.json$}"   # <module>/schemas/<db>/<version>.json (Room exportSchema)
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    [ -n "$MERGE_BASE" ] && git cat-file -e "$MERGE_BASE:$f" 2>/dev/null && edited="$edited $f"
  done <<< "$(printf '%s\n' "$FILES" | grep -E "$re" || true)"
  if [ -n "$edited" ]; then bad "G8 ($app): exported DB schema of a released version edited:$edited ⇒ bump the DB version + add a Migration"
  else ok "G8 ($app): no released DB schema edited"; fi
}
