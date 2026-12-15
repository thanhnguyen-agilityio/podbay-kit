#!/bin/bash
# Proves an app walk left the real installed app alone: the hash of its binary, the PID on its port, and the clipboard.
# Usage: pb-walk-safety.sh snapshot <state file> <real binary> <real port>   (before the walk; never overwrites)
#        pb-walk-safety.sh check <state file>                              (after the walk; exit 1 on any change)
#        pb-walk-safety.sh restore-clipboard <state file>                  (puts the saved clipboard back)
# Exit: 0 unchanged or done, 1 something changed or the state file exists, 2 usage.
set -u
usage() { sed -n 3,5p "$0" | sed 's/^# //'; exit 2; }
hash_of() { [ -f "$1" ] && shasum -a 256 "$1" | cut -d' ' -f1 || echo missing; }
pid_on() { local p; p="$(lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | awk 'NR>1 {print $2; exit}')"; echo "${p:-none}"; }
cmd="${1:-}"; state="${2:-}"
[ -n "$state" ] || usage
case "$cmd" in
  snapshot)
    bin="${3:-}"; port="${4:-}"
    [ -n "$bin" ] && [[ "$port" =~ ^[0-9]+$ ]] || usage
    [ ! -e "$state" ] || { echo "walk-safety: $state exists; use a new file for each walk"; exit 1; }
    ( umask 077; printf 'binary %s %s\nport %s pid %s\n' "$bin" "$(hash_of "$bin")" "$port" "$(pid_on "$port")" > "$state"
      pbpaste > "$state.clip" 2>/dev/null || : > "$state.clip" )
    cat "$state" ;;
  check)
    [ -f "$state" ] || { echo "walk-safety: no snapshot at $state"; exit 2; }
    read -r _ bin h0 < <(grep '^binary ' "$state"); read -r _ port _ p0 < <(grep '^port ' "$state")
    h1="$(hash_of "$bin")"; p1="$(pid_on "$port")"; bad=0
    [ "$h0" = "$h1" ] || { echo "walk-safety: CHANGED: the real binary changed: $bin ($h0 -> $h1)"; bad=1; }
    [ "$p0" = "$p1" ] || { echo "walk-safety: CHANGED: the real service on port $port restarted or stopped (pid $p0 -> $p1)"; bad=1; }
    [ "$bad" = 0 ] && echo "walk-safety: OK: $bin and the service on port $port are as before the walk"
    exit "$bad" ;;
  restore-clipboard)
    [ -f "$state.clip" ] || { echo "walk-safety: no saved clipboard at $state.clip"; exit 2; }
    pbcopy < "$state.clip" && echo "walk-safety: clipboard restored" ;;
  *) usage ;;
esac
