#!/bin/bash
# Tests pb-upload.sh with a temp HOME, a throwaway git repo and a fake curl (through the PB_UPLOAD_TEST seam).
# The fake curl records its argv, stdin and environment, writes a body to the --output file and prints a status.
# Knobs: FAKE_STATUS (default 201), FAKE_BODY (default: a GitLab-like answer for the uploaded name), FAKE_EXIT.
# Usage: test-pb-upload.sh   (prints PASS/FAIL per case and an "N pass, M fail" line; exit 1 on any failure)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
UP="$HERE/pb-upload.sh"
D="$(mktemp -d)"; D="$(cd -P "$D" && pwd -P)"; trap 'rm -rf "$D"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); printf 'PASS  %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL  %s\n' "$1"; }
TOKEN=FAKE-TOKEN-0000
HOSTNAME_OK=gitlab.example.test

# Fake curl.
B="$D/bin"; mkdir -p "$B"
cat > "$B/curl" <<EOF
#!/bin/bash
printf '%s\n' "\$@" > "$D/curl.argv"
env > "$D/curl.env"
cat > "$D/curl.stdin"
out=""; prev=""
for a in "\$@"; do [ "\$prev" = --output ] && out="\$a"; prev="\$a"; done
name="\$(sed -n 's|^form = "file=@[^;]*;filename=\([^"]*\)"\$|\1|p' "$D/curl.stdin")"
if [ -n "\${FAKE_BODY:-}" ]; then body="\$FAKE_BODY"
else body='{"alt":"x","url":"/uploads/0123abcd/'"\$name"'","markdown":"!['"\$name"'](/uploads/0123abcd/'"\$name"')"}'; fi
[ -n "\$out" ] && printf '%s' "\$body" > "\$out"
[ "\${FAKE_EXIT:-0}" = 0 ] || exit "\$FAKE_EXIT"
printf '%s' "\${FAKE_STATUS:-201}"
EOF
chmod +x "$B/curl"

# Home with the host and token files.
H="$D/home"; mkdir -p "$H/.config"
reset_home() {
  rm -f "$H/.config/pb-upload-host" "$H/.config/pb-upload-token"
  printf '%s\n' "$HOSTNAME_OK" > "$H/.config/pb-upload-host"; chmod 600 "$H/.config/pb-upload-host"
  printf '%s\n' "$TOKEN" > "$H/.config/pb-upload-token"; chmod 600 "$H/.config/pb-upload-token"
}
reset_home
mkdir -p "$D/tmp"
tmp_clean() { [ -z "$(ls -A "$D/tmp")" ]; }

# Repo with pictures in .podbay/.
R="$D/repo"; git init -q "$R"; git -C "$R" remote add origin "https://$HOSTNAME_OK/grp/proj.git"
P="$R/.podbay"; mkdir -p "$P"
# Minimal valid pictures: header, a little body, trailer.
png_head() { printf '\x89PNG\r\n\x1a\n\0\0\0\rIHDR'; }
png_tail() { printf '\0\0\0\0IEND\xaeB`\x82'; }
jpg_head() { printf '\xff\xd8\xff\xe0\0\x10JFIF'; }
jpg_tail() { printf '\xff\xd9'; }
gif_head() { printf 'GIF89a\1\0\1\0'; }
gif_tail() { printf ';'; }
{ png_head; png_tail; } > "$P/a.png"
{ jpg_head; jpg_tail; } > "$P/b.jpg"
{ jpg_head; jpg_tail; } > "$P/c.JPEG"
{ gif_head; gif_tail; } > "$P/d.gif"
# Bad ones: text appended after a valid picture, and a valid header with no trailer.
{ png_head; png_tail; printf 'appended text\n'; } > "$P/app.png"
{ jpg_head; jpg_tail; printf 'appended text\n'; } > "$P/app.jpg"
{ gif_head; gif_tail; printf 'appended text\n'; } > "$P/app.gif"
{ png_head; printf 'body'; } > "$P/notrail.png"
{ jpg_head; printf 'body'; } > "$P/notrail.jpg"
{ gif_head; printf 'body'; } > "$P/notrail.gif"
cp "$P/a.png" "$P/my shot.png"
cp "$P/a.png" "$P/q'uote.png"
cp "$P/a.png" "$P/semi;colon.png"
cp "$P/a.png" "$R/outside.png"
ln -s "$P/a.png" "$P/link.png"
printf 'hello\n' > "$P/notes.txt"
printf '<svg xmlns="http://www.w3.org/2000/svg"/>' > "$P/pic.svg"
printf 'just text, not a picture\n' > "$P/fake.png"
printf '\x89PNG\r\n\x1a\n' > "$P/big.png"; dd if=/dev/zero of="$P/big.png" bs=1 count=1 seek=$((5*1024*1024)) conv=notrunc 2>/dev/null
mkdir -p "$D/elsewhere"; cp "$P/a.png" "$D/elsewhere/e.png"; ln -s "$D/elsewhere" "$P/sub"
N="$D/norepo"; mkdir -p "$N/.podbay"; cp "$P/a.png" "$N/.podbay/a.png"

# run <dir> args... : runs the script in <dir>; sets rc, out, err.
run() {
  local dir="$1"; shift
  rm -f "$D/curl.argv" "$D/curl.stdin" "$D/curl.env"
  (cd "$dir" && HOME="$H" TMPDIR="$D/tmp" PB_UPLOAD_TEST=1 PB_UPLOAD_TEST_PATH="$B:$PATH" bash "$UP" "$@" > "$D/out" 2> "$D/err"); rc=$?
  out="$(cat "$D/out")"; err="$(cat "$D/err")"
}
no_token_out() { ! grep -qF "$TOKEN" "$D/out" "$D/err"; }
# refused <name> <stderr pattern>: exit 1, one stderr line starting pb-upload:, matching the pattern, empty stdout, no token.
refused() {
  local lines; lines="$(wc -l < "$D/err" | tr -d ' ')"
  if [ "$rc" = 1 ] && [ -z "$out" ] && [ "$lines" = 1 ] && printf '%s' "$err" | grep -q '^pb-upload: ' \
     && printf '%s' "$err" | grep -qiE "$2" && no_token_out; then ok "$1"; else bad "$1 (rc=$rc, out: $out, err: $err)"; fi
}
curl_not_called() { [ ! -e "$D/curl.argv" ]; }

# Happy path for each type.
for f in a.png b.jpg c.JPEG d.gif; do
  run "$R" ".podbay/$f"
  [ $rc = 0 ] && [ "$out" = "![$f](/uploads/0123abcd/$f)" ] && [ -z "$err" ] && ok "upload $f prints exactly the markdown" || bad "upload $f (rc=$rc, out: $out, err: $err)"
done

# Token only in the stdin config.
run "$R" .podbay/a.png
grep -qxF "header = \"PRIVATE-TOKEN: $TOKEN\"" "$D/curl.stdin" 2>/dev/null && ok "token is in the curl config on stdin" || bad "token in the curl config on stdin"
grep -qF "$TOKEN" "$D/curl.argv" 2>/dev/null && bad "token is not in curl argv" || ok "token is not in curl argv"
grep -qF "$TOKEN" "$D/curl.env" 2>/dev/null && bad "token is not in curl environment" || ok "token is not in curl environment"
grep -qxF -- '--config' "$D/curl.argv" && grep -qxF -- '-' "$D/curl.argv" && ok "curl reads its config from stdin" || bad "curl reads --config -"
grep -qxF -- '--proto' "$D/curl.argv" && grep -qxF -- '=https' "$D/curl.argv" && grep -qxF -- '--max-time' "$D/curl.argv" && ok "curl gets --proto =https and --max-time" || bad "curl --proto/--max-time ($(tr '\n' ' ' < "$D/curl.argv"))"
grep -qE -- '^(-v|--verbose|--trace.*)$' "$D/curl.argv" && bad "no verbose or trace" || ok "no verbose or trace"
grep -qxF "url = \"https://$HOSTNAME_OK/api/v4/projects/grp%2Fproj/uploads\"" "$D/curl.stdin" && ok "URL is host-file host plus encoded project" || bad "URL ($(grep url "$D/curl.stdin"))"
[ "$(sed -n 1p "$D/curl.argv")" = "-q" ] && ok "curl's first argument is -q (ignores ~/.curlrc)" || bad "curl argv[1] is -q ($(sed -n 1p "$D/curl.argv"))"
grep -qE "^form = \"file=@$D/tmp/pb-upload\.[A-Za-z0-9]+/up\.png;filename=a\.png\"\$" "$D/curl.stdin" && ok "form names the private copy and keeps the original file name" || bad "form ($(grep form "$D/curl.stdin"))"
tmpout="$(sed -n '/^--output$/{n;p;}' "$D/curl.argv")"
[ -n "$tmpout" ] && [ ! -e "$tmpout" ] && [ ! -e "$(dirname "$tmpout")" ] && tmp_clean && ok "temp output dir removed" || bad "temp output dir removed ($tmpout)"

# Explicit project.
run "$R" .podbay/a.png 1234
[ $rc = 0 ] && grep -qxF "url = \"https://$HOSTNAME_OK/api/v4/projects/1234/uploads\"" "$D/curl.stdin" && ok "explicit numeric project" || bad "explicit numeric project (rc=$rc, err: $err)"
run "$R" .podbay/a.png team/sub.group/my-app
[ $rc = 0 ] && grep -qxF "url = \"https://$HOSTNAME_OK/api/v4/projects/team%2Fsub.group%2Fmy-app/uploads\"" "$D/curl.stdin" && ok "explicit path project" || bad "explicit path project (rc=$rc, err: $err)"
run "$R" .podbay/a.png 'grp/a b'; refused "explicit project with a space refused" 'project'
run "$R" .podbay/a.png 'grp/../x'; refused "explicit project with .. refused" 'project'
run "$R" .podbay/a.png -x; refused "leading-dash project refused" 'usage|option|argument'

# Remote shapes.
for rem in "ssh://git@$HOSTNAME_OK:2222/grp/proj.git" "git@$HOSTNAME_OK:grp/proj.git" "https://$HOSTNAME_OK/grp/proj/" "https://GITLAB.example.test/grp/proj"; do
  git -C "$R" remote set-url origin "$rem"
  run "$R" .podbay/a.png
  [ $rc = 0 ] && grep -qxF "url = \"https://$HOSTNAME_OK/api/v4/projects/grp%2Fproj/uploads\"" "$D/curl.stdin" && ok "remote $rem parses" || bad "remote $rem (rc=$rc, err: $err)"
done
git -C "$R" remote set-url origin "https://other.example.test/grp/proj.git"
run "$R" .podbay/a.png; refused "remote host differs from host file" 'not the configured GitLab host'
curl_not_called && ok "curl not called for another host" || bad "curl not called for another host"
run "$R" .podbay/a.png 77
[ $rc = 0 ] && grep -qxF "url = \"https://$HOSTNAME_OK/api/v4/projects/77/uploads\"" "$D/curl.stdin" && ok "explicit project still goes to host-file host" || bad "explicit project with other remote (rc=$rc, err: $err)"
git -C "$R" remote set-url origin "https://$HOSTNAME_OK/grp/proj.git"

# Host and token files.
rm -f "$H/.config/pb-upload-host"; run "$R" .podbay/a.png; refused "host file missing names pb-upload-host" 'pb-upload-host'; reset_home
rm -f "$H/.config/pb-upload-token"; run "$R" .podbay/a.png; refused "token file missing names pb-upload-token" 'pb-upload-token'; reset_home
chmod 644 "$H/.config/pb-upload-host"; run "$R" .podbay/a.png; refused "host file mode 644 refused" 'pb-upload-host'
printf '%s' "$err" | grep -qF "$HOSTNAME_OK" && bad "host error does not print the host" || ok "host error does not print the host"; reset_home
chmod 644 "$H/.config/pb-upload-token"; run "$R" .podbay/a.png; refused "token file mode 644 refused" 'pb-upload-token'; reset_home
printf 'FAKE-TOKEN 0000\n' > "$H/.config/pb-upload-token"; run "$R" .podbay/a.png; refused "token with a space refused" 'pb-upload-token'; reset_home
printf '%s\n%s\n' "$TOKEN" "$TOKEN" > "$H/.config/pb-upload-token"; run "$R" .podbay/a.png; refused "token with two lines refused" 'pb-upload-token'; reset_home
: > "$H/.config/pb-upload-token"; run "$R" .podbay/a.png; refused "empty token refused" 'pb-upload-token'; reset_home
printf 'FAKE-TOKEN\t0000\n' > "$H/.config/pb-upload-token"; run "$R" .podbay/a.png; refused "token with a tab refused" 'pb-upload-token'; reset_home
printf 'gitlab.example.test/x\n' > "$H/.config/pb-upload-host"; run "$R" .podbay/a.png; refused "host with a slash refused" 'pb-upload-host'; reset_home
printf 'a\nb\n' > "$H/.config/pb-upload-host"; run "$R" .podbay/a.png; refused "host with two lines refused" 'pb-upload-host'; reset_home
rm -f "$H/.config/pb-upload-token"; mkdir "$H/.config/pb-upload-token"; run "$R" .podbay/a.png; refused "token path that is a directory refused" 'pb-upload-token'; rmdir "$H/.config/pb-upload-token"; reset_home
printf '%s\n' "$TOKEN" > "$D/realtok"; chmod 600 "$D/realtok"; rm -f "$H/.config/pb-upload-token"; ln -s "$D/realtok" "$H/.config/pb-upload-token"
run "$R" .podbay/a.png; refused "token file that is a symlink refused" 'pb-upload-token'; rm -f "$H/.config/pb-upload-token"; reset_home

# File rules.
run "$R" outside.png; refused "file outside .podbay/ refused" 'outside'
run "$R" .podbay/link.png; refused "symlink to a good png refused" 'symlink'
run "$R" .podbay/sub/e.png; refused "symlinked directory component refused" 'outside'
run "$N" .podbay/a.png; refused "outside a git repo refused" 'repo'
run "$R" .podbay/notes.txt; refused ".txt refused" 'type'
run "$R" .podbay/pic.svg; refused ".svg refused" 'type'
run "$R" .podbay/fake.png; refused "text renamed .png refused" 'not a picture'
for e in png jpg gif; do
  run "$R" ".podbay/app.$e"; refused "$e with text appended refused by upload" 'not a picture'
  curl_not_called && ok "$e appended: curl not called" || bad "$e appended: curl not called"
  run "$R" ".podbay/notrail.$e"; refused "$e with a header but no trailer refused by upload" 'not a picture'
done
tmp_clean && ok "no temp dir left after refused pictures" || bad "temp dir left after refused pictures"
run "$R" .podbay/big.png; refused "file over 5 MB refused" 'big'
run "$R" .podbay/missing.png; refused "missing file refused" 'not a regular file|missing|no such'
run "$R" ".podbay/my shot.png"
[ $rc = 0 ] && [ "$out" = "![my shot.png](/uploads/0123abcd/my shot.png)" ] && grep -qF 'filename=my shot.png"' "$D/curl.stdin" && ok "path with a space accepted" || bad "path with a space (rc=$rc, out: $out, err: $err)"
run "$R" ".podbay/q'uote.png"; refused "path with a quote refused" 'character'
run "$R" ".podbay/semi;colon.png"; refused "path with a semicolon refused" 'character'
run "$R" "$P/a.png"
[ $rc = 0 ] && ok "absolute path inside .podbay/ accepted" || bad "absolute path (rc=$rc, err: $err)"

# Arguments.
run "$R"; refused "0 args refused" 'usage'
run "$R" .podbay/a.png 1 2; refused "3 args refused" 'usage'
run "$R" -v .podbay/a.png; refused "leading-dash arg refused" 'usage|option'
run "$R" --check; refused "--check without a file refused" 'usage'
run "$R" --check .podbay/a.png extra; refused "--check with 2 files refused" 'usage'

# HTTP and answer errors.
for code in 400 500; do
  FAKE_STATUS=$code FAKE_BODY='{"message":"SECRET-BODY-TEXT"}' run "$R" .podbay/a.png
  [ $rc = 1 ] && [ -z "$out" ] && [ "$err" = "pb-upload: HTTP $code" ] && no_token_out && ok "HTTP $code prints only the code" || bad "HTTP $code (rc=$rc, out: $out, err: $err)"
done
FAKE_EXIT=7 run "$R" .podbay/a.png; refused "curl failure reports its exit" 'curl failed \(exit 7\)'
FAKE_BODY='{"markdown":"![x](https://evil.example/x.png)"}' run "$R" .podbay/a.png; refused "bad markdown shape refused" 'unexpected answer'
FAKE_BODY='{"markdown":"![x](/uploads/0123/x.png)\n![y](/uploads/0123/y.png)"}' run "$R" .podbay/a.png; refused "two-line markdown refused" 'unexpected answer'
FAKE_BODY='not json' run "$R" .podbay/a.png; refused "body that is not JSON refused" 'unexpected answer'

# --check: no token, no host, no network.
rm -f "$H/.config/pb-upload-host" "$H/.config/pb-upload-token"
run "$R" --check .podbay/a.png
[ $rc = 0 ] && [ -z "$err" ] && curl_not_called && ok "--check ok without token/host, curl not called" || bad "--check ok (rc=$rc, err: $err)"
run "$R" --check .podbay/fake.png; refused "--check refuses a renamed text file" 'not a picture'
curl_not_called && ok "--check refuse: curl not called" || bad "--check refuse: curl not called"
run "$R" --check outside.png; refused "--check refuses outside .podbay/" 'outside'
for e in png jpg gif; do
  run "$R" --check ".podbay/app.$e"; refused "--check refuses $e with text appended" 'not a picture'
  run "$R" --check ".podbay/notrail.$e"; refused "--check refuses $e with no trailer" 'not a picture'
done
reset_home

# Failure paths leave no temp dir.
FAKE_STATUS=500 run "$R" .podbay/a.png; tmp_clean && ok "no temp dir left after an HTTP error" || bad "temp dir left after an HTTP error"
FAKE_EXIT=7 run "$R" .podbay/a.png; tmp_clean && ok "no temp dir left after a curl failure" || bad "temp dir left after a curl failure"

# Pinned PATH: a fake curl first on the inherited PATH is not used unless PB_UPLOAD_TEST=1 and PB_UPLOAD_TEST_PATH is set.
# The real curl then runs against a host that cannot resolve; only the fake's call log and stdout are checked.
printf 'host.invalid\n' > "$H/.config/pb-upload-host"; chmod 600 "$H/.config/pb-upload-host"
nopath() { # nopath <name> [env assignments...]
  local name="$1"; shift
  rm -f "$D/curl.argv" "$D/curl.stdin" "$D/curl.env"
  (cd "$R" && env HOME="$H" TMPDIR="$D/tmp" PATH="$B:$PATH" PB_UPLOAD_TEST_PATH="$B:$PATH" "$@" bash "$UP" .podbay/a.png 1234 > "$D/out" 2> "$D/err")
  [ ! -e "$D/curl.argv" ] && [ ! -s "$D/out" ] && ok "$name" || bad "$name (fake curl ran or stdout not empty)"
}
nopath "fake curl on PATH is not called without PB_UPLOAD_TEST" PB_UPLOAD_TEST=
nopath "PB_UPLOAD_TEST_PATH is ignored when PB_UPLOAD_TEST=0" PB_UPLOAD_TEST=0
nopath "PB_UPLOAD_TEST_PATH is ignored when PB_UPLOAD_TEST=yes" PB_UPLOAD_TEST=yes
nopath "PB_UPLOAD_TEST=1 with an empty PB_UPLOAD_TEST_PATH does not use the fake" PB_UPLOAD_TEST=1 PB_UPLOAD_TEST_PATH=
reset_home

echo "$pass pass, $fail fail"
[ "$fail" -eq 0 ]
