#!/bin/bash
# Tests the small helpers: skills/pb-ci/docker-up.sh (start Docker and wait), scripts/pb-shot.sh (window screenshot)
# and skills/pb-verify/ui-window-check.sh (tier 3 real-window check; fake osascript, swift and screencapture, real ffmpeg).
# Usage: test-pb-helpers.sh   (prints ok/FAIL per case and a passed/failed line; exit 1 on any failure)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
UP="$HERE/../skills/pb-ci/docker-up.sh"
SHOT="$HERE/pb-shot.sh"
UIW="$HERE/../skills/pb-verify/ui-window-check.sh"
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); printf 'ok    %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL  %s\n' "$1"; }

# Fake docker and open in a bin folder. docker info succeeds once the file "$D/up" exists;
# the fake open records its arguments and, unless NOSTART=1, creates "$D/up".
B="$D/bin"; mkdir -p "$B"
cat > "$B/docker" <<EOF
#!/bin/bash
[ "\$1" = info ] && [ -f "$D/up" ]
EOF
cat > "$B/open" <<EOF
#!/bin/bash
echo "\$*" >> "$D/open.log"
[ "\${NOSTART:-0}" = 1 ] || touch "$D/up"
EOF
chmod +x "$B/docker" "$B/open"
up() { PATH="$B:/usr/bin:/bin" PBCI_DOCKER_WAIT="${WAIT:-6}" PBCI_DOCKER_POLL=1 bash "$UP" 2>&1; }

touch "$D/up"; rm -f "$D/open.log"
out="$(up)"; rc=$?
[ $rc -eq 0 ] && [ ! -f "$D/open.log" ] && ok "Docker already running: no start, exit 0" || bad "Docker already running: no start, exit 0 (rc=$rc, out: $out)"

rm -f "$D/up" "$D/open.log"
out="$(up)"; rc=$?
[ $rc -eq 0 ] && grep -qx -- '-g -a Docker' "$D/open.log" && ok "Docker not running: starts it with open -a Docker and waits, exit 0" || bad "Docker not running: starts it (rc=$rc, open: $(cat "$D/open.log" 2>/dev/null), out: $out)"
printf '%s' "$out" | grep -q 'starting Docker' && ok "says it is starting Docker" || bad "says it is starting Docker (out: $out)"

rm -f "$D/up" "$D/open.log"
out="$(NOSTART=1 WAIT=2 up)"; rc=$?
[ $rc -eq 4 ] && printf '%s' "$out" | grep -q 'not ready after 2s' && ok "Docker never gets ready: exit 4 after the wait" || bad "Docker never gets ready: exit 4 (rc=$rc, out: $out)"

# Linux: no open command anywhere on PATH (macOS has /usr/bin/open, so use a PATH of the fake bin plus sleep only).
rm -f "$D/up" "$B/open"; ln -s "$(command -v sleep)" "$B/sleep"
out="$(PATH="$B" PBCI_UNAME=Darwin PBCI_DOCKER_WAIT=2 PBCI_DOCKER_POLL=1 /bin/bash "$UP" 2>&1)"; rc=$?
[ $rc -eq 4 ] && printf '%s' "$out" | grep -q "has no .open. command" && ok "a Mac with no open command: exit 4 with a message" || bad "a Mac with no open command: exit 4 (rc=$rc, out: $out)"
out="$(PATH="$B" PBCI_UNAME=Linux PBCI_DOCKER_WAIT=2 PBCI_DOCKER_POLL=1 /bin/bash "$UP" 2>&1)"; rc=$?
[ $rc -eq 4 ] && printf '%s' "$out" | grep -q 'start the Docker daemon' && ok "Linux: exit 4 with the daemon message" || bad "Linux: exit 4 with the daemon message (rc=$rc, out: $out)"

# pb-shot.sh: usage and a process with no window.
out="$(bash "$SHOT" 2>&1)"; rc=$?
[ $rc -eq 2 ] && ok "pb-shot without arguments: usage, exit 2" || bad "pb-shot without arguments: exit 2 (rc=$rc, out: $out)"
out="$(bash "$SHOT" abc "$D/x.png" 2>&1)"; rc=$?
[ $rc -eq 2 ] && ok "pb-shot with a pid that is not a number: exit 2" || bad "pb-shot with a non-number pid: exit 2 (rc=$rc)"
out="$(bash "$SHOT" 999999 "$D/x.png" 2>&1)"; rc=$?
[ $rc -eq 1 ] && [ ! -f "$D/x.png" ] && printf '%s' "$out" | grep -qE 'no on-screen window|swift not found' && ok "pb-shot for a pid with no window: exit 1, no file" || bad "pb-shot for a pid with no window: exit 1 (rc=$rc, out: $out)"

out="$(PBSHOT_UNAME=Linux bash "$SHOT" 1 "$D/x.png" 2>&1)"; rc=$?
[ $rc -eq 1 ] && printf '%s' "$out" | grep -q 'macOS only' && ok "pb-shot on Linux: exit 1, macOS only" || bad "pb-shot on Linux: exit 1 (rc=$rc, out: $out)"

# Linux with an unrelated /bin/open (Debian's openvt link): uname decides, open is never called.
rm -f "$D/up" "$D/open.log"; printf '#!/bin/bash\necho "$*" >> "%s/open.log"\n' "$D" > "$B/open"; chmod +x "$B/open"
out="$(PATH="$B" PBCI_UNAME=Linux PBCI_DOCKER_WAIT=2 PBCI_DOCKER_POLL=1 /bin/bash "$UP" 2>&1)"; rc=$?
[ $rc -eq 4 ] && [ ! -f "$D/open.log" ] && printf '%s' "$out" | grep -q 'not macOS' && ok "Linux with an open command: exit 4, open not called" || bad "Linux with an open command: exit 4, open not called (rc=$rc, out: $out)"

# ui-window-check.sh: fakes in their own bin. The fake osascript keeps the dark mode in "$U/dark";
# with NOCHANGE=1 no "set" applies; with STUCK=1 only the first "set" applies (a restore that does not take). The fake screencapture copies "$U/pic.png".
if command -v ffmpeg >/dev/null 2>&1 && command -v ffprobe >/dev/null 2>&1; then
U="$D/uiw"; UB="$U/bin"; mkdir -p "$UB"
cat > "$UB/osascript" <<EOF
#!/bin/bash
echo "\$*" >> "$U/osa.log"
case "\$*" in
  *"get dark mode"*) cat "$U/dark" ;;
  *"set dark mode to "*) a="\$*"; v="\${a##* }"; [ "\${NOCHANGE:-0}" = 1 ] && exit 0; if [ "\${STUCK:-0}" = 1 ] && [ -f "$U/set-once" ]; then exit 0; fi; touch "$U/set-once"; echo "\$v" > "$U/dark" ;;
esac
EOF
cat > "$UB/swift" <<'EOF'
#!/bin/bash
[ "${4:-}" = pre ] && { [ "${OLDWIN:-0}" = 1 ] && echo 1111; exit 0; }
[ "${NOWIN:-0}" = 1 ] && exit 0
if [ "${3:-0}" -gt 0 ]; then echo 4242; elif [ "${NOTITLE:-0}" != 1 ]; then echo 4242; fi
EOF
printf '#!/bin/bash\nexit 0\n' > "$UB/xcrun"
cat > "$UB/screencapture" <<EOF
#!/bin/bash
[ "\${CAPFAIL:-0}" = 1 ] && { echo "could not create image from window"; exit 1; }
cp "$U/settings.json" "$U/seen.json" 2>/dev/null
cp "$U/pic.png" "\${@: -1}"
EOF
chmod +x "$UB"/*
for t in ffmpeg ffprobe plutil od tr awk sed head tail cat cp mkdir rm sleep mktemp touch ls pkill grep; do ln -sf "$(command -v $t)" "$UB/$t"; done
# Pictures 400x300: a light page with dark bars (the bug) and a light page with light bars; the status bar is pink (the "account").
ffmpeg -v error -f lavfi -i color=c=0xE6E6E6:s=400x300 -vf "drawbox=x=0:y=0:w=400:h=56:color=0x282828:t=fill,drawbox=x=0:y=252:w=400:h=48:color=0x282828:t=fill" -frames:v 1 "$U/bug.png"
ffmpeg -v error -f lavfi -i color=c=0x282828:s=400x300 -frames:v 1 "$U/alldark.png"
ffmpeg -v error -f lavfi -i color=c=0x282828:s=400x300 -vf "drawbox=x=0:y=0:w=400:h=56:color=0xD3D3DB:t=fill,drawbox=x=0:y=252:w=400:h=48:color=0xD3D3DB:t=fill" -frames:v 1 "$U/darkbug.png"
ffmpeg -v error -f lavfi -i color=c=0xE6E6E6:s=400x300 -vf "drawbox=x=0:y=0:w=400:h=56:color=0xD3D3DB:t=fill,drawbox=x=0:y=252:w=400:h=48:color=0xFFC8C8:t=fill" -frames:v 1 "$U/good.png"
uiw() { PATH="$UB:/bin" PBUI_UNAME="${UNAME:-Darwin}" /bin/bash "$UIW" "$@" 2>&1; }
reset_ui() { echo false > "$U/dark"; rm -f "$U/osa.log" "$U/set-once" "$U/seen.json"; printf '{"theme":"dark"}\n' > "$U/settings.json"; rm -rf "$U/out"; }
pix() { ffmpeg -v error -i "$1" -vf "crop=1:1:$2:$3" -f rawvideo -pix_fmt rgb24 - | od -An -tu1 | tr "\n" " " | awk '{print $1, $2, $3}'; }

reset_ui
out="$(uiw --title Pod --out "$U/out")"; rc=$?
[ $rc -eq 3 ] && printf '%s' "$out" | grep -q WARNING && [ ! -f "$U/osa.log" ] && ok "ui-window-check without --yes: warns, exit 3, appearance untouched" || bad "ui-window-check without --yes: exit 3 (rc=$rc, out: $out)"

reset_ui
out="$(uiw --yes --title Pod --out "$U/out" --theme light)"; rc=$?
[ $rc -eq 2 ] && ok "ui-window-check --theme without --settings: exit 2" || bad "ui-window-check --theme without --settings: exit 2 (rc=$rc)"

reset_ui
out="$(UNAME=Linux uiw --yes --title Pod --out "$U/out")"; rc=$?
[ $rc -eq 4 ] && printf '%s' "$out" | grep -q 'macOS only' && ok "ui-window-check on Linux: exit 4" || bad "ui-window-check on Linux: exit 4 (rc=$rc, out: $out)"

reset_ui; cp "$U/bug.png" "$U/pic.png"
out="$(uiw --yes --title Pod --out "$U/out" --theme light --settings "$U/settings.json" --start "touch $U/started" --settle 0)"; rc=$?
[ $rc -eq 1 ] && grep -q '^verdict: FAIL' "$U/out/result.txt" && ok "bars darker than the page in Theme Light: FAIL, exit 1" || bad "bars darker than the page: FAIL (rc=$rc, out: $out)"
[ "$(cat "$U/dark")" = false ] && grep -q 'set dark mode to true' "$U/osa.log" && ok "appearance set to Dark during the check and restored after" || bad "appearance restored (now $(cat "$U/dark"); log: $(cat "$U/osa.log"))"
grep -q '"theme":"light"' "$U/seen.json" 2>/dev/null && ok "theme preset is in the settings file during the capture" || bad "theme preset during the capture (seen: $(cat "$U/seen.json" 2>/dev/null))"
grep -q '"theme":"dark"' "$U/settings.json" && [ -f "$U/started" ] && ok "settings file restored and the start command ran" || bad "settings restored and start ran (settings: $(cat "$U/settings.json"))"

reset_ui; cp "$U/good.png" "$U/pic.png"
out="$(uiw --yes --title Pod --out "$U/out" --theme light --settings "$U/settings.json" --settle 0 --blank 0,0,10,10)"; rc=$?
shot="$(ls "$U"/out/*.png 2>/dev/null | head -1)"
[ $rc -eq 0 ] && grep -q '^verdict: PASS' "$U/out/result.txt" && ok "bars that follow Theme Light: PASS, exit 0" || bad "bars that follow Theme Light: PASS (rc=$rc, out: $out)"
[ -n "$shot" ] && [ "$(pix "$shot" 200 290)" = "0 0 0" ] && [ "$(pix "$shot" 5 5)" = "0 0 0" ] && [ "$(pix "$shot" 200 150)" != "0 0 0" ] && ok "saved picture has the status bar and the extra box blanked" || bad "saved picture blanked (shot=$shot, bottom $(pix "$shot" 200 290), box $(pix "$shot" 5 5))"
[ "$(ls "$U/out" | wc -l | tr -d ' ')" = 2 ] && ok "only the blanked picture and result.txt are saved" || bad "only two files saved ($(ls "$U/out"))"

reset_ui
out="$(CAPFAIL=1 uiw --yes --title Pod --out "$U/out" --settle 0)"; rc=$?
[ $rc -eq 4 ] && [ "$(cat "$U/dark")" = false ] && [ ! -d "$U/out" ] && ok "capture fails: exit 4, appearance restored, nothing saved" || bad "capture fails: exit 4 and restored (rc=$rc, dark=$(cat "$U/dark"), out: $out)"

reset_ui
out="$(NOWIN=1 uiw --yes --title Pod --out "$U/out" --wait 1)"; rc=$?
[ $rc -eq 4 ] && [ "$(cat "$U/dark")" = false ] && printf '%s' "$out" | grep -q 'no on-screen window' && ok "no window: exit 4, appearance restored" || bad "no window: exit 4 and restored (rc=$rc, dark=$(cat "$U/dark"), out: $out)"

reset_ui; cp "$U/good.png" "$U/pic.png"
out="$(STUCK=1 uiw --yes --title Pod --out "$U/out" --settle 0)"; rc=$?
[ $rc -eq 5 ] && printf '%s' "$out" | grep -q 'Tell the user' && ok "a restore that does not take: exit 5 with an error" || bad "a restore that does not take: exit 5 (rc=$rc, out: $out)"
reset_ui; cp "$U/alldark.png" "$U/pic.png"
out="$(uiw --yes --title Pod --out "$U/out" --theme light --settings "$U/settings.json" --settle 0)"; rc=$?
[ $rc -eq 1 ] && grep -q 'page is dark' "$U/out/result.txt" && ok "a preset that did not take (all dark, Theme Light): FAIL, not PASS" || bad "all dark with Theme Light: FAIL (rc=$rc, out: $out)"

reset_ui
out="$(uiw --yes --title Pod --out "$U/out" --blank 1,,2,3)"; rc=$?
[ $rc -eq 2 ] && ok "a --blank box with an empty field: exit 2" || bad "a --blank box with an empty field: exit 2 (rc=$rc)"

reset_ui; cp "$U/good.png" "$U/pic.png"; rm -f "$U/start.pid"
out="$(uiw --yes --title Pod --out "$U/out" --settle 0 --start "echo \$\$ > $U/start.pid; exec sleep 300")"; rc=$?
sp="$(cat "$U/start.pid" 2>/dev/null)"
[ -n "$sp" ] && ! kill -0 "$sp" 2>/dev/null && ok "the window started with --start is stopped at the end" || { bad "the started window is stopped (pid ${sp:-none} still running)"; [ -n "$sp" ] && kill "$sp" 2>/dev/null; }

reset_ui; cp "$U/good.png" "$U/pic.png"; rm -f "$U/gc.pid"
# start -> gc1.sh -> gc2.sh (exec sleep): the sleep is a grandchild of the start shell.
printf '/bin/sh %s/gc2.sh; true\n' "$U" > "$U/gc1.sh"; printf 'echo $$ > %s/gc.pid; exec sleep 300\n' "$U" > "$U/gc2.sh"
out="$(uiw --yes --title Pod --out "$U/out" --settle 0 --start "/bin/sh $U/gc1.sh; true")"; rc=$?
gp="$(cat "$U/gc.pid" 2>/dev/null)"
[ -n "$gp" ] && ! kill -0 "$gp" 2>/dev/null && ok "a grandchild of the --start command is stopped too" || { bad "grandchild stopped (pid ${gp:-none} still running)"; [ -n "$gp" ] && kill "$gp" 2>/dev/null; }

reset_ui; cp "$U/good.png" "$U/pic.png"
out="$(NOCHANGE=1 uiw --yes --title Pod --out "$U/out" --theme light --settings "$U/settings.json" --settle 0)"; rc=$?
[ $rc -eq 4 ] && printf '%s' "$out" | grep -q 'did not change' && [ ! -d "$U/out" ] && grep -q '"theme":"dark"' "$U/settings.json" && ok "appearance change refused: exit 4, no verdict, settings restored" || bad "appearance change refused: exit 4 (rc=$rc, out: $out)"

reset_ui
out="$(uiw --yes --title Pod --out "$U/out" --top 1)"; rc=$?
[ $rc -eq 2 ] && ok "--top below 4 px: exit 2" || bad "--top below 4 px: exit 2 (rc=$rc)"

reset_ui; cp "$U/alldark.png" "$U/pic.png"
out="$(uiw --yes --title Pod --out "$U/out" --appearance light --theme dark --settings "$U/settings.json" --settle 0)"; rc=$?
[ $rc -eq 0 ] && grep -q '^verdict: PASS' "$U/out/result.txt" && grep -q 'set dark mode to false' "$U/osa.log" && ok "Theme Dark on macOS Light, dark bars: PASS" || bad "Theme Dark on macOS Light, dark bars: PASS (rc=$rc, out: $out)"

reset_ui; cp "$U/darkbug.png" "$U/pic.png"
out="$(uiw --yes --title Pod --out "$U/out" --appearance light --theme dark --settings "$U/settings.json" --settle 0)"; rc=$?
[ $rc -eq 1 ] && grep -q 'lighter than the page' "$U/out/result.txt" && ok "Theme Dark on macOS Light, light bars: FAIL" || bad "Theme Dark on macOS Light, light bars: FAIL (rc=$rc, out: $out)"

reset_ui; cp "$U/good.png" "$U/pic.png"
out="$(OLDWIN=1 uiw --yes --title Pod --out "$U/out" --theme light --settings "$U/settings.json" --start "sleep 1" --settle 0)"; rc=$?
[ $rc -eq 4 ] && printf '%s' "$out" | grep -q 'already open' && ! grep -q 'set dark' "$U/osa.log" 2>/dev/null && grep -q '"theme":"dark"' "$U/settings.json" && ok "--start with a matching window already open: exit 4 before any change" || bad "--start with an old window open: exit 4 before any change (rc=$rc, out: $out)"

reset_ui; cp "$U/good.png" "$U/pic.png"
out="$(NOTITLE=1 uiw --yes --title Pod --out "$U/out" --start "sleep 30" --settle 0)"; rc=$?
[ $rc -eq 0 ] && ok "with --start the window is found by its process group, even with titles hidden" || bad "window found by process group with titles hidden (rc=$rc, out: $out)"

reset_ui
out="$(NOTITLE=1 uiw --yes --title Pod --out "$U/out" --wait 1)"; rc=$?
[ $rc -eq 4 ] && printf '%s' "$out" | grep -q 'Screen Recording caveat' && ok "no window by title: the message points to the Screen Recording caveat" || bad "no window by title names the caveat (rc=$rc, out: $out)"

reset_ui
( NOWIN=1 PATH="$UB:/bin" PBUI_UNAME=Darwin /bin/bash "$UIW" --yes --title Pod --out "$U/out" --wait 30 >"$U/term.log" 2>&1; echo $? > "$U/term.rc" ) &
bg=$!; sleep 3; pkill -TERM -f "ui-window-check.sh --yes --title Pod --out $U/out --wait 30"; wait "$bg"
[ "$(cat "$U/term.rc")" = 143 ] && [ "$(cat "$U/dark")" = false ] && ok "TERM during the wait: appearance restored, exit 143" || bad "TERM during the wait (rc=$(cat "$U/term.rc"), dark=$(cat "$U/dark"), log: $(cat "$U/term.log"))"
else
  bad "ui-window-check tests need ffmpeg and ffprobe"
fi

# A docker CLI that hangs: each call is cut at 10 s, so the wait limit holds.
cat > "$B/docker" <<EOF
#!/bin/bash
sleep 60
EOF
chmod +x "$B/docker"; rm -f "$B/open"; printf '#!/bin/bash\nexit 0\n' > "$B/open"; chmod +x "$B/open"
t0=$SECONDS; out="$(PATH="$B:/usr/bin:/bin" PBCI_UNAME=Darwin PBCI_DOCKER_WAIT=1 PBCI_DOCKER_POLL=1 /bin/bash "$UP" 2>&1)"; rc=$?; t=$((SECONDS - t0))
[ $rc -eq 4 ] && [ "$t" -le 30 ] && ok "a hanging docker CLI cannot stretch the wait (exit 4 in ${t}s)" || bad "a hanging docker CLI cannot stretch the wait (rc=$rc, ${t}s, out: $out)"

# ---- pb-review-rounds.sh: the review round limit, review.max_rounds (env PB_REVIEW_MAX_ROUNDS), default 2 ----
RR="$HERE/pb-review-rounds.sh"
rr() { out="$(env -u PB_REVIEW_MAX_ROUNDS "$@" bash "$RR" 2>"$D/rr.err")"; rc=$?; }
rr;                              [ "$out" = 2 ] && [ $rc = 0 ] && [ ! -s "$D/rr.err" ] && ok "rounds: no setting gives the default 2, silently" || bad "rounds: default ($out, rc $rc)"
rr PB_REVIEW_MAX_ROUNDS=4;       [ "$out" = 4 ] && [ $rc = 0 ] && ok "rounds: PB_REVIEW_MAX_ROUNDS=4 gives 4" || bad "rounds: override ($out)"
rr PB_REVIEW_MAX_ROUNDS=1;       [ "$out" = 1 ] && ok "rounds: 1 is allowed" || bad "rounds: 1 ($out)"
for v in 0 -1 abc 2.5 " " 99999; do
  rr PB_REVIEW_MAX_ROUNDS="$v"
  [ "$out" = 2 ] && [ $rc = 0 ] && grep -q 'PB_REVIEW_MAX_ROUNDS' "$D/rr.err" && grep -q 'using 2' "$D/rr.err" && ok "rounds: bad value '$v' falls back to 2 with a warning" || bad "rounds: bad value '$v' ($out, rc $rc, $(cat "$D/rr.err"))"
done

rs() { out="$(env -u PB_REVIEW_STYLE "$@" bash "$RR" --style 2>"$D/rr.err")"; rc=$?; }
rs;                              [ "$out" = classic ] && [ $rc = 0 ] && [ ! -s "$D/rr.err" ] && ok "style: no setting gives classic, silently" || bad "style: default ($out)"
rs PB_REVIEW_STYLE=recheck;      [ "$out" = recheck ] && ok "style: PB_REVIEW_STYLE=recheck gives recheck" || bad "style: recheck ($out)"
rs PB_REVIEW_STYLE=fast;         [ "$out" = classic ] && grep -q 'PB_REVIEW_STYLE' "$D/rr.err" && ok "style: a bad value falls back to classic with a warning" || bad "style: bad value ($out)"

# ---- pb-walk-safety.sh: the real app is untouched by an app walk (binary hash, PID on its port, clipboard) ----
WS="$HERE/pb-walk-safety.sh"; W="$D/walk"; mkdir -p "$W/bin"
printf 'real-v1\n' > "$W/podbay-local"
cat > "$W/bin/lsof" <<EOF
#!/bin/bash
case "\$*" in *-iTCP:7881*|*-iTCP:7999*) ;; *) exit 1;; esac
[ -f "$W/pid" ] && printf 'COMMAND PID USER\npodbay %s me\n' "\$(cat "$W/pid")" && exit 0
exit 1
EOF
cat > "$W/bin/pbpaste" <<EOF
#!/bin/bash
cat "$W/clip" 2>/dev/null
EOF
cat > "$W/bin/pbcopy" <<EOF
#!/bin/bash
cat > "$W/clip"
EOF
chmod +x "$W/bin/"*
ws() { out="$(PATH="$W/bin:$PATH" bash "$WS" "$@" 2>&1)"; rc=$?; }
echo 4242 > "$W/pid"; printf 'my clipboard' > "$W/clip"
[ -f "$WS" ] || bad "pb-walk-safety.sh exists"
ws snapshot "$W/state" "$W/podbay-local" 7881
[ "$rc" = 0 ] && grep -q '^port 7881 pid 4242$' "$W/state" 2>/dev/null && ok "walk safety: snapshot records the PID on the real port" || bad "walk safety: snapshot (rc $rc, $out)"
ws check "$W/state"
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^walk-safety: OK' && ok "walk safety: nothing changed: OK" || bad "walk safety: unchanged check (rc $rc, $out)"
printf 'real-v2\n' > "$W/podbay-local"; ws check "$W/state"
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'program changed' && ok "walk safety: a replaced real binary fails the check" || bad "walk safety: binary change (rc $rc, $out)"
printf 'real-v1\n' > "$W/podbay-local"; echo 5151 > "$W/pid"; ws check "$W/state"
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'restarted' && ok "walk safety: a restarted real service (new PID) fails the check" || bad "walk safety: PID change (rc $rc, $out)"
echo 4242 > "$W/pid"; rm "$W/podbay-local"; ws check "$W/state"
[ "$rc" = 1 ] && ok "walk safety: a removed real binary fails the check" || bad "walk safety: removed binary (rc $rc, $out)"
printf 'real-v1\n' > "$W/podbay-local"
printf 'copied during the walk' > "$W/clip"; ws restore-clipboard "$W/state"
[ "$rc" = 0 ] && [ "$(cat "$W/clip")" = 'my clipboard' ] && ok "walk safety: the saved clipboard is put back" || bad "walk safety: clipboard ($(cat "$W/clip"), rc $rc)"
rm -f "$W/pid"; ws snapshot "$W/state2" "$W/none" 7881
[ "$rc" = 0 ] && grep -q '^port 7881 pid none$' "$W/state2" && grep -q "^binary	missing	" "$W/state2" && ok "walk safety: no real app installed or running is recorded, not an error" || bad "walk safety: nothing installed (rc $rc, $out)"
ws check "$W/state2"; [ "$rc" = 0 ] && ok "... and still nothing after the walk passes" || bad "walk safety: nothing-installed check (rc $rc, $out)"
ws snapshot "$W/state" "$W/podbay-local" 7881; [ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'exists' && ok "walk safety: snapshot never overwrites an earlier one" || bad "walk safety: overwrite (rc $rc, $out)"
ws snapshot "$W/state3" "$W/podbay-local" seven; [ "$rc" = 2 ] && ok "walk safety: a port that is not a number is a usage error" || bad "walk safety: bad port (rc $rc)"
for bp in 0 99999; do ws snapshot "$W/state-p$bp" "$W/podbay-local" $bp; [ "$rc" = 2 ] && ok "walk safety: port $bp is a usage error" || bad "walk safety: port $bp (rc $rc)"; done
echo 4242 > "$W/pid"; ws snapshot "$W/state-other" "$W/podbay-local" 7999; [ "$rc" = 0 ] && grep -q '^port 7999 pid 4242$' "$W/state-other" && ok "walk safety: the PID is read on the port given" || bad "walk safety: port given ($(cat "$W/state-other" 2>/dev/null))"
mkdir -p "$W/My Mac"; printf 'real-v1\n' > "$W/My Mac/podbay-local"; ws snapshot "$W/state-sp" "$W/My Mac/podbay-local" 7881; ws check "$W/state-sp"
[ "$rc" = 0 ] && ok "walk safety: a binary path with a space checks as unchanged" || bad "walk safety: path with a space (rc $rc, $out)"
printf 'real-v1\n' > "$W/build-a"; printf 'real-v1\n' > "$W/build-b"; ln -s "$W/build-a" "$W/link"
ws snapshot "$W/state-ln" "$W/link" 7881; ln -sfn "$W/build-b" "$W/link"; ws check "$W/state-ln"
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'relinked' && ok "walk safety: a relink to a build with the same bytes fails the check" || bad "walk safety: relink (rc $rc, $out)"
printf 'secret' > "$W/clip"; ws snapshot "$W/state-c" "$W/podbay-local" 7881; ws restore-clipboard "$W/state-c"
[ "$rc" = 0 ] && [ ! -e "$W/state-c.clip" ] && ok "walk safety: restore deletes the saved clipboard file" || bad "walk safety: clipboard file left (rc $rc)"
rm -f "$W/pid"; ws snapshot "$W/state-np" "$W/podbay-local" 7881
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q 'WARNING: nothing listens on port 7881' && ok "walk safety: snapshot warns when nothing listens on the real port" || bad "walk safety: no-listener warning (rc $rc, $out)"
echo 4242 > "$W/pid"; ws snapshot "$W/state-st" "$W/podbay-local" 7881; rm -f "$W/pid"; ws check "$W/state-st"
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'pid 4242 -> none' && ok "walk safety: a stopped real service fails the check" || bad "walk safety: stopped service (rc $rc, $out)"
ws check "$W/no-such-state"; [ "$rc" = 2 ] && ok "walk safety: check without a snapshot is a usage error" || bad "walk safety: missing state (rc $rc)"
# The real program is a link into the app bundle: a snapshot records the link and the program it points to, with one clipboard copy.
mkdir -p "$W/App.app/Contents/MacOS"; printf 'app-v1\n' > "$W/App.app/Contents/MacOS/prog"; ln -s "$W/App.app/Contents/MacOS/prog" "$W/realbin"
echo 4242 > "$W/pid"; printf 'clip-once' > "$W/clip"; ws snapshot "$W/state-b" "$W/realbin" 7881
[ "$rc" = 0 ] && [ "$(grep -c "^binary	" "$W/state-b")" = 2 ] && grep -q "	$(cd "$W" && pwd -P)/App.app/Contents/MacOS/prog$" "$W/state-b" && ok "walk safety: a linked program is snapshot with the program it points to" || bad "walk safety: link target not recorded ($(cat "$W/state-b" 2>/dev/null))"
[ "$(ls "$W"/state-b* | wc -l | tr -d ' ')" = 2 ] && ok "walk safety: ... with one clipboard copy" || bad "walk safety: clipboard copies ($(ls "$W"/state-b*))"
printf 'app-v2\n' > "$W/App.app/Contents/MacOS/prog"; ws check "$W/state-b"
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q "CHANGED: .*App.app/Contents/MacOS/prog" && ok "walk safety: a replaced program inside the bundle fails the check" || bad "walk safety: bundle program change (rc $rc, $out)"
printf 'app-v1\n' > "$W/App.app/Contents/MacOS/prog"; printf 'other\n' > "$W/other-bin"; ws snapshot "$W/state-m" "$W/podbay-local" 7881 "$W/other-bin"
printf 'other-2\n' > "$W/other-bin"; ws check "$W/state-m"
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'other-bin' && ok "walk safety: extra programs after the port are snapshot too" || bad "walk safety: extra binary (rc $rc, $out)"
# path-check: the walk machines must reach the stand-ins, never the real tools.
FB="$W/fakebin"; RB="$W/realtools"; mkdir -p "$FB" "$RB"
for t in claude gh glab tailscale; do printf '#!/bin/sh\necho real\n' > "$RB/$t"; printf '#!/bin/sh\necho fake\n' > "$FB/$t"; done; chmod +x "$FB"/* "$RB"/*
ws path-check "$FB" "$FB:$RB:/usr/bin:/bin" claude gh glab tailscale
[ "$rc" = 0 ] && ok "walk safety: path-check passes when every tool resolves to a stand-in" || bad "walk safety: path-check good PATH (rc $rc, $out)"
ws path-check "$FB" "$RB:$FB:/usr/bin:/bin" claude gh glab tailscale
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q "REFUSED: claude resolves to $(cd "$RB" && pwd -P)/claude" && ok "walk safety: path-check refuses a real tool before the stand-ins on PATH" || bad "walk safety: path-check real first (rc $rc, $out)"
rm "$FB/glab"; ws path-check "$FB" "$FB:$RB" glab
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'REFUSED: glab' && ok "walk safety: path-check refuses a real tool with no stand-in" || bad "walk safety: path-check missing stand-in (rc $rc, $out)"
ws path-check "$FB" "$FB:/usr/bin" glab; [ "$rc" = 0 ] && ok "walk safety: a tool found nowhere on PATH is fine" || bad "walk safety: path-check absent tool (rc $rc, $out)"
printf '#!/bin/sh\nexec /Applications/Tailscale.app/Contents/MacOS/Tailscale "$@"\n' > "$FB/tailscale"
ws path-check "$FB" "$FB:$RB" tailscale
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'REFUSED: stand-in tailscale calls a real tool' && ok "walk safety: path-check refuses a stand-in that calls the real tool" || bad "walk safety: stand-in exec real (rc $rc, $out)"
for form in 'exec ~/.local/bin/claude "$@"' 'exec "$HOME/.local/bin/claude" "$@"' 'exec ${REAL}/claude "$@"' 'command -p claude "$@"' 'env -i claude "$@"'; do
  printf '#!/bin/sh\n%s\n' "$form" > "$FB/claude"; ws path-check "$FB" "$FB:$RB" claude
  [ "$rc" = 1 ] && ok "walk safety: path-check refuses a stand-in that runs: $form" || bad "walk safety: missed real call: $form (rc $rc)"
done
for form in '/usr/bin/env claude "$@"' 'PATH=/opt/real:$PATH claude "$@"' 'echo "x #"; /opt/real/claude "$@"'; do
  printf '#!/bin/sh\n%s\n' "$form" > "$FB/claude"; ws path-check "$FB" "$FB:$RB" claude
  [ "$rc" = 1 ] && ok "walk safety: path-check refuses a stand-in that runs: $form" || bad "walk safety: missed real call: $form (rc $rc)"
done
printf '#!/bin/sh\necho fake\n' > "$FB/claude"; ws path-check "$FB" "$FB:$RB" claude
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q 'OK: no real tool on this PATH for claude' && ok "walk safety: path-check OK names the tools" || bad "walk safety: path-check OK text ($out)"
ws snapshot "relative-state" "$W/podbay-local" 7881; [ "$rc" = 2 ] && ok "walk safety: a relative state file is a usage error" || bad "walk safety: relative state (rc $rc)"
ws snapshot "$W/state-rel" "podbay-local" 7881; [ "$rc" = 2 ] && printf '%s' "$out" | grep -q 'absolute' && ok "walk safety: a relative program path is refused" || bad "walk safety: relative program (rc $rc, $out)"
printf '#!/bin/sh\n# the real one is /usr/local/bin/claude\ncat /work/claude/state.json\ncat /x/claude.md\n' > "$FB/claude"; ws path-check "$FB" "$FB:$RB" claude
[ "$rc" = 0 ] && ok "walk safety: a comment, a folder or a file named like the tool is not a real call" || bad "walk safety: path-check false positive (rc $rc, $out)"
rm "$FB/claude"; ln -s "$RB/claude" "$FB/claude"; ws path-check "$FB" "$FB:$RB" claude
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'REFUSED: stand-in claude is a link' && ok "walk safety: path-check refuses a stand-in that is a link to a real tool" || bad "walk safety: symlink stand-in (rc $rc, $out)"
rm "$FB/claude"; printf '#!/bin/sh\necho fake\n' > "$FB/claude"; chmod +x "$FB/claude"
# home-check: never the real home folder.
RH="$W/realhome"; TH="$W/throwaway"; mkdir -p "$RH" "$TH"
hc() { out="$(PB_WALK_REAL_HOME="$RH" bash "$WS" home-check "$@" 2>&1)"; rc=$?; }
# check --restarted-ok: the real-app walk may restart the service; it must run again, with the same program.
RS="$W/rstate"; ws snapshot "$RS" "$W/podbay-local" 7881
printf '5151\n' > "$W/pid"; ws check "$RS" --restarted-ok
[ "$rc" = 0 ] && ok "walk safety: check --restarted-ok accepts a new PID on the port" || bad "walk safety: restarted ok (rc $rc, $out)"
ws check "$RS"; [ "$rc" = 1 ] && ok "walk safety: plain check still refuses a new PID" || bad "walk safety: plain check new pid (rc $rc)"
rm -f "$W/pid"; ws check "$RS" --restarted-ok
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'not running' && ok "walk safety: check --restarted-ok refuses a stopped service" || bad "walk safety: restarted-ok stopped (rc $rc, $out)"
rm -f "$W/pid"; RS2="$W/rstate2"; ws snapshot "$RS2" "$W/podbay-local" 7881
printf '6161\n' > "$W/pid"; ws check "$RS2" --restarted-ok
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'did not run before' && ok "walk safety: check --restarted-ok refuses a service that did not run before the walk" || bad "walk safety: restarted-ok started (rc $rc, $out)"
# The form of the program: a link must stay a link to the same target; a byte-identical copy in its place is a change.
mkdir -p "$W/app/bin"; printf 'prog v1\n' > "$W/app/bin/prog"; ln -s "$W/app/bin/prog" "$W/lprog"
printf '4242\n' > "$W/pid"; ws snapshot "$W/fstate" "$W/lprog" 7881
rm "$W/lprog"; cp "$W/app/bin/prog" "$W/lprog"; ws check "$W/fstate" --restarted-ok
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'relinked' && ok "walk safety: a copy in place of the link is a change of form" || bad "walk safety: copy for link (rc $rc, $out)"
rm "$W/lprog"; ln -s "$W/app/bin/prog" "$W/lprog"; ws check "$W/fstate" --restarted-ok
[ "$rc" = 0 ] && ok "walk safety: the same link back passes" || bad "walk safety: link restored (rc $rc, $out)"
# Not installed is a state: nothing there before, nothing there after.
rm -f "$W/pid"; ws snapshot "$W/nstate" "$W/none-prog" 7881 "$W/none.plist"
[ "$rc" = 0 ] && grep -q "missing	none	$W/none.plist" "$W/nstate" && ok "walk safety: a program and plist that are not installed are recorded as missing" || bad "walk safety: not installed snapshot (rc $rc, $out)"
ws check "$W/nstate" --restarted-ok; [ "$rc" = 0 ] && ok "walk safety: not installed before and after passes" || bad "walk safety: not installed after (rc $rc, $out)"
printf 'x\n' > "$W/none-prog"; ws check "$W/nstate" --restarted-ok
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'none-prog' && ok "walk safety: a program left installed after the walk is a change" || bad "walk safety: left installed (rc $rc, $out)"
rm -f "$W/none-prog"
printf '4242\n' > "$W/pid"; ws check "$RS" --bogus; [ "$rc" = 2 ] && ok "walk safety: check with an unknown option is a usage error" || bad "walk safety: check option (rc $rc)"
hc "$TH"; [ "$rc" = 0 ] && ok "walk safety: home-check passes a throw-away home" || bad "walk safety: home-check throw-away (rc $rc, $out)"
hc "$RH"; [ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'REFUSED' && ok "walk safety: home-check refuses the real home folder" || bad "walk safety: home-check real (rc $rc)"
ln -s "$RH" "$W/homelink"; hc "$W/homelink"; [ "$rc" = 1 ] && ok "walk safety: home-check refuses a link to the real home" || bad "walk safety: home-check link (rc $rc)"
hc "$W/nohome"; [ "$rc" = 2 ] && ok "walk safety: home-check of a missing folder is an error" || bad "walk safety: home-check missing (rc $rc)"
ws snapshot "$W/no-such-dir/state" "$W/podbay-local" 7881; [ "$rc" = 2 ] && printf '%s' "$out" | grep -q 'no folder' && ok "walk safety: snapshot into a missing folder says so" || bad "walk safety: snapshot missing folder (rc $rc, $out)"
ws path-check "$FB" "" claude; [ "$rc" = 2 ] && ok "walk safety: path-check without a PATH is a usage error" || bad "walk safety: path-check usage (rc $rc)"
# bundle-check: the walk's app must not share the installed app's bundle id (and so its login service).
mk_app() { mkdir -p "$1/Contents"; plutil -create xml1 "$1/Contents/Info.plist"; plutil -insert CFBundleIdentifier -string "$2" "$1/Contents/Info.plist"; }
mk_app "$W/Walk.app" com.example.app-local-w; mk_app "$W/Installed.app" com.example.app-local; mk_app "$W/Same.app" com.example.app-local
ws bundle-check "$W/Walk.app" "$W/Installed.app"; [ "$rc" = 0 ] && ok "walk safety: bundle-check passes a variant with its own bundle id" || bad "walk safety: bundle-check variant (rc $rc, $out)"
ws bundle-check "$W/Same.app" "$W/Installed.app"; [ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'REFUSED' && ok "walk safety: bundle-check refuses the installed app's bundle id" || bad "walk safety: bundle-check same id (rc $rc, $out)"
ws bundle-check "$W/Walk.app" "$W/NotInstalled.app"; [ "$rc" = 0 ] && ok "walk safety: bundle-check passes when nothing is installed" || bad "walk safety: bundle-check nothing installed (rc $rc)"
ws bundle-check "$W/Missing.app" "$W/Installed.app"; [ "$rc" = 2 ] && ok "walk safety: bundle-check without a bundle id in the walk app is an error" || bad "walk safety: bundle-check missing walk app (rc $rc)"
ws bogus; [ "$rc" = 2 ] && ok "walk safety: an unknown command is a usage error" || bad "walk safety: unknown command (rc $rc)"

# pb-isolated-review.sh: the reviewer is its own headless claude process on Opus (fake claude).
IR="$HERE/pb-isolated-review.sh"; R="$D/ir"; mkdir -p "$R/bin"
cat > "$R/bin/claude" <<FAKE
#!/bin/bash
printf '%s\n' "\$@" > "$R/args"
printf '%s' "\${CLAUDE_CODE_SUBAGENT_MODEL-unset}" > "$R/env"
printf '%s' "\$HOME" > "$R/home"
printf '%s %s' "\${CLAUDE_CODE_DISABLE_AUTO_MEMORY-}" "\${PB_ROLE_OFF-}" > "$R/quiet"
printf '{"type":"assistant","parent_tool_use_id":null,"message":{"model":"%s"}}\n' "\${FAKE_MODEL:-claude-opus-9-9}"
printf '{"type":"result","is_error":%s,"result":"THE REPORT"}\n' "\${FAKE_ERR:-false}"
FAKE
chmod +x "$R/bin/claude"
printf 'change: 12\n' > "$R/in"
[ -x "$IR" ] && ok "isolated review: the script is executable" || bad "isolated review: not executable"
ir() { rm -f "$R/out"; out="$(PATH="$R/bin:$PATH" CLAUDE_CODE_SUBAGENT_MODEL=sonnet bash "$IR" "$@" 2>&1)"; rc=$?; }
ir "$R/in" "$R/out"
[ $rc = 0 ] && grep -q 'THE REPORT' "$R/out" && ok "isolated review: saves the report" || bad "isolated review: saves the report (rc $rc, $out)"
grep -qx 'Model that ran: claude-opus-9-9' "$R/out" 2>/dev/null && ok "isolated review: report states the model that ran" || bad "isolated review: model line"
[ "$(cat "$R/env" 2>/dev/null)" = unset ] && ok "isolated review: CLAUDE_CODE_SUBAGENT_MODEL is unset" || bad "isolated review: env"
[ "$(cat "$R/home" 2>/dev/null)" = "$HOME" ] && ok "isolated review: claude keeps the real HOME" || bad "isolated review: HOME"
a="$(tr '\n' ' ' < "$R/args" 2>/dev/null)"
case "$a" in *"--model opus "*"--permission-mode auto "*"--permission-prompts none "*"--tools Bash,Read,Grep,Glob "*) ok "isolated review: Opus, auto mode, no prompts, no edit tools";; *) bad "isolated review: flags ($a)";; esac
grep -q 'change: 12' "$R/args" 2>/dev/null && grep -q 'CARGO_HOME=/' "$R/args" && grep -q 'RUSTUP_HOME=/' "$R/args" && ok "isolated review: prompt holds the inputs and the real cargo and rustup homes" || bad "isolated review: prompt"
grep -qx -- '--strict-mcp-config' "$R/args" 2>/dev/null && ok "isolated review: no MCP servers" || bad "isolated review: MCP"
grep -qx 'mcp__\*' "$R/args" 2>/dev/null && ok "isolated review: plugin MCP tools are denied" || bad "isolated review: plugin MCP"
[ "$(cat "$R/quiet" 2>/dev/null)" = "1 1" ] && ok "isolated review: no auto memory and no role file" || bad "isolated review: memory or role"
printf 'old\n' > "$R/old"; PATH="$R/bin:$PATH" FAKE_ERR=true bash "$IR" "$R/in" "$R/old" >/dev/null 2>&1
[ ! -f "$R/old" ] && ok "isolated review: a failed run leaves no older report" || bad "isolated review: older report stays"
FAKE_MODEL=claude-sonnet-9 ir "$R/in" "$R/out"
[ $rc = 1 ] && grep -q 'DOES NOT COUNT' "$R/out" && ok "isolated review: another model does not count" || bad "isolated review: sonnet (rc $rc)"
FAKE_ERR=true ir "$R/in" "$R/out"
[ $rc = 2 ] && [ ! -f "$R/out" ] && ok "isolated review: a failed run writes no report" || bad "isolated review: error (rc $rc)"
ir "$R/in" "$R/in"; [ $rc = 2 ] && grep -q 'change: 12' "$R/in" && ok "isolated review: input and report must be different files" || bad "isolated review: same path (rc $rc)"
ir "$R/missing" "$R/out"; [ $rc = 2 ] && ok "isolated review: missing input file is an error" || bad "isolated review: missing input (rc $rc)"

echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
