#!/usr/bin/env bash
# Static checks for the core's own shell scripts. Run before committing a change to gate/, hooks/, bin/, pr/.
cd "$(dirname "$0")/.." || exit 2
rc=0
for f in gate/*.sh gate/packs/*.sh bin/sdlc hooks/scripts/*.sh pr/*.sh tools/*.sh; do
  bash -n "$f" || { echo "SYNTAX  $f"; rc=1; }
done
# bash 3.2 (macOS) reads a non-ASCII byte right after $name as part of the name; with set -u that aborts silently.
# perl, not grep -P: macOS grep has no -P, and the check then passed without running.
if perl -ne 'if (/\$\{?[A-Za-z_][A-Za-z0-9_]*\}?[^\x00-\x7F]/) { print "$ARGV:$.:$_"; $bad = 1 } close ARGV if eof; END { exit($bad ? 0 : 1) }' \
     gate/*.sh gate/packs/*.sh bin/sdlc hooks/scripts/*.sh pr/*.sh tools/*.sh; then
  echo "^ variable directly followed by a non-ASCII character: use \${name} or an ASCII separator"; rc=1
fi
[ "$rc" = 0 ] && echo "shell checks ok"
exit $rc
