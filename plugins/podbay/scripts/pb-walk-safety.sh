#!/bin/bash
# Proves an app walk left the real installed app alone: the hash and link target of its binary, the PID on its port, and the clipboard (text only).
# Usage: pb-walk-safety.sh snapshot <absolute state file> <real binary> <real port>   (before the walk; never overwrites)
#        pb-walk-safety.sh check <state file>                              (during and after the walk; exit 1 on any change)
#        pb-walk-safety.sh restore-clipboard <state file>                  (puts the saved clipboard back and deletes the saved copy)
# Exit: 0 unchanged or done, 1 something changed or the state file exists, 2 usage.
set -u
usage() { sed -n 3,6p "$0" | sed 's/^# //'; exit 2; }
hash_of() { local h; [ -f "$1" ] && h="$(shasum -a 256 "$1" 2>/dev/null)" && echo "${h%% *}" || echo missing; }
link_of() { [ -L "$1" ] && readlink "$1" || echo none; }
pid_on() { local p; p="$(lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | awk 'NR>1 {print $2; exit}')"; echo "${p:-none}"; }
cmd="${1:-}"; state="${2:-}"
[ -n "$state" ] || usage
case "$cmd" in
  snapshot)
    bin="${3:-}"; port="${4:-}"
    [ -n "$bin" ] && [[ "$port" =~ ^[0-9]+$ ]] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ] || usage
    [ ! -e "$state" ] || { echo "walk-safety: $state exists; use a new file for each walk"; exit 1; }
    ( umask 077; printf 'binary %s %s\nlink %s\nport %s pid %s\n' "$(hash_of "$bin")" "$bin" "$(link_of "$bin")" "$port" "$(pid_on "$port")" > "$state"
      pbpaste > "$state.clip" 2>/dev/null || : > "$state.clip" )
    cat "$state"
    grep -q ' pid none$' "$state" && echo "walk-safety: WARNING: nothing listens on port $port; confirm the real service is not running, or give its real port"
    : ;;
  check)
    [ -f "$state" ] || { echo "walk-safety: no snapshot at $state"; exit 2; }
    l="$(grep '^binary ' "$state")"; l="${l#binary }"; h0="${l%% *}"; bin="${l#* }"
    l0="$(grep '^link ' "$state")"; l0="${l0#link }"
    read -r _ port _ p0 < <(grep '^port ' "$state")
    h1="$(hash_of "$bin")"; l1="$(link_of "$bin")"; p1="$(pid_on "$port")"; bad=0
    [ "$h0" = "$h1" ] || { echo "walk-safety: CHANGED: the real binary changed: $bin ($h0 -> $h1)"; bad=1; }
    [ "$l0" = "$l1" ] || { echo "walk-safety: CHANGED: the real binary was relinked: $bin ($l0 -> $l1)"; bad=1; }
    [ "$p0" = "$p1" ] || { echo "walk-safety: CHANGED: the real service on port $port restarted or stopped (pid $p0 -> $p1)"; bad=1; }
    [ "$bad" = 0 ] && echo "walk-safety: OK: $bin and the service on port $port are as before the walk"
    exit "$bad" ;;
  restore-clipboard)
    [ -f "$state.clip" ] || { echo "walk-safety: no saved clipboard at $state.clip"; exit 2; }
    pbcopy < "$state.clip" && rm -f "$state.clip" && echo "walk-safety: clipboard restored" ;;
  *) usage ;;
esac
