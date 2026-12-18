#!/bin/bash
# Fast lane check for a change (pb-bug-batch fast lane; contract, Rounds): a small change that touches no sensitive path.
# Usage: pb-fast-lane.sh <base> <head> [checkout]   (lines from git diff --numstat <base>...<head>)
# Settings (env, like the kit's other PB_* settings; a team choice, off by default):
#   PB_FAST_LANE_MAX_LINES  most changed lines (added + removed) for the fast lane; unset, empty or 0 = no fast lane.
#   PB_FAST_LANE_DENY       extra path patterns that never take the fast lane, space-separated shell globs, any case
#                           (for example "*/ops/* */net/* *account*"); the sensitive paths of pb-tier.sh always count.
# Prints one line: "fast-lane: yes lines=<n>" or "fast-lane: no reason=<why>".
# Exit 0 yes, 1 no, 2 bad usage or git error.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
[ $# -ge 2 ] || { echo "usage: pb-fast-lane.sh <base> <head> [checkout]" >&2; exit 2; }
base="$1"; head="$2"; co="${3:-.}"
no() { echo "fast-lane: no reason=$1"; exit 1; }
max="${PB_FAST_LANE_MAX_LINES:-}"
case "$max" in ''|0) no off ;; *[!0-9]*) echo "pb-fast-lane: PB_FAST_LANE_MAX_LINES='$max' is not a whole number; no fast lane" >&2; no bad-setting ;; esac
max=$((10#$max)); [ "$max" -gt 0 ] || no off
stat="$(git -C "$co" diff --numstat --no-renames "$base...$head" 2>/dev/null)" || { echo "pb-fast-lane: git diff failed for $base...$head" >&2; exit 2; }
[ -n "$stat" ] || no no-change
lines=0
while IFS=$'\t' read -r a d f; do
  case "$a$d" in *[!0-9]*|'') no "binary:$f" ;; esac
  lines=$((lines + a + d))
done <<< "$stat"
[ "$lines" -le "$max" ] || no "lines=$lines>$max"
tier="$("$HERE/pb-tier.sh" "$base" "$head" "$co")" || exit 2
s="$(printf '%s\n' "$tier" | sed -n 's/^sensitive: //p' | head -1)"
[ -z "$s" ] || no "sensitive:$s"
set -f
for f in $(git -C "$co" diff --name-only --no-renames "$base...$head" | tr '[:upper:]' '[:lower:]'); do
  for p in ${PB_FAST_LANE_DENY:-}; do
    lp="$(printf '%s' "$p" | tr '[:upper:]' '[:lower:]')"
    # shellcheck disable=SC2254
    case "$f" in $lp) no "deny:$f" ;; esac
  done
done
echo "fast-lane: yes lines=$lines"
