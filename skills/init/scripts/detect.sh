#!/usr/bin/env bash
# Print a compact stack fingerprint of the current repo for ai-sdlc:init. Read-only.
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repo"; exit 2; }
cd "$ROOT" || exit 2

echo "repo: $(basename "$ROOT")"
echo "remote: $(git remote get-url origin 2>/dev/null | sed -E 's#https?://[^@/]*@#https://#')"
echo "current-branch: $(git rev-parse --abbrev-ref HEAD)"
echo "branches: $(git branch -a --format='%(refname:short)' 2>/dev/null | sed 's#^origin/##' | grep -vE '^(HEAD|origin)$' | sort -u | grep -E '^(main|master|dev|develop|staging|release.*)$' | tr '\n' ' ')"

has() { [ -e "$1" ]; }
pkg_has() { node -e "const p=require('./$1/package.json');const d={...p.dependencies,...p.devDependencies};process.exit(d['$2']?0:1)" 2>/dev/null; }
pkg_script() { node -e "const p=require('./$1/package.json');console.log((p.scripts||{})['$2']||'')" 2>/dev/null; }
py_has() { # <dir> <pkg-or-tool> — case-insensitive match in pyproject.toml or requirements*.txt (ignoring comments)
  local d="$1" p="$2" f
  for f in "$d/pyproject.toml" "$d"/requirements*.txt; do
    [ -f "$f" ] || continue
    sed 's/#.*//' "$f" 2>/dev/null | grep -qiE "(^|[^A-Za-z0-9_.-])${p}([^A-Za-z0-9_.-]|$)" && return 0
  done
  return 1
}
py_docs_only() { # <dir> — true when requirements.txt (with no pyproject.toml) only declares docs-builder packages (mkdocs, sphinx, ...)
  local d="$1" pkgs
  has "$d/pyproject.toml" && return 1
  has "$d/requirements.txt" || return 1
  sed 's/#.*//' "$d/requirements.txt" 2>/dev/null | grep -qiE '^[[:space:]]*-(r|c|e)[[:space:]]' && return 1
  pkgs="$(sed 's/#.*//' "$d/requirements.txt" 2>/dev/null | tr -d '\r' | awk 'NF && $1 !~ /^-/ { sub(/[[:space:]]*([=<>!~;@]|\[).*$/, ""); if (NF) print }')"
  [ -n "$pkgs" ] || return 1
  printf '%s\n' "$pkgs" | grep -qiEv '^(mkdocs(-[a-z0-9_.-]+)?|sphinx(-[a-z0-9_.-]+)?|sphinx_[a-z0-9_.-]+|pdoc3?|myst-parser|furo|pydata-sphinx-theme|readthedocs-sphinx-ext|pymdown-extensions|mike|mkdocstrings(-[a-z0-9_.-]+)?|griffe|docutils|pygments|jupyter-book)$' && return 1
  return 0
}

FLUTTER_DIRS=""
CANDIDATES="$(find . -maxdepth 3 \( -name node_modules -o -name .git -o -name build -o -name Pods -o -name .dart_tool -o -name ai-sdlc -o -name .venv -o -name venv -o -name __pycache__ -o -name .mypy_cache -o -name .ruff_cache -o -name .pytest_cache \) -prune -o \
  \( -name package.json -o -name pubspec.yaml -o -name gradlew -o -name Podfile -o -name '*.xcodeproj' -o -name Package.swift -o -name pyproject.toml -o -name requirements.txt \) -print 2>/dev/null | sort)"
for f in $(printf '%s\n' "$CANDIDATES" | grep 'pubspec.yaml$'); do FLUTTER_DIRS="$FLUTTER_DIRS $(dirname "$f")"; done
under_flutter() { local fd; for fd in $FLUTTER_DIRS; do case "$1" in "$fd"/*) return 0 ;; esac; done; return 1; }   # local: the loop below owns d

SEEN=""
while IFS= read -r f; do
  [ -z "$f" ] && continue
  d="$(dirname "$f")"; d="${d#./}"; [ "$d" = "." ] || [ -n "$d" ] || d="."
  under_flutter "./$d" && continue
  case " $SEEN " in *" $d "*) continue ;; esac
  case "$f" in
    */package.json)
      [ -f "$d/node_modules/.package-lock.json" ] || [ -d "$d/node_modules" ] || true
      SEEN="$SEEN $d"; info="kind=node"
      node -e "const p=require('./$d/package.json');process.exit(Object.keys({...p.dependencies,...p.devDependencies}).length?0:1)" 2>/dev/null \
        || info="kind=scripts-only(not an app?) scripts:$(node -e "console.log(Object.keys(require('./$d/package.json').scripts||{}).join(','))" 2>/dev/null)"
      for t in jest vitest @playwright/test mocha; do pkg_has "$d" "$t" && info="$info test:$t"; done
      for t in @nestjs/core next react react-native expo @mui/material next-intl prisma typescript eslint; do pkg_has "$d" "$t" && info="$info dep:$t"; done
      s="$(pkg_script "$d" lint)"; [ -n "$s" ] && info="$info lint-script:'$s'"
      s="$(pkg_script "$d" test)"; [ -n "$s" ] && info="$info test-script:'$s'"
      if [ "$d" = "." ]; then schema="$(ls prisma/schema.prisma 2>/dev/null)"
      else schema="$(find "$d" -maxdepth 3 -name schema.prisma -not -path '*/node_modules/*' 2>/dev/null | head -1)"; fi
      [ -n "$schema" ] && info="$info prisma-schema:${schema#./}"
      echo "app: $d $info" ;;
    */pubspec.yaml)
      SEEN="$SEEN $d"; info="kind=flutter"
      grep -qE '^\s*flutter_test:' "$f" && info="$info test:flutter_test"
      for t in flutter_bloc riverpod provider get_it freezed build_runner easy_localization intl; do grep -qE "^\s*$t:" "$f" && info="$info dep:$t"; done
      has "$d/analysis_options.yaml" && info="$info lint:analysis_options"
      echo "app: $d $info" ;;
    */gradlew)
      SEEN="$SEEN $d"; info="kind=android"
      grep -rqsE 'ktlint' "$d"/build.gradle* "$d"/*/build.gradle* "$d"/gradle/libs.versions.toml 2>/dev/null && info="$info lint:ktlint"
      grep -rqsE 'detekt' "$d"/build.gradle* "$d"/*/build.gradle* "$d"/gradle/libs.versions.toml 2>/dev/null && info="$info lint:detekt"
      grep -rqsE 'compose' "$d"/*/build.gradle* "$d"/gradle/libs.versions.toml 2>/dev/null && info="$info ui:compose"
      grep -rqsE 'room' "$d"/*/build.gradle* "$d"/gradle/libs.versions.toml 2>/dev/null && info="$info db:room"
      echo "app: $d $info" ;;
    */Podfile|*.xcodeproj|*/Package.swift)
      SEEN="$SEEN $d"; info="kind=ios"
      has "$d/Podfile" && info="$info pods"
      has "$d/.swiftlint.yml" && info="$info lint:swiftlint"
      proj="$(ls -d "$d"/*.xcodeproj 2>/dev/null | head -1)"; [ -n "$proj" ] && info="$info project:$(basename "$proj")"
      echo "app: $d $info" ;;
    */pyproject.toml|*/requirements.txt)
      SEEN="$SEEN $d"
      if py_docs_only "$d"; then
        echo "app: $d kind=docs-only(not an app?)"
        continue
      fi
      info="kind=python"
      if has "$d/uv.lock" || grep -qsE '^\[tool\.uv' "$d/pyproject.toml"; then info="$info pkg:uv"
      elif has "$d/poetry.lock" || grep -qsE '^\[tool\.poetry' "$d/pyproject.toml"; then info="$info pkg:poetry"
      elif has "$d/requirements.txt" || has "$d/pyproject.toml"; then info="$info pkg:pip"; fi
      has "$d/.venv" && info="$info venv:.venv"
      for t in pytest pytest-memray pytest-benchmark pytest-asyncio pytest-xdist; do py_has "$d" "$t" && info="$info test:$t"; done
      if py_has "$d" ruff || has "$d/ruff.toml" || has "$d/.ruff.toml"; then info="$info lint:ruff"; fi
      if py_has "$d" ty || has "$d/ty.toml" || grep -qsE '^\[tool\.ty' "$d/pyproject.toml"; then info="$info type:ty"; fi
      for t in basedpyright pyright mypy; do py_has "$d" "$t" && info="$info type:$t"; done
      for t in pyarrow polars duckdb opensearch-py elasticsearch pydantic pandera evtx testcontainers fastapi django sqlalchemy alembic; do py_has "$d" "$t" && info="$info dep:$t"; done
      echo "app: $d $info" ;;
  esac
done <<< "$CANDIDATES"

echo "ignored-by-git:"
for p in ai-sdlc/ .claude/ CLAUDE.local.md .env.sdlc .agent/ .antigravityignore .geminiignore .gemini/ GEMINI.local.md; do
  if git check-ignore -q "$p" 2>/dev/null; then echo "  $p yes"; else echo "  $p NO"; fi
done
if [ -f CLAUDE.md ]; then
  total="$(wc -c < CLAUDE.md)"; imports=""
  for i in $(grep -oE '@[A-Za-z0-9_./-]+\.md' CLAUDE.md | tr -d '@' | sort -u); do
    [ -f "$i" ] && { s="$(wc -c < "$i" | tr -d ' ')"; total=$((total+s)); imports="$imports $i(${s}B)"; }
  done
  echo "CLAUDE.md auto-load ≈ ${total} bytes (~$((total/4)) tokens) imports:${imports:- none}"
fi
if [ -d ai-sdlc ]; then echo "existing ai-sdlc/: $(ls ai-sdlc | tr '\n' ' ')"; fi   # not `&&`: a repo without ai-sdlc/ is no failure
exit 0
