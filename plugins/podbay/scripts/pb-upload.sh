#!/bin/bash
# Upload one picture from <repo>/.podbay/ to GitLab and print the markdown the API returns.
# Usage: pb-upload.sh <file> [project]   (project: numeric id or group/name; default: from the origin remote)
#        pb-upload.sh --check <file>     (file rules only: no token, no host, no network)
# Example (run it alone, one file per command, literal path): bash <plugin>/scripts/pb-upload.sh .podbay/shots/login.png group/project
# Reads the host from ~/.config/pb-upload-host and the token from ~/.config/pb-upload-token (one line each, mode 600,
# owned by you). The token goes to curl only through its config on stdin: never argv, environment, temp files or output.
# Every error is one line on stderr starting "pb-upload: ", exit 1, nothing on stdout.
set -u
set +x
export LC_ALL=C
# Pin PATH so a planted git, curl or python3 earlier in the caller's PATH is never run.
# Test seam only: PB_UPLOAD_TEST=1 together with a non-empty PB_UPLOAD_TEST_PATH replaces it.
if [ "${PB_UPLOAD_TEST:-}" = 1 ] && [ -n "${PB_UPLOAD_TEST_PATH:-}" ]; then
  PATH="$PB_UPLOAD_TEST_PATH"; CURL=curl
else
  PATH=/usr/bin:/bin:/usr/sbin:/sbin
  if [ -x /usr/bin/curl ]; then CURL=/usr/bin/curl
  elif [ -x /bin/curl ]; then CURL=/bin/curl
  else CURL=""
  fi
fi
export PATH
TMP=""
trap 'rm -rf "$TMP"' EXIT
trap 'exit 1' HUP INT TERM

die() { printf 'pb-upload: %s\n' "$1" >&2; exit 1; }
usage() { die "usage: pb-upload.sh <file> [project] | pb-upload.sh --check <file>; example, alone, one file per command: bash <plugin>/scripts/pb-upload.sh .podbay/shots/login.png group/project"; }

# picture_check <file> <ext>: size, magic bytes and trailer of a .png .jpg .jpeg or .gif.
picture_check() {
  local f="$1" ext="$2" sz hex tail
  sz="$(wc -c < "$f" | tr -d ' ')"
  case "$sz" in ''|*[!0-9]*) die "cannot read the file size" ;; esac
  [ "$sz" -le 5242880 ] || die "file too big (over 5 MB)"
  hex="$(head -c 8 "$f" | od -An -tx1 | tr -d ' \n')"
  tail="$(tail -c 12 "$f" | od -An -tx1 | tr -d ' \n')"
  case "$ext" in
    png) [ "$hex" = 89504e470d0a1a0a ] && [ "$tail" = 0000000049454e44ae426082 ] ;;
    jpg|jpeg) case "$hex" in ffd8ff*) ;; *) false ;; esac && case "$tail" in *ffd9) true ;; *) false ;; esac ;;
    gif) case "$hex" in 47494638*) ;; *) false ;; esac && case "$tail" in *3b) true ;; *) false ;; esac ;;
  esac || die "not a picture (its bytes do not match .$ext)"
}

PHYS=""; EXT=""; BASE=""
# check_file <path>: the file rules; sets PHYS (physical path), EXT and BASE.
check_file() {
  local f="$1" ext base dir top
  case "$f" in ''|*[!A-Za-z0-9._/\ -]*) die "the path has a character outside [A-Za-z0-9._/ -]" ;; esac
  base="${f##*/}"
  ext="$(printf '%s' "${base##*.}" | tr '[:upper:]' '[:lower:]')"
  case "$base" in *.*) ;; *) ext="" ;; esac
  case "$ext" in png|jpg|jpeg|gif) ;; *) die "bad type (only .png .jpg .jpeg .gif)" ;; esac
  [ -L "$f" ] && die "the file is a symlink"
  [ -f "$f" ] || die "not a regular file (missing?)"
  top="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$top" ] || die "not in a git repo"
  top="$(cd -P -- "$top" 2>/dev/null && pwd -P)" || die "not in a git repo"
  case "$f" in */*) dir="${f%/*}"; [ -n "$dir" ] || dir="/" ;; *) dir="." ;; esac
  dir="$(cd -P -- "$dir" 2>/dev/null && pwd -P)" || die "cannot resolve the file's folder"
  PHYS="${dir%/}/$base"
  case "$PHYS" in "$top/.podbay/"*) ;; *) die "the file is outside <repo>/.podbay/" ;; esac
  case "$PHYS" in *[!A-Za-z0-9._/\ -]*) die "the physical path has a character outside [A-Za-z0-9._/ -]" ;; esac
  [ -L "$PHYS" ] && die "the file is a symlink"
  [ -f "$PHYS" ] || die "not a regular file"
  picture_check "$PHYS" "$ext"
  EXT="$ext"; BASE="$base"
}

# mode_owner <file>: "<octal mode> <uid>"; GNU stat first (Linux), then BSD stat (macOS).
mode_owner() {
  local s
  s="$(stat -c '%a %u' "$1" 2>/dev/null)"
  case "$s" in [0-7]*' '[0-9]*) ;; *) s="$(stat -f '%Lp %u' "$1" 2>/dev/null)" ;; esac
  printf '%s' "$s"
}

LINE=""
# read_secret <file> <name>: checks the file and reads its one line into LINE (never printed).
read_secret() {
  local f="$1" n="$2" lines sz
  [ -L "$f" ] && die "$n is a symlink (want a regular file)"
  [ -e "$f" ] || die "$n is missing (create ~/.config/$n, mode 600)"
  [ -f "$f" ] || die "$n is not a regular file"
  [ "$(mode_owner "$f")" = "600 $(id -u)" ] || die "$n must be mode 600 and owned by you"
  lines="$(wc -l < "$f" | tr -d ' ')"; sz="$(wc -c < "$f" | tr -d ' ')"
  LINE=""; IFS= read -r LINE < "$f"
  case "$lines" in
    0) [ "$sz" = "${#LINE}" ] ;;
    1) [ "$sz" = "$((${#LINE} + 1))" ] ;;
    *) false ;;
  esac || die "$n must hold exactly one line"
  case "$LINE" in ''|*[![:graph:]]*) die "$n must be one line with no spaces or control characters" ;; esac
}

valid_project() {
  local p="$1"
  [[ "$p" =~ ^[0-9]+$ ]] && return 0
  [[ "$p" =~ ^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+$ ]] || return 1
  case "/$p/" in */./*|*/../*) return 1 ;; esac
  return 0
}

# Arguments.
if [ $# -ge 1 ] && [ "$1" = --check ]; then
  [ $# -eq 2 ] || usage
  case "$2" in -*) usage ;; esac
  check_file "$2"
  exit 0
fi
case $# in 1|2) ;; *) usage ;; esac
for a in "$@"; do case "$a" in -*) die "options are not allowed; usage: pb-upload.sh <file> [project] | pb-upload.sh --check <file>" ;; esac; done

check_file "$1"

# One private copy: the checks run again on it and curl sends only the copy (the original can change under us).
TMP="$(mktemp -d "${TMPDIR:-/tmp}/pb-upload.XXXXXX")" || die "cannot make a temp folder"
chmod 700 "$TMP" || die "cannot protect the temp folder"
case "$TMP" in ''|*[!A-Za-z0-9._/\ -]*) die "the temp folder path has a character outside [A-Za-z0-9._/ -]" ;; esac
COPY="$TMP/up.$EXT"
cp -- "$PHYS" "$COPY" || die "cannot copy the file"
[ -f "$COPY" ] && [ ! -L "$COPY" ] || die "cannot copy the file"
picture_check "$COPY" "$EXT"

CFG="$HOME/.config"
read_secret "$CFG/pb-upload-host" pb-upload-host; HOST="$LINE"
case "$HOST" in *[!A-Za-z0-9.-]*) die "pb-upload-host must hold a host name only" ;; esac
HOST_LC="$(printf '%s' "$HOST" | tr '[:upper:]' '[:lower:]')"

if [ $# -eq 2 ]; then
  PROJ="$2"
  valid_project "$PROJ" || die "bad project (want a numeric id or group/name)"
else
  url="$(git remote get-url origin 2>/dev/null)" || die "no origin remote (give the project as argument 2)"
  case "$url" in
    https://*/*) rest="${url#https://}"; hp="${rest%%/*}"; path="${rest#*/}" ;;
    ssh://*/*)   rest="${url#ssh://}";   hp="${rest%%/*}"; path="${rest#*/}" ;;
    *://*)       die "origin remote scheme not supported (give the project as argument 2)" ;;
    *@*:*)       rest="${url#*@}"; hp="${url%%:*}"; path="${rest#*:}" ;;
    *)           die "cannot read the origin remote (give the project as argument 2)" ;;
  esac
  rhost="${hp##*@}"; rhost="${rhost%%:*}"
  [ "$(printf '%s' "$rhost" | tr '[:upper:]' '[:lower:]')" = "$HOST_LC" ] || die "remote is not the configured GitLab host"
  while [ "${path%/}" != "$path" ]; do path="${path%/}"; done
  path="${path%.git}"
  while [ "${path%/}" != "$path" ]; do path="${path%/}"; done
  valid_project "$path" || die "cannot read the project from the origin remote (give it as argument 2)"
  PROJ="$path"
fi
ENC="${PROJ//\//%2F}"

read_secret "$CFG/pb-upload-token" pb-upload-token
TOK="${LINE//\\/\\\\}"; TOK="${TOK//\"/\\\"}"; LINE=""

[ -n "$CURL" ] || die "curl not found"

# printf is a builtin: the config (with the token) only travels through the pipe to curl's stdin.
code="$(set -o pipefail
  printf 'header = "PRIVATE-TOKEN: %s"\nurl = "https://%s/api/v4/projects/%s/uploads"\nform = "file=@%s;filename=%s"\n' \
    "$TOK" "$HOST" "$ENC" "$COPY" "$BASE" \
  | "$CURL" -q --config - --silent --show-error --proto =https --max-time 60 \
      --output "$TMP/body" --write-out '%{http_code}' 2>/dev/null)"
rc=$?
TOK=""
[ $rc -eq 0 ] || die "curl failed (exit $rc)"
case "$code" in
  2[0-9][0-9]) ;;
  [0-9][0-9][0-9]) die "HTTP $code" ;;
  *) die "HTTP ?" ;;
esac

md="$(python3 -I -c '
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(1)
m = d.get("markdown") if isinstance(d, dict) else None
if not isinstance(m, str):
    sys.exit(1)
sys.stdout.write(m)
' "$TMP/body" 2>/dev/null)" || die "unexpected answer"
re='^!\[[^]]*\]\(/uploads/[0-9a-f]+/[^)]+\)$'
case "$md" in *$'\n'*|*$'\r'*) die "unexpected answer" ;; esac
[[ "$md" =~ $re ]] || die "unexpected answer"
printf '%s\n' "$md"
