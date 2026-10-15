#!/usr/bin/env bash
# The ONLY place that talks to the Bitbucket API.
#   bitbucket.sh check
#   bitbucket.sh create-pr <source-branch> <title> <body-file> [dest-branch]
#   bitbucket.sh get      <pr-id>
#   bitbucket.sh comments <pr-id>
#   bitbucket.sh comment  <pr-id> <text-file>
#   bitbucket.sh merge    <pr-id>
# Token: BITBUCKET_TOKEN from env, else from .env.sdlc at the repo root. Never pass it on the command line.
# Workspace/repo are derived from `git remote get-url origin` unless BITBUCKET_WORKSPACE/BITBUCKET_REPO_SLUG are set.
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not inside a git repo" >&2; exit 2; }
cd "$ROOT" || exit 2
API="https://api.bitbucket.org/2.0"
die() { printf '❌ %s\n' "$*" >&2; exit 3; }

load_token() {
  if [ -n "${BITBUCKET_TOKEN:-}" ]; then TOKEN="$BITBUCKET_TOKEN"; return; fi
  [ -f .env.sdlc ] && TOKEN="$(sed -n 's/^BITBUCKET_TOKEN=//p' .env.sdlc | head -1 | sed -e 's/^["'"'"']//' -e 's/["'"'"']$//' | tr -d '\r')"
  [ -n "${TOKEN:-}" ] || die "No BITBUCKET_TOKEN. Create a Repository Access Token (Repository settings → Security → Access tokens;
   scopes: Repository Read+Write, Pull requests Read+Write) and put one line in .env.sdlc (git-ignored):
     BITBUCKET_TOKEN=<token>
   Without a token, open/merge PRs in the web UI — the workflow still works."
}
load_repo() {
  WS="${BITBUCKET_WORKSPACE:-}"; SLUG="${BITBUCKET_REPO_SLUG:-}"
  local path; path="$(git remote get-url origin 2>/dev/null | sed -e 's#^.*bitbucket\.org[:/]##' -e 's#\.git$##')"
  if [ -n "$WS" ] && [ -n "$SLUG" ] && [ -n "$path" ] && [ "$WS/$SLUG" != "$path" ]; then
    printf '⚠️  BITBUCKET_WORKSPACE/REPO_SLUG = %s but git remote = %s — pin the right one in ai-sdlc/sdlc.config.sh\n' "$WS/$SLUG" "$path" >&2
  fi
  WS="${WS:-${path%%/*}}"; SLUG="${SLUG:-${path##*/}}"
  [ -n "$WS" ] && [ -n "$SLUG" ] || die "cannot derive workspace/repo from git remote — set BITBUCKET_WORKSPACE/BITBUCKET_REPO_SLUG"
  BASE="$API/repositories/$WS/$SLUG"
}
api() { # <method> <url-suffix> [json-body-file]
  if [ -n "${3:-}" ]; then curl -sS -X "$1" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' --data-binary "@$3" "$BASE$2"
  else curl -sS -X "$1" -H "Authorization: Bearer $TOKEN" "$BASE$2"; fi
}
json_get() { python3 -c 'import json,sys
d=json.load(sys.stdin)
for k in sys.argv[1].split("."): d=d.get(k) if isinstance(d,dict) else None
print(d if d is not None else "")' "$1" 2>/dev/null; }

CMD="${1:-}"; shift || true
load_token; load_repo
case "$CMD" in
  check)
    NAME="$(api GET "" | json_get full_name)"
    [ -n "$NAME" ] || die "auth failed or no read access to $WS/$SLUG"
    echo "✅ auth OK · repo: $NAME · default PR target: ${BITBUCKET_DEST_BRANCH:-${SDLC_BASE_BRANCH:-dev}}" ;;
  create-pr)
    SRC="${1:?source-branch}"; TITLE="${2:?title}"; BODY="${3:?body-file}"; DEST="${4:-${BITBUCKET_DEST_BRANCH:-${SDLC_BASE_BRANCH:-dev}}}"
    [ -f "$BODY" ] || die "no body file: $BODY"
    TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT
    TITLE="$TITLE" SRC="$SRC" DEST="$DEST" BODY="$BODY" python3 -c 'import json,os
print(json.dumps({"title":os.environ["TITLE"],"source":{"branch":{"name":os.environ["SRC"]}},
 "destination":{"branch":{"name":os.environ["DEST"]}},"description":open(os.environ["BODY"],encoding="utf-8").read(),
 "close_source_branch":True}))' > "$TMP"
    OUT="$(api POST "/pullrequests" "$TMP")"; ID="$(printf '%s' "$OUT" | json_get id)"
    [ -n "$ID" ] || { printf '%s\n' "$OUT" | head -20; die "create PR failed"; }
    echo "PR_ID=$ID"; echo "URL=https://bitbucket.org/$WS/$SLUG/pull-requests/$ID" ;;
  get)
    api GET "/pullrequests/${1:?pr-id}" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for k,v in [("id",d.get("id")),("title",d.get("title")),("state",d.get("state")),
 ("source",d.get("source",{}).get("branch",{}).get("name")),("dest",d.get("destination",{}).get("branch",{}).get("name")),
 ("updated",d.get("updated_on")),("url",d.get("links",{}).get("html",{}).get("href"))]: print(f"{k:8}: {v}")' ;;
  comments)
    api GET "/pullrequests/${1:?pr-id}/comments?pagelen=100" | python3 -c 'import json,sys
vals=json.load(sys.stdin).get("values",[])
if not vals: print("(no comments yet — bot not run?)")
for c in vals:
  if c.get("deleted"): continue
  i=c.get("inline") or {}; loc=" @%s:%s"%(i.get("path"),i.get("to") or i.get("from")) if i else ""
  print("---- %s%s\n%s\n"%(c.get("user",{}).get("display_name","?"),loc,(c.get("content",{}).get("raw") or "").strip()))' ;;
  comment)
    PR="${1:?pr-id}"; TXT="${2:?text-file}"; [ -f "$TXT" ] || die "no text file: $TXT"
    TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT
    TXT="$TXT" python3 -c 'import json,os; print(json.dumps({"content":{"raw":open(os.environ["TXT"],encoding="utf-8").read()}}))' > "$TMP"
    api POST "/pullrequests/$PR/comments" "$TMP" >/dev/null && echo "✅ comment added to PR $PR" ;;
  merge)
    TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT
    printf '{"merge_strategy":"squash","close_source_branch":true}' > "$TMP"
    OUT="$(api POST "/pullrequests/${1:?pr-id}/merge" "$TMP")"; SHA="$(printf '%s' "$OUT" | json_get merge_commit.hash)"
    [ -n "$SHA" ] || { printf '%s\n' "$OUT" | head -20; die "merge failed"; }
    echo "MERGE_COMMIT=$SHA" ;;
  *) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
