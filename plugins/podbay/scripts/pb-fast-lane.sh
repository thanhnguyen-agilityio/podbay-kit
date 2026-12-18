#!/bin/bash
# Fast lane check for a change (pb-bug-batch fast lane; contract, Rounds): a small change that touches no sensitive path.
# Usage: pb-fast-lane.sh <base> <head> [checkout]   (lines from git diff --numstat <base>...<head>)
# Settings (env, like the kit's other PB_* settings; a team choice, off by default):
#   PB_FAST_LANE_MAX_LINES  most changed lines (added + removed) for the fast lane, at most 200; unset, empty or 0 = no fast lane.
#   PB_FAST_LANE_DENY       more path patterns that never take the fast lane, space-separated shell globs, any case.
# Never in the fast lane: the sensitive paths of pb-tier.sh and the built-in list below (ops, networking, mesh, accounts,
# auth); the setting only adds to them.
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
[ "$max" -le 200 ] || { echo "pb-fast-lane: PB_FAST_LANE_MAX_LINES=$max is capped at 200" >&2; max=200; }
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
builtin='ops/* */ops/* *ops.rs *net/* *network* *mesh* *account* *auth*'
set -f
while IFS= read -r -d '' f; do
  lf="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
  for p in $builtin ${PB_FAST_LANE_DENY:-}; do
    lp="$(printf '%s' "$p" | tr '[:upper:]' '[:lower:]')"
    # shellcheck disable=SC2254
    case "$lf" in $lp) no "deny:$f" ;; esac
  done
done < <(git -C "$co" diff -z --name-only --no-renames "$base...$head")
echo "fast-lane: yes lines=$lines"
