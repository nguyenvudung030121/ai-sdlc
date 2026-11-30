# Decision log — what the user approved, what the agent decided on its own, and what it left for the user (ask), per branch.
# Sourced by bin/sdlc, the gate, e2e.sh, testdb.sh, night.sh.
# ai-sdlc/decisions.log (local, next to the config), one line each:  <YYYY-MM-DD HH:MM>|<branch>|<user|agent|ask>|<what>|<why>
# `sdlc log` shows this branch's lines; the hand-off and the night report list them, so nothing decided along the way is silent.
decision_log() { # <user|agent|ask> <what> [why — default $SDLC_REASON]
  local root br; root="$(git rev-parse --show-toplevel 2>/dev/null)" || return 0
  [ -d "$root/ai-sdlc" ] || return 0
  br="$(git -C "$root" rev-parse --abbrev-ref HEAD 2>/dev/null)"
  printf '%s|%s|%s|%s|%s\n' "$(date '+%Y-%m-%d %H:%M')" "$br" "$1" \
    "$(printf '%s' "$2" | tr '|\n' '/ ')" "$(printf '%s' "${3:-${SDLC_REASON:-}}" | tr '|\n' '/ ')" >> "$root/ai-sdlc/decisions.log"
}
decision_show() { # [all] → this branch's decisions (or every branch's), oldest first
  local root br f; root="$(git rev-parse --show-toplevel 2>/dev/null)" || return 0
  f="$root/ai-sdlc/decisions.log"; [ -f "$f" ] || { echo "no decisions logged yet"; return 0; }
  br="$(git -C "$root" rev-parse --abbrev-ref HEAD 2>/dev/null)"
  awk -F'|' -v b="$br" -v all="${1:-}" 'all == "all" || $2 == b {
      n++; printf "%s  %-5s  %s%s%s\n", $1, $3, (all == "all" ? $2 ": " : ""), $4, ($5 != "" ? " — " $5 : "") }
    END { if (!n) print "no decisions logged on " (all == "all" ? "any branch" : b) }' "$f"
}
