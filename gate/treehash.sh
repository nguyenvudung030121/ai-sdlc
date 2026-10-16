# Content fingerprint of the working tree (tracked + untracked, respecting .gitignore) without touching the real index.
# Identical code ⇒ identical hash; used to remember "this exact code already passed" and "this exact code was already reviewed".
# usage: tree_hash [repo-dir]
tree_hash() {
  local d="${1:-.}" t; t="$(mktemp -u "${TMPDIR:-/tmp}/sdlc-idx.XXXXXX")"
  GIT_INDEX_FILE="$t" git -C "$d" read-tree HEAD 2>/dev/null
  GIT_INDEX_FILE="$t" git -C "$d" add -A >/dev/null 2>&1
  GIT_INDEX_FILE="$t" git -C "$d" write-tree 2>/dev/null
  rm -f "$t"
}
