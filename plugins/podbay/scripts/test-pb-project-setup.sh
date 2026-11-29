#!/bin/bash
# Tests pb-project-setup.py with a fake podbay-dev, gh, glab and claude on PATH, in a temp dir (fake HOME).
# Usage: test-pb-project-setup.sh   (prints ok/FAIL per case and an "N pass, M fail" line; exit 1 on any failure)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PS="$HERE/pb-project-setup.py"
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT
D="$(cd "$D" && pwd -P)"
pass=0; fail=0
ok()  { pass=$((pass+1)); printf 'ok    %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL  %s\n' "$1"; }
# py <code> [args]: run python with the script's functions as `m`; the args are sys.argv[2:]
py() { local code="$1"; shift; python3 -c 'import importlib.util,sys,json
s=importlib.util.spec_from_file_location("m",sys.argv[1]); m=importlib.util.module_from_spec(s); s.loader.exec_module(m)
'"$code" "$PS" "$@"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got: $2 / want: $3)"; fi; }

# ---- pure functions
eq "machine filter: no 'on' means every machine" "$(py 'print(len(m.for_machine([{"n":1},{"n":2,"on":["M2"]}],"Mac-mini")))')" "1"
eq "machine filter: exact case only" "$(py 'print(len(m.for_machine([{"on":["M2"]}],"m2")))')" "0"
eq "machine filter: listed machine matches" "$(py 'print(len(m.for_machine([{"on":["M2","x"]}],"M2")))')" "1"
eq "next free ws: none exist" "$(py 'print(m.next_free_ws([]))')" "src-01"
eq "next free ws: fills a gap" "$(py 'print(m.next_free_ws(["src","src-01","src-03"]))')" "src-02"
eq "next free ws: after the last" "$(py 'print(m.next_free_ws(["src-01","src-02"]))')" "src-03"
MAP='# Role map
- `~/p/a/src/app` = orchestrator
- `~/p/a/src-01/app` = supervisor @M2
- `~/q/other` = supervisor @Mac-mini
- `~/p/b` = kit @M2
Notes: keep this text.
'
eq "role map: other machine lines kept, plain and own lines replaced, text kept" "$(py '
print(m.rewrite_role_map(sys.argv[2],"M2",{"orchestrator","supervisor"},["- `~/p/a/src/app` = orchestrator @M2","- `~/p/a/src-02/app` = supervisor @M2"]),end="")' "$MAP")" '# Role map
- `~/p/a/src/app` = orchestrator @M2
- `~/p/a/src-02/app` = supervisor @M2
- `~/q/other` = supervisor @Mac-mini
- `~/p/b` = kit @M2
Notes: keep this text.'
eq "role map: rewriting twice changes nothing more" "$(py '
e=["- `~/p/a/src/app` = orchestrator @M2"]
a=m.rewrite_role_map(sys.argv[2],"M2",{"orchestrator"},e); b=m.rewrite_role_map(a,"M2",{"orchestrator"},e); print(a==b)' "$MAP")" "True"
eq "role map: new line goes after the last map line when none was dropped" "$(py '
print(m.rewrite_role_map("# T\n- `~/x` = a @B\nend\n","M2",{"k"},["- `~/y` = k @M2"]),end="")')" '# T
- `~/x` = a @B
- `~/y` = k @M2
end'
eq "mapped ws: finds the src-NN mapped to the role on this machine" "$(py '
print(m.mapped_ws(sys.argv[2],"M2","supervisor","/h/p/a","app","/h"))' "$(printf -- '- `~/p/a/src-01/app` = supervisor @M2\n')")" "src-01"
eq "mapped ws: another machine's line is not reused" "$(py '
print(m.mapped_ws(sys.argv[2],"M2","supervisor","/h/p/a","app","/h"))' "$(printf -- '- `~/p/a/src-01/app` = supervisor @Mac-mini\n')")" "None"
GOOD='{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src","role":"x"}]}'
eq "valid manifest: no errors" "$(py 'print(m.validate_manifest(json.loads(sys.argv[2])))' "$GOOD")" "[]"
for c in 'bad forge|{"project":"p","repos":[{"name":"r","forge":"svn","source":"o/r","branch":"main"}]}' \
         'no repos|{"project":"p","repos":[]}' \
         'session repo unknown|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"zz","ws":"src","role":"x"}]}' \
         'bad ws|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"../x","role":"x"}]}' \
         'role_map without a notes repo|{"project":"p","role_map":"roles/map.md","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}]}' \
         'role_map escaping the repo|{"project":"p","role_map":"../map.md","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main","notes":true}]}' \
         'branch like an option|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"--force"}]}' \
         'root key is rejected|{"project":"p","root":"projects","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}]}' \
         'on not a list|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main","on":"M2"}]}'; do
  eq "invalid manifest: ${c%%|*}" "$(py 'print(len(m.validate_manifest(json.loads(sys.argv[2]))) > 0)' "${c#*|}")" "True"
done

# ---- the script with fake tools in a fake HOME
H="$D/home"; CK="$D/ck"; BIN="$D/bin"; R="$D/remotes"; LOG="$D/calls.log"
mkdir -p "$H" "$CK" "$BIN" "$R"; : > "$LOG"
printf '[user]\n\tname = T\n\temail = t@example.com\n' > "$H/.gitconfig"
export GIT_CONFIG_GLOBAL="$H/.gitconfig"
# seed <name> [branch...]: a bare remote with main (and the extra branches); files in $D/seed-<name> made before are committed
seed() {
  local n="$1"; shift
  git init -q -b main "$D/seed-$n"
  git -C "$D/seed-$n" add -A
  git -C "$D/seed-$n" commit -q --allow-empty -m init
  for b in "$@"; do git -C "$D/seed-$n" branch "$b"; done
  git clone -q --bare "$D/seed-$n" "$R/$n.git"
}
mkdir -p "$D/seed-notes/roles"
cat > "$D/seed-notes/roles/map.md" <<'EOM'
# Role map
- `~/elsewhere/mini` = orchestrator @Mac-mini
- `~/old/place` = kit
Keep this line.
EOM
cat > "$D/seed-notes/podbay-project.json" <<'EOM'
{"project":"proj","role_map":"roles/map.md",
 "repos":[
  {"name":"app","forge":"gh","source":"own/app","branch":"develop"},
  {"name":"notes","forge":"gh","source":"own/notes","branch":"main","notes":true},
  {"name":"kit","forge":"gh","source":"own/kit","branch":"main","kit":true,"on":["M2"]}],
 "plugins":["podbay@podbay-kit"],
 "sessions":[
  {"repo":"notes","ws":"src","role":"orchestrator","on":["M2","Mac-mini"]},
  {"repo":"app","ws":"auto","role":"supervisor","on":["M2"]},
  {"repo":"kit","ws":"src","role":"kit","on":["M2"]}]}
EOM
seed notes; seed app develop; seed kit
MANIFEST="$D/seed-notes/podbay-project.json"
# fake tools
cat > "$BIN/podbay-dev" <<EOM
#!/bin/bash
echo "podbay-dev \$*" >> "$LOG"
case "\$1" in
  --version) echo "podbay-dev 9.9.9";;
  setup) if [ -n "\${FAKE_MACHINE-M2}" ]; then echo "{\"checkouts\":\"$CK\",\"machine\":\"\${FAKE_MACHINE-M2}\"}"; else echo "{\"checkouts\":\"$CK\"}"; fi;;
  clone) n="\$(basename "\$3" .git)"; mkdir -p "$CK/\$4/src"; git clone -q "$R/\$n.git" "$CK/\$4/src/\$n";;
  *) exit 1;;
esac
EOM
printf '#!/bin/bash\necho "gh $*" >> "%s"\nexit 0\n' "$LOG" > "$BIN/gh"
printf '#!/bin/bash\necho "glab $*" >> "%s"\nexit 0\n' "$LOG" > "$BIN/glab"
printf '#!/bin/bash\necho "claude $*" >> "%s"\n[ "$1 $2" = "plugin list" ] && echo "  podbay@podbay-kit  0.11.0"\nexit 0\n' "$LOG" > "$BIN/claude"
chmod +x "$BIN"/*
runps() { env -u PB_MACHINE HOME="$H" PATH="$BIN:/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin" python3 "$PS" "$@"; }
snap() { (cd "$D" && find ck home -type f ! -path '*/.git/*' -exec shasum {} + 2>/dev/null; find ck -maxdepth 4 -type d | sort) | shasum | cut -d' ' -f1; }

# unknown machine and bad manifest
FAKE_MACHINE= runps "$MANIFEST" --check >"$D/o" 2>&1; rc=$?
{ [ $rc -eq 2 ] && grep -q 'machine.*unknown' "$D/o"; } && ok "unknown machine: stops with a clear message" || bad "unknown machine: stops with a clear message (rc=$rc)"
echo '{"project":"p"}' > "$D/bad.json"; runps "$D/bad.json" --machine M2 >"$D/o" 2>&1; rc=$?
{ [ $rc -eq 2 ] && grep -q 'repos' "$D/o"; } && ok "invalid manifest: exit 2 and the error is named" || bad "invalid manifest: exit 2 and the error is named (rc=$rc)"
echo 'not json' > "$D/bad.json"; runps "$D/bad.json" --machine M2 >"$D/o" 2>&1; rc=$?
[ $rc -eq 2 ] && ok "manifest that is not JSON: exit 2" || bad "manifest that is not JSON: exit 2 (rc=$rc)"

# --check on an empty machine changes nothing
before="$(snap)"; : > "$LOG"
runps "$MANIFEST" --check >"$D/o" 2>&1; rc=$?
after="$(snap)"
[ "$before" = "$after" ] && ok "--check changes nothing on disk" || bad "--check changes nothing on disk"
grep -q '^would fix .*repos: repo app' "$D/o" && ok "--check says 'would fix' for a missing repo" || bad "--check says 'would fix' for a missing repo"
! grep -q '^fixed' "$D/o" && ok "--check never prints 'fixed'" || bad "--check never prints 'fixed'"
! grep -q 'podbay-dev clone' "$LOG" && ok "--check never runs podbay-dev clone" || bad "--check never runs podbay-dev clone"
{ [ $rc -eq 1 ] && grep -q '^needs you .*PB_ROLE_MAP' "$D/o"; } && ok "--check: missing PB_ROLE_MAP is 'needs you' and exit is 1" || bad "--check: missing PB_ROLE_MAP (rc=$rc)"
grep -q '"PB_ROLE_MAP": "' "$D/o" && ok "--check prints the exact PB_ROLE_MAP line" || bad "--check prints the exact PB_ROLE_MAP line"

grep -E '^ok .*sessions: session' "$D/o" | grep -q . && bad "--check: no session is 'ok' while its repo is not cloned" || ok "--check: no session is 'ok' while its repo is not cloned"
grep -q '^would fix .*sessions: session orchestrator.*after clone' "$D/o" && ok "--check: a src session of an uncloned repo is 'would fix' (after clone)" || bad "--check: a src session of an uncloned repo is 'would fix' (after clone)"
grep -q '^would fix .*role map.*rewrite after clone' "$D/o" && ok "--check: role map is 'would fix' (rewrite after clone) when the notes repo will be cloned" || bad "--check: role map is 'would fix' when the notes repo will be cloned"
! grep -q 'file not found' "$D/o" && ok "--check: no 'file not found' for a role map that will exist after the clone" || bad "--check: no 'file not found' before the clone"
[ $rc -eq 1 ] && [ -n "$(grep '^needs you' "$D/o")" ] && ok "exit code is 1 when a line is 'needs you'" || bad "exit code is 1 when a line is 'needs you' (rc=$rc)"

# machine and checkouts folder from podbay-dev setup (no flag, no env)
grep -q 'proj on M2, checkouts in '"$CK" "$D/o" && ok "machine and checkouts folder read from podbay-dev setup" || bad "machine and checkouts folder read from podbay-dev setup"

# a real run on the empty machine
: > "$LOG"; runps "$MANIFEST" >"$D/o" 2>&1; rc=$?
{ [ -d "$CK/proj/src/app/.git" ] && [ -d "$CK/proj/src/notes/.git" ] && [ -d "$CK/proj/src/kit/.git" ]; } && ok "repos for this machine are cloned" || bad "repos for this machine are cloned"
eq "repo whose branch is not the default is switched" "$(git -C "$CK/proj/src/app" rev-parse --abbrev-ref HEAD)" "develop"
eq "auto ws: first free src-01 is cloned and on its branch" "$(git -C "$CK/proj/src-01/app" rev-parse --abbrev-ref HEAD 2>&1)" "develop"
MAPF="$CK/proj/src/notes/roles/map.md"
grep -q '^- `.*/proj/src/notes` = orchestrator @M2$' "$MAPF" && ok "role map has this machine's orchestrator line" || bad "role map has this machine's orchestrator line"
grep -q 'proj/src-01/app` = supervisor @M2$' "$MAPF" && ok "role map points the supervisor at src-01/app" || bad "role map points the supervisor at src-01/app"
grep -q '^- `~/elsewhere/mini` = orchestrator @Mac-mini$' "$MAPF" && ok "role map keeps the other machine's line" || bad "role map keeps the other machine's line"
{ grep -q '^Keep this line.$' "$MAPF" && ! grep -q '^- `~/old/place` = kit$' "$MAPF"; } && ok "role map keeps text and replaces the plain line of a role set up here" || bad "role map keeps text and replaces the plain line"
[ -z "$(git -C "$CK/proj/src/notes" status --porcelain -- roles | grep -v '^ M')" ] && [ -z "$(git -C "$CK/proj/src/notes" log --oneline origin/main..HEAD)" ] && ok "role map is not committed" || bad "role map is not committed"
grep -q '^ *[-+@]' "$D/o" && grep -q '^+- `' "$D/o" && ok "role map diff is printed" || bad "role map diff is printed"
REAL="$(cd "$CK/proj/src/kit" && pwd -P)"
python3 -c "import json,sys; assert json.load(open(sys.argv[1]))['env']['PB_KIT_REPO']==sys.argv[2]" "$CK/proj/src/kit/.claude/settings.local.json" "$REAL" 2>/dev/null && ok "PB_KIT_REPO is the checkout's real path" || bad "PB_KIT_REPO is the checkout's real path"
grep -qx '.podbay/' "$CK/proj/src/kit/.git/info/exclude" && ok ".podbay/ is in .git/info/exclude" || bad ".podbay/ is in .git/info/exclude"
! grep -q 'claude plugin install' "$D/o" && ok "an installed plugin is not reported missing" || bad "an installed plugin is not reported missing"
! grep -q '^claude plugin install' "$LOG" && ok "plugins are never installed by the script" || bad "plugins are never installed by the script"
! grep -Eq 'auth login' "$LOG" && ok "no login is run" || bad "no login is run"
[ ! -e "$H/.claude/settings.json" ] && ok "~/.claude/settings.json is never created" || bad "~/.claude/settings.json is never created"

# run again: idempotent
before="$(snap)"; runps "$MANIFEST" >"$D/o" 2>&1
after="$(snap)"
[ "$before" = "$after" ] && ok "second run changes nothing" || bad "second run changes nothing"
! grep -q '^fixed\|^would fix' "$D/o" && ok "second run prints no 'fixed'" || bad "second run prints no 'fixed' ($(grep -m1 '^fixed' "$D/o"))"
[ -d "$CK/proj/src-02" ] && bad "second run reuses the mapped ws (no src-02)" || ok "second run reuses the mapped ws (no src-02)"

# PB_ROLE_MAP set right: everything ok
mkdir -p "$H/.claude"; printf '{"env":{"PB_ROLE_MAP":"%s"}}\n' "$MAPF" > "$H/.claude/settings.json"
runps "$MANIFEST" >"$D/o" 2>&1; rc=$?
{ [ $rc -eq 0 ] && ! grep -q '^needs you' "$D/o"; } && ok "everything set: exit 0, no 'needs you'" || bad "everything set: exit 0 (rc=$rc: $(grep -m2 '^needs you' "$D/o"))"

# existing settings.local.json is merged
printf '{"permissions":{"allow":["Bash(ls)"]},"env":{"X":"1"}}\n' > "$CK/proj/src/kit/.claude/settings.local.json"
runps "$MANIFEST" >"$D/o" 2>&1
python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d['env']['X']=='1' and d['env']['PB_KIT_REPO'] and d['permissions']['allow']==['Bash(ls)']" "$CK/proj/src/kit/.claude/settings.local.json" && ok "existing settings.local.json is merged, not replaced" || bad "existing settings.local.json is merged, not replaced"

# dirty checkout is never touched
git -C "$CK/proj/src/app" switch -q main; echo change > "$CK/proj/src/app/dirty.txt"; git -C "$CK/proj/src/app" add dirty.txt
runps "$MANIFEST" >"$D/o" 2>&1; rc=$?
eq "dirty checkout stays on its branch" "$(git -C "$CK/proj/src/app" rev-parse --abbrev-ref HEAD)" "main"
{ grep -q '^needs you .*repo app branch' "$D/o" && [ $rc -eq 1 ]; } && ok "dirty checkout is 'needs you' (exit 1)" || bad "dirty checkout is 'needs you' (rc=$rc)"
[ "$(cat "$CK/proj/src/app/dirty.txt")" = "change" ] && ok "dirty checkout's files are untouched" || bad "dirty checkout's files are untouched"
git -C "$CK/proj/src/app" rm -qf dirty.txt

# the other machine: only its own repos and sessions
FAKE_MACHINE=Mac-mini runps "$MANIFEST" --check >"$D/o" 2>&1
! grep -q 'repo kit' "$D/o" && ok "a repo limited to M2 is skipped on Mac-mini" || bad "a repo limited to M2 is skipped on Mac-mini"
! grep -q 'session supervisor' "$D/o" && ok "a session limited to M2 is skipped on Mac-mini" || bad "a session limited to M2 is skipped on Mac-mini"

echo "$pass pass, $fail fail"
[ "$fail" -eq 0 ]
