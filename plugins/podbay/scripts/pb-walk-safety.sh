#!/bin/bash
# Keeps an app walk away from the real installed app and the real tools.
# Usage: pb-walk-safety.sh snapshot <absolute state file> <real program> <real port> [<more programs>...]
#            (before the walk; never overwrites; a program that is a link is recorded with the program it points to; one clipboard copy, text only)
#        pb-walk-safety.sh check <state file> [--restarted-ok]      (during and after the walk; exit 1 on any change;
#            --restarted-ok: after a real-app walk restored the service, a new PID is fine, a stopped service is not)
#        pb-walk-safety.sh restore-clipboard <state file>           (puts the saved clipboard back and deletes the saved copy)
#        pb-walk-safety.sh path-check <stand-in folder> <PATH of the walk machines> <tool>...
#            (exit 1 when a tool resolves outside the stand-in folder, or a stand-in calls a real tool by path)
#            (it sees only the PATH it is given, not the PATH of the app's login service or tools called by absolute path)
#        pb-walk-safety.sh bundle-check <walk app> <installed app>  (exit 1 when both have the same bundle id)
#        pb-walk-safety.sh home-check <home folder for a build, setup or install step>
#            (exit 1 when it is the real home folder, a link to it, or holds a keychain)
# Exit: 0 unchanged or done, 1 something changed or refused, 2 usage.
set -u
usage() { sed -n 3,14p "$0" | sed 's/^# //'; exit 2; }
hash_of() { local h; [ -f "$1" ] && h="$(shasum -a 256 "$1" 2>/dev/null)" && echo "${h%% *}" || echo missing; }
link_of() { [ -L "$1" ] && readlink "$1" || echo none; }
pid_on() { local p; p="$(lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | awk 'NR>1 {print $2; exit}')"; echo "${p:-none}"; }
real_of() { local d; [ -L "$1" ] || return 0; d="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || return 0; ( cd "$d" && python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1" ); }
bundle_id() { plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist" 2>/dev/null; }
cmd="${1:-}"
case "$cmd" in
  snapshot)
    state="${2:-}"; bin="${3:-}"; port="${4:-}"
    [ -n "$state" ] && [ -n "$bin" ] && [[ "$port" =~ ^[0-9]+$ ]] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ] || usage
    case "$state" in /*) ;; *) usage ;; esac
    for p in "$bin" "${@:5}"; do case "$p" in /*) ;; *) echo "walk-safety: give an absolute program path, not $p"; exit 2 ;; esac; done
    [ -d "$(dirname "$state")" ] || { echo "walk-safety: no folder $(dirname "$state") for the state file"; exit 2; }
    [ ! -e "$state" ] || { echo "walk-safety: $state exists; use a new file for each walk"; exit 1; }
    shift 4; progs=("$bin" "$@"); seen=""
    ( umask 077
      for p in "${progs[@]}"; do
        for q in "$p" "$(real_of "$p")"; do
          [ -n "$q" ] || continue
          case "$seen" in *"|$q|"*) continue;; esac; seen="$seen|$q|"
          printf 'binary\t%s\t%s\t%s\n' "$(hash_of "$q")" "$(link_of "$q")" "$q"
        done
      done > "$state"
      printf 'port %s pid %s\n' "$port" "$(pid_on "$port")" >> "$state"
      pbpaste > "$state.clip" 2>/dev/null || : > "$state.clip" )
    cat "$state"
    grep -q ' pid none$' "$state" && echo "walk-safety: WARNING: nothing listens on port $port; confirm the real service is not running, or give its real port"
    : ;;
  check)
    state="${2:-}"; [ -n "$state" ] || usage
    restarted=0; case "${3:-}" in "") ;; --restarted-ok) restarted=1 ;; *) usage ;; esac
    [ -f "$state" ] || { echo "walk-safety: no snapshot at $state"; exit 2; }
    bad=0
    while IFS=$'\t' read -r _ h0 l0 bin; do
      h1="$(hash_of "$bin")"; l1="$(link_of "$bin")"
      [ "$h0" = "$h1" ] || { echo "walk-safety: CHANGED: the real program changed: $bin ($h0 -> $h1)"; bad=1; }
      [ "$l0" = "$l1" ] || { echo "walk-safety: CHANGED: the real program was relinked: $bin ($l0 -> $l1)"; bad=1; }
    done < <(grep $'^binary\t' "$state")
    read -r _ port _ p0 < <(grep '^port ' "$state")
    p1="$(pid_on "$port")"
    if [ "$restarted" = 1 ]; then
      if [ "$p1" = none ] && [ "$p0" != none ]; then echo "walk-safety: CHANGED: the real service on port $port is not running (it ran with pid $p0 before the walk)"; bad=1; fi
      if [ "$p1" != none ] && [ "$p0" = none ]; then echo "walk-safety: CHANGED: the real service on port $port runs (pid $p1), but it did not run before the walk"; bad=1; fi
    else
      [ "$p0" = "$p1" ] || { echo "walk-safety: CHANGED: the real service on port $port restarted or stopped (pid $p0 -> $p1)"; bad=1; }
    fi
    [ "$bad" = 0 ] && echo "walk-safety: OK: the real programs and the service on port $port are as before the walk"
    exit "$bad" ;;
  restore-clipboard)
    state="${2:-}"; [ -n "$state" ] || usage
    [ -f "$state.clip" ] || { echo "walk-safety: no saved clipboard at $state.clip"; exit 2; }
    pbcopy < "$state.clip" && rm -f "$state.clip" && echo "walk-safety: clipboard restored" ;;
  path-check)
    fb="${2:-}"; wpath="${3:-}"
    [ -n "$fb" ] && [ -d "$fb" ] && [ -n "$wpath" ] && [ $# -ge 4 ] || usage
    fb="$(cd "$fb" && pwd -P)"; shift 3; bad=0
    for t in "$@"; do
      found=""
      IFS=: read -r -a dirs <<< "$wpath"
      for d in "${dirs[@]}"; do
        [ -n "$d" ] && [ -x "$d/$t" ] && [ ! -d "$d/$t" ] && { found="$(cd "$d" && pwd -P)/$t"; break; }
      done
      if [ -n "$found" ] && [ "$(dirname "$found")" != "$fb" ]; then
        echo "walk-safety: REFUSED: $t resolves to $found, not to a stand-in in $fb"; bad=1
      fi
      if [ -L "$fb/$t" ]; then
        echo "walk-safety: REFUSED: stand-in $t is a link to $(readlink "$fb/$t"); a stand-in must be a file of its own"; bad=1
      elif [ -f "$fb/$t" ]; then
        body="$(sed -e '/^[[:space:]]*#/d' "$fb/$t")"
        bypath="(^|[[:space:]\"'=(;&|])(~|\\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?)?(/[^[:space:]\"';&|]*)?/$t([[:space:]\"';&|)]|\$)"
        byname="(^|[[:space:];&|(])([^[:space:]]*/)?(command[[:space:]]+-p|PATH=[^[:space:]]*|env([[:space:]]+-[A-Za-z]+)*([[:space:]]+[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*)*)[[:space:]]+$t([[:space:]]|\$)"
        if printf '%s\n' "$body" | grep -Eiq "$bypath" || printf '%s\n' "$body" | grep -Eq "$byname"; then
          echo "walk-safety: REFUSED: stand-in $t calls a real tool by its path"; bad=1
        fi
      fi
    done
    [ "$bad" = 0 ] && echo "walk-safety: OK: no real tool on this PATH for $*; each resolves to a stand-in in $fb or to nothing"
    exit "$bad" ;;
  bundle-check)
    wapp="${2:-}"; iapp="${3:-}"; [ -n "$wapp" ] && [ -n "$iapp" ] || usage
    w="$(bundle_id "$wapp")"; [ -n "$w" ] || { echo "walk-safety: no bundle id in $wapp"; exit 2; }
    i="$(bundle_id "$iapp")"
    if [ -n "$i" ] && [ "$w" = "$i" ]; then
      echo "walk-safety: REFUSED: $wapp has the installed app's bundle id $w; build a variant of its own"; exit 1
    fi
    echo "walk-safety: OK: $wapp ($w) is not the installed app (${i:-none installed})" ;;
  home-check)
    h="${2:-}"; [ -n "$h" ] || usage
    [ -d "$h" ] || { echo "walk-safety: no folder $h"; exit 2; }
    real="${PB_WALK_REAL_HOME:-$(python3 -c 'import os,pwd; print(pwd.getpwuid(os.getuid()).pw_dir)')}"
    hp="$(cd "$h" && pwd -P)"; rp="$(cd "$real" 2>/dev/null && pwd -P)"
    if [ -n "$rp" ] && [ "$hp" = "$rp" ]; then
      echo "walk-safety: REFUSED: $h is the real home folder; set HOME to a throw-away folder for every build, setup and install step"; exit 1
    fi
    if [ -d "$hp/Library/Keychains" ]; then
      echo "walk-safety: REFUSED: $h holds a keychain, so it is a real user's home; use a new empty folder"; exit 1
    fi
    echo "walk-safety: OK: $h is a throw-away home, not the real one ($rp)" ;;
  *) usage ;;
esac
