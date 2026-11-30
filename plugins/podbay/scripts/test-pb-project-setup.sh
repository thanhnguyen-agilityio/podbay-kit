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
PD=/h/p/a; E2='[("/h/p/a/src/app","orchestrator"),("/h/p/a/src-02/app","supervisor")]'
eq "role map: this project's lines for the roles are replaced; plain lines, other machines and text kept" "$(py "
print(m.rewrite_role_map(sys.argv[2],'M2',$E2,'$PD','/h'),end='')" "$MAP")" '# Role map
- `~/p/a/src/app` = orchestrator
- `~/p/a/src/app` = orchestrator @M2
- `~/p/a/src-02/app` = supervisor @M2
- `~/q/other` = supervisor @Mac-mini
- `~/p/b` = kit @M2
Notes: keep this text.'
eq "role map: another project's line for the same role is never dropped" "$(py "
t='- \`~/p/z/src/app\` = supervisor @M2\n- \`~/p/z/x\` = supervisor\n'
print(m.rewrite_role_map(t,'M2',[('/h/p/a/src-01/app','supervisor')],'$PD','/h'),end='')")" '- `~/p/z/src/app` = supervisor @M2
- `~/p/z/x` = supervisor
- `~/p/a/src-01/app` = supervisor @M2'
eq "role map: a stale line of this project and machine (checkout gone) is removed" "$(py "
t='- \`~/p/a/src-05/app\` = oldrole @M2\n'
print(m.rewrite_role_map(t,'M2',[('/h/p/a/src/app','x')],'$PD','/h',exists=lambda p: False),end='')")" '- `~/p/a/src/app` = x @M2'
eq "role map: a line of this project and machine for another role is kept while its checkout exists" "$(py "
t='- \`~/p/a/src-05/app\` = oldrole @M2\n'
print(m.rewrite_role_map(t,'M2',[('/h/p/a/src/app','x')],'$PD','/h',exists=lambda p: True),end='')")" '- `~/p/a/src-05/app` = oldrole @M2
- `~/p/a/src/app` = x @M2'
eq "role map: rewriting twice changes nothing more" "$(py "
a=m.rewrite_role_map(sys.argv[2],'M2',$E2,'$PD','/h'); b=m.rewrite_role_map(a,'M2',$E2,'$PD','/h'); print(a==b)" "$MAP")" "True"
eq "role map: a plain line on a new entry's path is kept and reported" "$(py "
print(m.plain_kept(sys.argv[2],$E2,'/h'))" "$MAP")" "['~/p/a/src/app']"
eq "role map: new line goes after the last map line when none was dropped" "$(py '
print(m.rewrite_role_map("# T\n- `~/x` = a @B\nend\n","M2",[("/h/y","k")],"/h/zz","/h"),end="")')" '# T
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
         'project with a trailing newline|{"project":"p\n","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}]}' \
         'repo name with a trailing newline|{"project":"p","repos":[{"name":"r\n","forge":"gh","source":"o/r","branch":"main"}]}' \
         'ws with a trailing newline|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src\n","role":"x"}]}' \
         'role with a trailing newline|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src","role":"x\n"}]}' \
         'auto session without a role_map|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"auto","role":"x"}]}' \
         'describe with a newline|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src","role":"x","describe":"a\nb"}]}' \
         'describe with a backtick|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src","role":"x","describe":"a`b"}]}' \
         'describe not a string|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src","role":"x","describe":5}]}' \
         'on_demand role with a trailing newline|{"project":"p","role_map":"roles/map.md","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main","notes":true}],"roles":{"on_demand":["a\n"]}}' \
         'on_demand without a role_map|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"roles":{"on_demand":["a"]}}' \
         'roles not an object|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"roles":["a"]}' \
         'describe with U+2028|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src","role":"x","describe":"a\u2028b"}]}' \
         'describe with U+0085|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src","role":"x","describe":"a\u0085b"}]}' \
         'describe with DEL|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src","role":"x","describe":"a\u007fb"}]}' \
         'describe with a tab|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src","role":"x","describe":"a\tb"}]}' \
         'describe with a leading dash|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src","role":"x","describe":"-x"}]}' \
         'source with a space|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r x","branch":"main"}]}' \
         'branch with a space|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"ma in"}]}' \
         'branch with a tab|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"a\tb"}]}' \
         'duplicate role in sessions|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"sessions":[{"repo":"r","ws":"src","role":"x"},{"repo":"r","ws":"src","role":"x","on":["M2"]}]}' \
         'claude not an object|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"claude":[]}' \
         'claude with an unknown key|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"claude":{"theme":"x"}}' \
         'modelSettings with a bad model id|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"claude":{"modelSettings":{"a b":{"autoCompactWindow":200000}}}}' \
         'modelSettings with an unknown setting|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"claude":{"modelSettings":{"m":{"other":1}}}}' \
         'autoCompactWindow under 100000|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"claude":{"modelSettings":{"m":{"autoCompactWindow":99999}}}}' \
         'autoCompactWindow true|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"claude":{"modelSettings":{"m":{"autoCompactWindow":true}}}}' \
         'autoCompactWindow a wrong string|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main"}],"claude":{"modelSettings":{"m":{"autoCompactWindow":"big"}}}}' \
         'on not a list|{"project":"p","repos":[{"name":"r","forge":"gh","source":"o/r","branch":"main","on":"M2"}]}'; do
  eq "invalid manifest: ${c%%|*}" "$(py 'print(len(m.validate_manifest(json.loads(sys.argv[2]))) > 0)' "${c#*|}")" "True"
done

eq "plugin check: whole tokens only" "$(py 'print(m.plugin_installed("  podbay@podbay-kit-extra 1.0\n  xpodbay@podbay-kit 1.0\n","podbay@podbay-kit"), m.plugin_installed("  > podbay@podbay-kit (user) 1.0\n","podbay@podbay-kit"))')" "False True"
eq "dirty: ignores exactly .podbay/ and the settings file, not a .podbay-like name" "$(py 'print(m.dirty_from_porcelain("?? .podbay/\n?? .podbay/x/y\n?? .claude/settings.local.json\n"), m.dirty_from_porcelain("?? .podbayx\n"), m.dirty_from_porcelain("?? .claude/other.json\n"), m.dirty_from_porcelain(" M a.rs\n"))')" "False True True True"
eq "origin check: gh shorthand, ssh and https forms match, other repo and other host do not" "$(py 'print(m.origin_matches("gh","own/app","https://github.com/own/app.git"), m.origin_matches("gh","own/app","git@github.com:Own/App.git"), m.origin_matches("url","git@gitlab.example.com:g/p.git","https://gitlab.example.com/g/p"), m.origin_matches("gh","own/app","https://github.com/own/other.git"), m.origin_matches("url","git@gitlab.example.com:g/p.git","https://gitlab.other.com/g/p.git"))')" "True True True False False"
mkdir -p "$D/at"; echo old > "$D/at/f"
eq "atomic write: content replaced, no temp file left" "$(py 'm.write_atomic(sys.argv[2],"new\n"); import os; print(open(sys.argv[2]).read().strip(), sorted(os.listdir(os.path.dirname(sys.argv[2]))))' "$D/at/f")" "new ['f']"
eq "read error other than a missing file is not called 'missing'" "$(py 'print(m.read_text(sys.argv[2])[1] not in (None,"missing"), m.read_text(sys.argv[2]+"/nope")[1])' "$D/at")" "True missing"

eq "role map: CRLF file keeps CRLF on every line" "$(py "
t='# T\r\n- \`~/x\` = a @B\r\nend\r\n'
r=m.rewrite_role_map(t,'M2',[('/h/p/a/src/app','k')],'$PD','/h')
print(r.count('\r\n'), r.count('\n'), r.endswith('end\r\n') or r.endswith('\r\n'))")" "4 4 True"
eq "role map: a missing trailing newline stays missing" "$(py "
r=m.rewrite_role_map('# T\n- \`~/x\` = a @B','M2',[('/h/p/a/src/app','k')],'$PD','/h')
print(r.endswith('@M2'), r.endswith('\n'))")" "True False"
mkdir -p "$D/lk"; printf 'old\n' > "$D/lk/target"; ln -s target "$D/lk/link"
eq "atomic write: a symlinked file is written through to its target" "$(py 'm.write_atomic(sys.argv[2],"new\n"); import os; print(os.path.islink(sys.argv[2]), open(sys.argv[3]).read().strip())' "$D/lk/link" "$D/lk/target")" "True new"
printf 'a\r\nb\r\n' > "$D/lk/crlf"
eq "read_text keeps CRLF" "$(py 'print(repr(m.read_text(sys.argv[2])[0]))' "$D/lk/crlf")" "'a\\r\\nb\\r\\n'"

eq "describe: 120 characters are valid, 121 are not" "$(py 'b=json.loads(sys.argv[2]); s=b["sessions"][0]
s["describe"]="x"*120; a=m.validate_manifest(b); s["describe"]="x"*121; print(a, len(m.validate_manifest(b))>0)' "$GOOD")" "[] True"
eq "missing role files: names every role with no file" "$(py 'print(m.missing_role_files(["a","b","a"],"/d",lambda p: p=="/d/a.md"))')" "['b']"
eq "start lines: start, then describe with a quoted text" "$(py 'print("|".join(m.start_commands("p",[({"repo":"r","ws":"auto","role":"x","describe":"two words"},"/ck/p/src-02/r"),({"repo":"r","ws":"src","role":"y"},"/ck/p/src/r")])))')" "podbay-dev start p r --ws src-02|podbay-dev describe <session id> 'two words'|podbay-dev start p r --ws src"

eq "valid claude modelSettings: an int and auto" "$(py 'b=json.loads(sys.argv[2]); b["claude"]={"modelSettings":{"claude-opus-4-5[1m]":{"autoCompactWindow":100000},"m.x":{"autoCompactWindow":"auto"}}}; print(m.validate_manifest(b))' "$GOOD")" "[]"
CS='{"modelSettings":{"m1":{"autoCompactWindow":200000},"m2":{"autoCompactWindow":"auto"}}}'
eq "claude settings: equal, missing and different values, and no file" "$(py 'c=json.loads(sys.argv[2]); r=lambda cur: [(a,b,ok) for a,b,w,h,ok in m.claude_settings_diffs(c,cur)]
print(r({"modelSettings":{"m1":{"autoCompactWindow":200000},"m2":{"autoCompactWindow":"auto"}}}), r({"modelSettings":{"m1":{"autoCompactWindow":200000}}}), r({"modelSettings":{"m1":{"autoCompactWindow":150000},"m2":{"autoCompactWindow":"auto"}}}), r(None))' "$CS")" "[('m1', 'autoCompactWindow', True), ('m2', 'autoCompactWindow', True)] [('m1', 'autoCompactWindow', True), ('m2', 'autoCompactWindow', False)] [('m1', 'autoCompactWindow', False), ('m2', 'autoCompactWindow', True)] [('m1', 'autoCompactWindow', False), ('m2', 'autoCompactWindow', False)]"

# ---- the script with fake tools in a fake HOME
H="$D/home"; CK="$D/ck"; BIN="$D/bin"; R="$D/remotes"; LOG="$D/calls.log"
mkdir -p "$H" "$CK" "$BIN" "$R"; : > "$LOG"
printf '[user]\n\tname = T\n\temail = t@example.com\n' > "$H/.gitconfig"
for n in app notes kit; do printf '[url "%s/%s.git"]\n\tinsteadOf = https://github.com/own/%s.git\n' "$R" "$n" "$n" >> "$H/.gitconfig"; done
printf '[url "%s/app.git"]\n\tinsteadOf = https://github.com/own/gone.git\n' "$R" >> "$H/.gitconfig"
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
- `~/elsewhere/proj-x` = supervisor @M2
Keep this line.
EOM
for r in orchestrator supervisor kit app-feature; do printf '# Role: %s\n' "$r" > "$D/seed-notes/roles/$r.md"; done
cat > "$D/seed-notes/podbay-project.json" <<'EOM'
{"project":"proj","role_map":"roles/map.md","roles":{"on_demand":["app-feature"]},"claude":{"modelSettings":{"test-model":{"autoCompactWindow":200000}}},
 "repos":[
  {"name":"app","forge":"gh","source":"own/app","branch":"develop"},
  {"name":"notes","forge":"gh","source":"own/notes","branch":"main","notes":true},
  {"name":"kit","forge":"gh","source":"own/kit","branch":"main","kit":true,"on":["M2"]}],
 "plugins":["podbay@podbay-kit"],
 "sessions":[
  {"repo":"notes","ws":"src","role":"orchestrator","on":["M2","Mac-mini"]},
  {"repo":"app","ws":"auto","role":"supervisor","describe":"Supervises the build","on":["M2"]},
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
  clone) n="\$(basename "\$3" .git)"; mkdir -p "$CK/\$4/src"; git clone -q "https://github.com/\$3.git" "$CK/\$4/src/\$n";;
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

BS="$D/back\\slash"
runps "$MANIFEST" --check --machine M2 --checkouts-dir "$BS" >"$D/ob" 2>&1
grep -qF '"PB_ROLE_MAP": "'"$D"'/back\\slash/proj/src/notes/roles/map.md"' "$D/ob" && ok "PB_ROLE_MAP hint is JSON-escaped (backslash in the path)" || bad "PB_ROLE_MAP hint is JSON-escaped ($(grep -m1 'PB_ROLE_MAP' "$D/ob"))"

grep -q '^needs you .*claude settings: test-model' "$D/o" && grep -qF '{"modelSettings": {"test-model": {"autoCompactWindow": 200000}}}' "$D/o" && ok "claude settings: no settings.json gives 'needs you' and the exact JSON to merge" || bad "claude settings: no settings.json"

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
{ grep -q '^Keep this line.$' "$MAPF" && grep -q '^- `~/old/place` = kit$' "$MAPF"; } && ok "role map keeps text and plain lines" || bad "role map keeps text and plain lines"
grep -q '^- `~/elsewhere/proj-x` = supervisor @M2$' "$MAPF" && ok "role map keeps this machine's line of another project" || bad "role map keeps this machine's line of another project"
[ -z "$(git -C "$CK/proj/src/notes" status --porcelain -- roles | grep -v '^ M')" ] && [ -z "$(git -C "$CK/proj/src/notes" log --oneline origin/main..HEAD)" ] && ok "role map is not committed" || bad "role map is not committed"
grep -q '^ *[-+@]' "$D/o" && grep -q '^+- `' "$D/o" && ok "role map diff is printed" || bad "role map diff is printed"
REAL="$(cd "$CK/proj/src/notes" && pwd -P)"
python3 -c "import json,sys; assert json.load(open(sys.argv[1]))['env']['PB_KIT_REPO']==sys.argv[2]" "$CK/proj/src/notes/.claude/settings.local.json" "$REAL" 2>/dev/null && ok "PB_KIT_REPO is the notes checkout's real path" || bad "PB_KIT_REPO is the notes checkout's real path"
{ [ ! -e "$CK/proj/src/kit/.claude/settings.local.json" ] || ! grep -q PB_KIT_REPO "$CK/proj/src/kit/.claude/settings.local.json"; } && ok "the kit checkout gets no PB_KIT_REPO" || bad "the kit checkout gets no PB_KIT_REPO"
grep -qx '.podbay/' "$CK/proj/src/kit/.git/info/exclude" && ok ".podbay/ is in .git/info/exclude" || bad ".podbay/ is in .git/info/exclude"
! grep -q 'claude plugin install' "$D/o" && ok "an installed plugin is not reported missing" || bad "an installed plugin is not reported missing"
! grep -q '^claude plugin install' "$LOG" && ok "plugins are never installed by the script" || bad "plugins are never installed by the script"
! grep -Eq 'auth login' "$LOG" && ok "no login is run" || bad "no login is run"
[ ! -e "$H/.claude/settings.json" ] && ok "~/.claude/settings.json is never created" || bad "~/.claude/settings.json is never created"

grep -q '^podbay-dev start proj notes --ws src$' "$D/o" && grep -q '^podbay-dev start proj app --ws src-01$' "$D/o" && ok "summary lists the start command per session (auto ws resolved)" || bad "summary lists the start command per session"
grep -q "^podbay-dev describe <session id> 'Supervises the build'$" "$D/o" && ok "summary lists the describe command for a described session" || bad "summary lists the describe command"
[ "$(grep -c '^podbay-dev describe' "$D/o")" = 1 ] && ok "no describe line for a session without describe" || bad "no describe line for a session without describe"
! grep -q 'app-feature' "$MAPF" && [ ! -e "$CK/proj/src-02" ] && ok "an on-demand role gets no role-map line and no checkout" || bad "an on-demand role gets no role-map line and no checkout"
! grep -q 'needs you.*role file' "$D/o" && ok "role files of the sessions and on-demand roles exist: no 'needs you'" || bad "role files exist"

# run again: idempotent
before="$(snap)"; runps "$MANIFEST" >"$D/o" 2>&1
after="$(snap)"
[ "$before" = "$after" ] && ok "second run changes nothing" || bad "second run changes nothing"
! grep -q '^fixed\|^would fix' "$D/o" && ok "second run prints no 'fixed'" || bad "second run prints no 'fixed' ($(grep -m1 '^fixed' "$D/o"))"
[ -d "$CK/proj/src-02" ] && bad "second run reuses the mapped ws (no src-02)" || ok "second run reuses the mapped ws (no src-02)"

# PB_ROLE_MAP set right: everything ok
mkdir -p "$H/.claude"; printf '{"env":{"PB_ROLE_MAP":"%s"},"modelSettings":{"test-model":{"autoCompactWindow":150000}}}\n' "$MAPF" > "$H/.claude/settings.json"
runps "$MANIFEST" >"$D/o" 2>&1
{ grep -q '^needs you .*claude settings: test-model' "$D/o" && grep -q 'now 150000' "$D/o"; } && ok "claude settings: a different value is 'needs you' and shows the current one" || bad "claude settings: a different value"
printf '{"env":{"PB_ROLE_MAP":"%s"},"modelSettings":{"test-model":{"autoCompactWindow":200000}}}\n' "$MAPF" > "$H/.claude/settings.json"
cp "$H/.claude/settings.json" "$D/settings.before"
runps "$MANIFEST" >"$D/o" 2>&1; rc=$?
cmp -s "$H/.claude/settings.json" "$D/settings.before" && ok "~/.claude/settings.json is never edited" || bad "~/.claude/settings.json is never edited"
grep -q '^ok .*claude settings: test-model' "$D/o" && ok "claude settings: an equal value is ok" || bad "claude settings: an equal value is ok"
{ [ $rc -eq 0 ] && ! grep -q '^needs you' "$D/o"; } && ok "everything set: exit 0, no 'needs you'" || bad "everything set: exit 0 (rc=$rc: $(grep -m2 '^needs you' "$D/o"))"

# existing settings.local.json is merged
printf '{"permissions":{"allow":["Bash(ls)"]},"env":{"X":"1"}}\n' > "$CK/proj/src/notes/.claude/settings.local.json"
runps "$MANIFEST" >"$D/o" 2>&1
python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d['env']['X']=='1' and d['env']['PB_KIT_REPO'] and d['permissions']['allow']==['Bash(ls)']" "$CK/proj/src/notes/.claude/settings.local.json" && ok "existing settings.local.json is merged, not replaced" || bad "existing settings.local.json is merged, not replaced"

# dirty checkout is never touched
git -C "$CK/proj/src/app" switch -q main; echo change > "$CK/proj/src/app/dirty.txt"; git -C "$CK/proj/src/app" add dirty.txt
runps "$MANIFEST" >"$D/o" 2>&1; rc=$?
eq "dirty checkout stays on its branch" "$(git -C "$CK/proj/src/app" rev-parse --abbrev-ref HEAD)" "main"
{ grep -q '^needs you .*repo app branch' "$D/o" && [ $rc -eq 1 ]; } && ok "dirty checkout is 'needs you' (exit 1)" || bad "dirty checkout is 'needs you' (rc=$rc)"
[ "$(cat "$CK/proj/src/app/dirty.txt")" = "change" ] && ok "dirty checkout's files are untouched" || bad "dirty checkout's files are untouched"
git -C "$CK/proj/src/app" rm -qf dirty.txt

# origin that does not match the manifest source: needs you, no branch switch
git -C "$CK/proj/src/app" remote set-url origin https://github.com/other/app.git
runps "$MANIFEST" >"$D/o" 2>&1; rc=$?
{ grep -q '^needs you .*repo app.*origin' "$D/o" && [ $rc -eq 1 ] && [ "$(git -C "$CK/proj/src/app" rev-parse --abbrev-ref HEAD)" = main ]; } && ok "origin that does not match the source is 'needs you', branch untouched" || bad "origin mismatch is 'needs you' (rc=$rc)"
git -C "$CK/proj/src/app" remote set-url origin https://github.com/own/app.git
runps "$MANIFEST" >"$D/o" 2>&1
eq "matching origin: the branch is switched again" "$(git -C "$CK/proj/src/app" rev-parse --abbrev-ref HEAD)" "develop"

# auto session with an unreadable role map: needs you, nothing cloned
cat > "$D/m2.json" <<'EOM'
{"project":"proj2","role_map":"roles/nope.md",
 "repos":[{"name":"app","forge":"gh","source":"own/app","branch":"develop"},{"name":"notes","forge":"gh","source":"own/notes","branch":"main","notes":true}],
 "sessions":[{"repo":"app","ws":"auto","role":"supervisor"}]}
EOM
runps "$D/m2.json" >"$D/o" 2>&1; rc=$?
{ grep -q '^needs you .*sessions: session supervisor' "$D/o" && [ ! -e "$CK/proj2/src-01" ] && [ $rc -eq 1 ]; } && ok "auto session with no readable role map: 'needs you', nothing cloned" || bad "auto session with no readable role map (rc=$rc)"

# failed clone for an auto session: needs you, no partial src-NN
cat > "$D/m3.json" <<'EOM'
{"project":"proj3","role_map":"roles/map.md",
 "repos":[{"name":"gone","forge":"gh","source":"own/gone","branch":"main"},{"name":"notes","forge":"gh","source":"own/notes","branch":"main","notes":true}],
 "sessions":[{"repo":"gone","ws":"auto","role":"supervisor"}]}
EOM
runps "$D/m3.json" --check >/dev/null 2>&1
mkdir -p "$CK/proj3/src"; git clone -q https://github.com/own/gone.git "$CK/proj3/src/gone"; git clone -q https://github.com/own/notes.git "$CK/proj3/src/notes"
git config --global --unset "url.$R/app.git.insteadOf" 'own/gone'
git config --global "url.$R/missing.git.insteadOf" https://github.com/own/gone.git
runps "$D/m3.json" >"$D/o" 2>&1; rc=$?
{ grep -q '^needs you .*sessions: session supervisor' "$D/o" && [ ! -e "$CK/proj3/src-01" ]; } && ok "failed clone: 'needs you' and no partial src-NN left" || bad "failed clone leaves no partial src-NN (rc=$rc)"

# detached HEAD with an unpushed commit: never switched
git -C "$CK/proj/src/app" checkout -q --detach; git -C "$CK/proj/src/app" -c user.name=T -c user.email=t@x commit -q --allow-empty -m unpushed
DET="$(git -C "$CK/proj/src/app" rev-parse HEAD)"
runps "$MANIFEST" >"$D/o" 2>&1; rc=$?
{ grep -q '^needs you .*repo app branch.*detached' "$D/o" && [ "$(git -C "$CK/proj/src/app" rev-parse HEAD)" = "$DET" ] && [ "$(git -C "$CK/proj/src/app" rev-parse --abbrev-ref HEAD)" = HEAD ]; } && ok "detached HEAD is 'needs you' and never switched" || bad "detached HEAD is 'needs you' (rc=$rc)"
git -C "$CK/proj/src/app" switch -q develop 2>/dev/null || git -C "$CK/proj/src/app" switch -q -C develop "$DET"

# wrong origin of a mapped auto workspace: needs you, branch untouched
git -C "$CK/proj/src-01/app" switch -q main; git -C "$CK/proj/src-01/app" remote set-url origin https://github.com/other/app.git
runps "$MANIFEST" >"$D/o" 2>&1; rc=$?
{ grep -q '^needs you .*sessions: session supervisor.*origin' "$D/o" && [ "$(git -C "$CK/proj/src-01/app" rev-parse --abbrev-ref HEAD)" = main ]; } && ok "mapped auto ws with a wrong origin: 'needs you', branch untouched" || bad "mapped auto ws with a wrong origin (rc=$rc)"
git -C "$CK/proj/src-01/app" remote set-url origin https://github.com/own/app.git
runps "$MANIFEST" >"$D/o" 2>&1
eq "mapped auto ws with the right origin is switched" "$(git -C "$CK/proj/src-01/app" rev-parse --abbrev-ref HEAD)" "develop"

# wrong origin of the kit repo: no settings.local.json or exclude written
rm -f "$CK/proj/src/kit/.claude/settings.local.json"; sed -i.bak '/podbay/d' "$CK/proj/src/kit/.git/info/exclude"; rm -f "$CK/proj/src/kit/.git/info/exclude.bak"
git -C "$CK/proj/src/kit" remote set-url origin https://github.com/other/kit.git
runps "$MANIFEST" >"$D/o" 2>&1; rc=$?
{ grep -q '^needs you .*kit env: repo kit' "$D/o" && [ ! -e "$CK/proj/src/kit/.claude/settings.local.json" ] && ! grep -q podbay "$CK/proj/src/kit/.git/info/exclude"; } && ok "kit repo with a wrong origin: nothing written" || bad "kit repo with a wrong origin: nothing written (rc=$rc)"
git -C "$CK/proj/src/kit" remote set-url origin https://github.com/own/kit.git
runps "$MANIFEST" >"$D/o" 2>&1
grep -qx '.podbay/' "$CK/proj/src/kit/.git/info/exclude" && ok "kit repo with the right origin gets .podbay/ excluded" || bad "kit repo with the right origin gets .podbay/ excluded"
# a kit-only checkout does not need its settings file, so a broken one does not stop the exclude
KX="$CK/proj/src/kit/.git/info/exclude"; grep -v 'podbay' "$KX" > "$D/kx" || true; cp "$D/kx" "$KX"
mkdir -p "$CK/proj/src/kit/.claude"; printf '{' > "$CK/proj/src/kit/.claude/settings.local.json"
runps "$MANIFEST" >"$D/o" 2>&1
{ grep -qx '.podbay/' "$KX" && ! grep -q 'needs you .*kit env: repo kit' "$D/o"; } && ok "kit-only checkout: invalid settings.local.json does not stop the .podbay/ exclude" || bad "kit-only checkout: invalid settings.local.json does not stop the exclude"
rm -f "$CK/proj/src/kit/.claude/settings.local.json"

# a non-ASCII value in settings.local.json is kept as it is
printf '{"name":"\xc3\xa9"}\n' > "$CK/proj/src/notes/.claude/settings.local.json"
runps "$MANIFEST" >"$D/o" 2>&1
grep -q 'é' "$CK/proj/src/notes/.claude/settings.local.json" && ok "settings.local.json keeps non-ASCII text (no \\u escapes)" || bad "settings.local.json keeps non-ASCII text"

# src/<repo> is a file: needs you, no clone
cat > "$D/m7.json" <<'EOM'
{"project":"proj7","repos":[{"name":"app","forge":"gh","source":"own/app","branch":"main"}]}
EOM
mkdir -p "$CK/proj7/src"; echo x > "$CK/proj7/src/app"; : > "$LOG"
runps "$D/m7.json" >"$D/o" 2>&1; rc=$?
{ grep -q '^needs you .*repos: repo app' "$D/o" && ! grep -q 'podbay-dev clone' "$LOG"; } && ok "src/<repo> that is a file: 'needs you', no clone" || bad "src/<repo> that is a file (rc=$rc)"

# repo name that is not the folder podbay-dev clone makes
cat > "$D/m8.json" <<'EOM'
{"project":"proj8","repos":[{"name":"wrongname","forge":"gh","source":"own/app","branch":"main"}]}
EOM
runps "$D/m8.json" >"$D/o" 2>&1; rc=$?
{ grep -q "^needs you .*repos: repo wrongname.*'app'" "$D/o"; } && ok "repo name that differs from the cloned folder: 'needs you' names the real folder" || bad "repo name differs from the cloned folder (rc=$rc)"

# auto session whose source checkout has a wrong origin: needs you, nothing cloned
cat > "$D/m4.json" <<'EOM'
{"project":"proj4","role_map":"roles/map.md",
 "repos":[{"name":"app","forge":"gh","source":"own/app","branch":"main"},{"name":"notes","forge":"gh","source":"own/notes","branch":"main","notes":true}],
 "sessions":[{"repo":"app","ws":"auto","role":"supervisor"}]}
EOM
mkdir -p "$CK/proj4/src"; git clone -q https://github.com/own/app.git "$CK/proj4/src/app"; git clone -q https://github.com/own/notes.git "$CK/proj4/src/notes"
git config --global "url.$R/app.git.insteadOf" https://github.com/other/app.git
git -C "$CK/proj4/src/app" remote set-url origin https://github.com/other/app.git
runps "$D/m4.json" >"$D/o" 2>&1; rc=$?
{ grep -q '^needs you .*sessions: session supervisor' "$D/o" && [ ! -e "$CK/proj4/src-01" ]; } && ok "auto session: never clones from a src with a wrong origin" || bad "auto session clones from a src with a wrong origin (rc=$rc)"

# notes repo with a wrong origin: the role map is not rewritten
git -C "$CK/proj4/src/app" remote set-url origin https://github.com/own/app.git
git -C "$CK/proj4/src/notes" remote set-url origin https://github.com/other/notes.git
h1="$(shasum "$CK/proj4/src/notes/roles/map.md" | cut -c1-40)"
runps "$D/m4.json" >"$D/o" 2>&1
{ grep -q '^needs you .*role map.*origin of the notes repo' "$D/o" && [ "$h1" = "$(shasum "$CK/proj4/src/notes/roles/map.md" | cut -c1-40)" ]; } && ok "notes repo with a wrong origin: role map not rewritten" || bad "notes repo with a wrong origin: role map not rewritten"

# a role file that does not exist: needs you
cat > "$D/m9.json" <<'EOM'
{"project":"proj9","role_map":"roles/map.md","repos":[{"name":"notes","forge":"gh","source":"own/notes","branch":"main","notes":true}],
 "roles":{"on_demand":["ghost"]},"sessions":[{"repo":"notes","ws":"src","role":"orchestrator"}]}
EOM
runps "$D/m9.json" >"$D/o" 2>&1; rc=$?
{ grep -q '^needs you .*role files: ghost' "$D/o" && ! grep -q 'needs you.*role files: orchestrator' "$D/o" && [ $rc -eq 1 ]; } && ok "missing role file of an on-demand role: 'needs you' (exit 1)" || bad "missing role file (rc=$rc)"
runps "$D/m9.json" --check >"$D/o" 2>&1
grep -q 'role files' "$D/o" && ok "--check also checks the role files" || bad "--check checks the role files"

# --check on a machine that is set up but drifted: stale map line, wrong branch, missing PB_KIT_REPO
printf '%s\n' "- \`$CK/proj/src-09/app\` = oldrole @M2" >> "$CK/proj/src/notes/roles/map.md"
git -C "$CK/proj/src/kit" switch -q -c drift; rm -f "$CK/proj/src/notes/.claude/settings.local.json"
state() { (cd "$D" && find ck home -type f ! -path '*/.git/*' -exec shasum {} + | sort; for g in $(find ck -name .git -maxdepth 5 | sort); do echo "$g $(git -C "$(dirname "$D/$g")" rev-parse --abbrev-ref HEAD)"; done) | shasum | cut -d' ' -f1; }
s1="$(state)"
runps "$MANIFEST" --check >"$D/o" 2>&1; rc=$?
s2="$(state)"
[ "$s1" = "$s2" ] && ok "--check on a drifted machine changes no file and no branch" || bad "--check on a drifted machine changes no file and no branch"
{ grep -q '^would fix .*role map' "$D/o" && grep -q "^would fix .*switch from 'drift'" "$D/o" && grep -q '^would fix .*kit env' "$D/o"; } && ok "--check reports the stale map line, the wrong branch and the missing PB_KIT_REPO as 'would fix'" || bad "--check reports the drift (rc=$rc)"
runps "$MANIFEST" >"$D/o" 2>&1
{ [ "$(git -C "$CK/proj/src/kit" rev-parse --abbrev-ref HEAD)" = main ] && [ -f "$CK/proj/src/notes/.claude/settings.local.json" ] && ! grep -q 'src-09' "$CK/proj/src/notes/roles/map.md"; } && ok "a real run then fixes all three" || bad "a real run then fixes all three"

# machine name and checkouts folder are checked
for mn in "My Mac" $'M2\nX' 'a`b'; do
  runps "$MANIFEST" --check --machine "$mn" >"$D/o" 2>&1; rc=$?
  [ $rc -eq 2 ] && ok "machine name $(printf %q "$mn") is refused (exit 2)" || bad "machine name $(printf %q "$mn") is refused (rc=$rc)"
done
for cd in $'/tmp/a\nb' '/tmp/a`b'; do
  runps "$MANIFEST" --check --machine M2 --checkouts-dir "$cd" >"$D/o" 2>&1; rc=$?
  [ $rc -eq 2 ] && ok "checkouts dir $(printf %q "$cd") is refused (exit 2)" || bad "checkouts dir $(printf %q "$cd") is refused (rc=$rc)"
done

# the other machine: only its own repos and sessions
FAKE_MACHINE=Mac-mini runps "$MANIFEST" --check >"$D/o" 2>&1
! grep -q 'repo kit' "$D/o" && ok "a repo limited to M2 is skipped on Mac-mini" || bad "a repo limited to M2 is skipped on Mac-mini"
! grep -q 'session supervisor' "$D/o" && ok "a session limited to M2 is skipped on Mac-mini" || bad "a session limited to M2 is skipped on Mac-mini"

echo "$pass pass, $fail fail"
[ "$fail" -eq 0 ]
