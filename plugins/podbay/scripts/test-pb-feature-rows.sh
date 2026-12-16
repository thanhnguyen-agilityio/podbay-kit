#!/bin/bash
# Tests for pb-feature-rows.py: the release's Feature Map rows from a feature data file, and the release folder check. Fake repo and data only.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; FR="$HERE/pb-feature-rows.py"
pass=0; fail=0
ok() { pass=$((pass+1)); echo "ok    $1"; }
bad() { fail=$((fail+1)); echo "FAIL  $1"; }
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT
R="$D/repo"; mkdir -p "$R/app/src" "$R/app/tests" "$R/docs"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com "$@"; }
g init -q -b develop
printf 'fn a() {}\n' > "$R/app/src/alpha.rs"
printf 'fn b() { label("Old button"); }\n' > "$R/app/src/beta.rs"
printf 'fn c() {}\n' > "$R/app/src/gamma.rs"
printf 'notes\n' > "$R/docs/guide.md"
g add . && g commit -qm base && g tag v1.0.0
printf 'fn a() { let x = 1; }\n' > "$R/app/src/alpha.rs"
printf 'fn b() { label("Old button"); label("Export the whole list"); }\n' > "$R/app/src/beta.rs"
printf 'fn t() { assert_eq!(x, "Rename the gamma view"); }\n' > "$R/app/tests/gamma_test.rs"
printf 'fn h() { say("Say \\"hello there\\" now"); }\n' > "$R/app/src/hello.rs"
printf 'Run "Press the old button" in the docs.\n' >> "$R/docs/guide.md"
printf -- '-- a line that looks like a diff header\n' > "$R/app/src/q.sql"
printf 'more notes\n' >> "$R/docs/guide.md"
g add . && g commit -qm change
HEAD="$(g rev-parse HEAD)"
cat > "$D/features.json" <<'EOF'
{"base": "develop abc, 2026-01-01",
 "rows": [
  {"id": "A-01", "area": "Alpha", "title": "Alpha panel", "what": "Open alpha", "where": "Main", "src": "app/src/alpha.rs (a)"},
  {"id": "B-01", "area": "Beta", "title": "Export", "what": "Export the whole list to a file", "where": "List > menu", "src": "app/src/other.rs (x)"},
  {"id": "C-01", "area": "Gamma", "title": "Rename the gamma view", "what": "Rename", "where": "Gamma", "src": "app/src/gamma.rs (c)"},
  {"id": "D-01", "area": "Delta", "title": "Delta", "what": "Delta", "where": "Delta", "src": "app/src/delta.rs (d)", "mr": [42]},
  {"id": "F-01", "area": "Alpha", "title": "Alpha other", "what": "x", "where": "x", "src": "app/src/alpha.rs (untouched_fn)"},
  {"id": "G-01", "area": "Alpha", "title": "Alpha deep", "what": "x", "where": "x", "src": "app/src/alpha.rs (mod_x::a)"},
  {"id": "H-01", "area": "Hello", "title": "Greeting", "what": "Say \"hello there\" now", "where": "Hello", "src": "app/src/x.rs"},
  {"id": "L-01", "area": "Lib", "title": "Lib", "what": "x", "where": "x", "src": "lib.rs"},
  {"id": "E-01", "area": "Beta", "title": "Old button", "what": "Press the old button", "where": "Beta", "src": "app/src/none.rs"}
 ],
 "aliases": {"OLD-01": "A-01"}}
EOF
run() { out="$(python3 "$FR" "$@" 2>"$D/err")"; rc=$?; }

run rows "$D/features.json" "$R" v1.0.0 "$HEAD" --release 1.1.0
[ "$rc" = 0 ] && ok "rows: runs" || bad "rows: rc $rc ($(cat "$D/err"))"
printf '%s\n' "$out" > "$D/fm.md"
grep -q '^release: 1.1.0$' "$D/fm.md" && grep -q "^head: $HEAD$" "$D/fm.md" && grep -q '^tag: v1.0.0$' "$D/fm.md" && ok "rows: header names the release, the head and the tag" || bad "rows: header ($(head -6 "$D/fm.md"))"
grep -q '^| A-01 |.*file app/src/alpha.rs' "$D/fm.md" && ok "rows: a row whose source file changed is in, with the reason" || bad "rows: file match"
awk '/^## Walk/{w=1} /^## File matches only/{w=0} w' "$D/fm.md" > "$D/walk.md"; awk '/^## File matches only/{f=1} f' "$D/fm.md" > "$D/files.md"
grep -q '^| B-01 ' "$D/walk.md" && ! grep -q '^| A-01 ' "$D/walk.md" && ok "rows: the walk table holds the string matches, not the file-only ones" || bad "rows: walk table"
grep -q '^| A-01 ' "$D/files.md" && ! grep -q '^| B-01 ' "$D/files.md" && ok "rows: file-only matches go to their own table for the host" || bad "rows: file-only table"
grep -q '^| B-01 |.*string "Export the whole list"' "$D/fm.md" && ok "rows: a UI string added since the tag maps to the row that shows it" || bad "rows: string match"
python3 - "$D/features.json" > "$D/many.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
for i in range(6): d["rows"].append({"id":"M-%02d"%i,"area":"M","title":"m","what":"Export the whole list again","where":"m","src":"none.rs"})
print(json.dumps(d))
PY
run rows "$D/many.json" "$R" v1.0.0 "$HEAD" --release 1.1.0
! printf '%s\n' "$out" | grep -q 'string "Export the whole list"' && grep -q 'common' "$D/err" && ok "rows: a string found in more than 5 rows is too common and is left out (and said so)" || bad "rows: common string cap"
run rows "$D/many.json" "$R" v1.0.0 "$HEAD" --release 1.1.0 --max-rows-per-string 10
printf '%s\n' "$out" | grep -q '^| M-05 |.*string' && ok "rows: --max-rows-per-string raises the cap" || bad "rows: cap option"
! grep -q '^| E-01 ' "$D/fm.md" && ok "rows: a string that was already there before the tag does not count" || bad "rows: old string matched"
! grep -q '^| C-01 ' "$D/fm.md" && ok "rows: strings in test files do not count" || bad "rows: test-file string matched"
! grep -q '^| D-01 ' "$D/fm.md" && ok "rows: an mr column without --mrs does not count" || bad "rows: mr matched without --mrs"
! grep -q '^| F-01 ' "$D/fm.md" && ok "rows: a changed file counts only when one of the row's symbols is in the changed lines" || bad "rows: symbol not touched but matched"
grep -q '^| G-01 |.*file app/src/alpha.rs' "$D/fm.md" && ok "rows: a path-style symbol matches on its last part" || bad "rows: path symbol"
grep -q '^| H-01 |.*string' "$D/fm.md" && ok "rows: a string with escaped quotes matches the plain text" || bad "rows: escaped quotes"
! grep -q 'Press the old button' "$D/fm.md" && ok "rows: quoted prose in docs is not a UI string" || bad "rows: docs prose matched"
grep -q '^rows: 4 of 9 (walk 2, file matches only 2)$' "$D/fm.md" && ok "rows: counts the rows found and the rows in the data file" || bad "rows: count line ($(grep '^rows:' "$D/fm.md"))"
grep -q '^source: .*features.json (develop abc, 2026-01-01)$' "$D/fm.md" && ok "rows: names the data file and its base" || bad "rows: source line"
T2="$D/tonly"; mkdir -p "$T2/app/tests" "$T2/app/src"; git -C "$T2" init -q -b develop
printf 'fn a() {}\n' > "$T2/app/src/alpha.rs"; git -C "$T2" add . ; git -C "$T2" -c user.name=t -c user.email=t@example.com commit -qm a; git -C "$T2" tag v1.0.0
printf 'fn t() { s("Export the whole list"); }\n' > "$T2/app/tests/t.rs"; git -C "$T2" add . ; git -C "$T2" -c user.name=t -c user.email=t@example.com commit -qm t
run rows "$D/features.json" "$T2" v1.0.0 HEAD --release 1.1.0
[ "$rc" = 0 ] && ! printf '%s\n' "$out" | grep -q 'string' && ok "rows: a change only in test files adds no strings" || bad "rows: tests-only change scanned tests (rc $rc)"
mkdir -p "$T2/x"; printf 'fn l() {}\n' > "$T2/x/lib.rs"; git -C "$T2" add . ; git -C "$T2" -c user.name=t -c user.email=t@example.com commit -qm l
run rows "$D/features.json" "$T2" v1.0.0 HEAD --release 1.1.0
! printf '%s\n' "$out" | grep -q '^| L-01 ' && ok "rows: a bare file name in src does not match any changed file of that name" || bad "rows: bare name matched x/lib.rs"
run rows "$D/features.json" "$R" v9.9.9 "$HEAD" --release 1.1.0
[ "$rc" = 2 ] && ok "rows: an unknown tag is an error" || bad "rows: unknown tag (rc $rc)"
printf '{"rows": [{"id": "X"}]}' > "$D/bad.json"; run rows "$D/bad.json" "$R" v1.0.0 "$HEAD" --release 1.1.0
[ "$rc" = 2 ] && grep -q 'src' "$D/err" && ok "rows: a data file without the needed fields is refused" || bad "rows: bad data file (rc $rc)"
run rows "$D/none.json" "$R" v1.0.0 "$HEAD" --release 1.1.0; [ "$rc" = 2 ] && ok "rows: a missing data file is an error" || bad "rows: missing data (rc $rc)"

# --mrs keeps only the changes of those MRs (their merge commits), not the whole range.
M="$D/mrs"; mkdir -p "$M/app/src"; mg() { git -C "$M" -c user.name=t -c user.email=t@example.com "$@"; }
mg init -q -b develop; printf 'fn a() {}\n' > "$M/app/src/alpha.rs"; printf 'fn b() {}\n' > "$M/app/src/beta.rs"; mg add .; mg commit -qm base; mg tag v1.0.0
mg switch -q -c f1; printf 'fn a() { let y = 2; }\n' > "$M/app/src/alpha.rs"; mg commit -qam a; mg switch -q develop
mg merge -q --no-ff f1 -m "Merge branch 'f1' into 'develop'

See merge request group/repo!41"
mg switch -q -c f2; printf 'fn b() { label("Export the whole list"); }\n' > "$M/app/src/beta.rs"; mg commit -qam b; mg switch -q develop
mg merge -q --no-ff f2 -m "Merge branch 'f2' into 'develop'

See merge request group/repo!42"
run rows "$D/features.json" "$M" v1.0.0 develop --release 1.1.0 --mrs 42
[ "$rc" = 0 ] && printf '%s\n' "$out" | grep -q '^| B-01 ' && ! printf '%s\n' "$out" | grep -q '^| A-01 ' && printf '%s\n' "$out" | grep -q '^| D-01 |.*mr !42' && ok "rows: --mrs keeps only the changes of those MRs (and the mr column matches)" || bad "rows: --mrs did not narrow (rc $rc, $(printf '%s\n' "$out" | grep '^rows:'))"
run rows "$D/features.json" "$M" v1.0.0 develop --release 1.1.0 --mrs 42,77
[ "$rc" = 2 ] && grep -q '!77' "$D/err" && ok "rows: an MR in --mrs with no merge commit in the range is an error" || bad "rows: unknown MR (rc $rc, $(cat "$D/err"))"
mg switch -q -c f3; printf 'fn a() { let z = 3; }\n' > "$M/app/src/alpha.rs"; mg commit -qam c; mg switch -q develop
mg merge -q --no-ff f3 -m "Merge branch 'f3' into 'develop'

Closes !41 again
See merge request group/repo!43"
run rows "$D/features.json" "$M" v1.0.0 develop --release 1.1.0 --mrs 41
[ "$rc" = 0 ] && printf '%s\n' "$out" | grep -q '^| A-01 ' && ok "rows: only a 'See merge request' line names the MR, not a mention elsewhere" || bad "rows: MR mention (rc $rc, $(cat "$D/err"))"
run rows "$D/features.json" "$M" v1.0.0 develop --release 1.1.0 --mrs abc
[ "$rc" = 2 ] && ok "rows: --mrs with no number in it is an error" || bad "rows: empty --mrs (rc $rc)"
# --since-verify: a re-run walks only what changed since the last verified head.
V="$D/rel-v/1.1.0"; mkdir -p "$V"; mid="$(mg rev-parse develop~1)"
printf 'release: 1.1.0\nhead: %s\nverify-head: %s\n' "$(mg rev-parse develop)" "$mid" > "$V/state.md"
run rows "$D/features.json" "$M" --since-verify "$V" develop --release 1.1.0
[ "$rc" = 0 ] && printf '%s\n' "$out" | grep -q "^tag: $mid$" && printf '%s\n' "$out" | grep -q '^| A-01 ' && ! printf '%s\n' "$out" | grep -q '^| B-01 ' && ok "rows: --since-verify starts at the verify head in state.md" || bad "rows: --since-verify (rc $rc, $(cat "$D/err"))"
printf 'release: 1.1.0\nhead: %s\nverify-head: %s\n' "$(mg rev-parse develop)" "$(mg rev-parse develop~1)" > "$V/state.md"
run rows "$D/features.json" "$M" --since-verify "$V" develop --release 1.1.0 --mrs 41,43
[ "$rc" = 0 ] && grep -q '!41' "$D/err" && printf '%s\n' "$out" | grep -q '^| A-01 ' && ! printf '%s\n' "$out" | grep -q '^| B-01 ' && ok "rows: on a re-run an MR merged before the verify head is noted, not an error" || bad "rows: --since-verify with --mrs (rc $rc, $(cat "$D/err"))"
run rows "$D/features.json" "$M" --since-verify "$V" develop --release 1.1.0 --mrs 42,43
[ "$rc" = 0 ] && grep -q '!42' "$D/err" && ! printf '%s\n' "$out" | grep -q '^| D-01 ' && ok "rows: on a re-run, a row matched only by an MR merged before the verify head is left out" || bad "rows: re-run keeps an old MR's row (rc $rc, $(printf '%s\n' "$out" | grep '^| D-01'))"
run rows "$D/features.json" "$M" --since-verify "$V" v1.0.0 develop --release 1.1.0
[ "$rc" = 2 ] && ok "rows: --since-verify together with a tag is an error" || bad "rows: --since-verify plus tag (rc $rc)"
printf 'release: 1.1.0\nhead: x\n' > "$V/state.md"; run rows "$D/features.json" "$M" --since-verify "$V" develop --release 1.1.0
[ "$rc" = 2 ] && grep -q 'verify-head' "$D/err" && ok "rows: --since-verify without a verify-head line is an error" || bad "rows: --since-verify no line (rc $rc)"

# check: the walk refuses a release folder whose release or head does not match
F="$D/rel/1.1.0"; mkdir -p "$F"; cp "$D/fm.md" "$F/feature-map.md"
printf 'release: 1.1.0\nhead: %s\n\nstep 3: running\n' "$HEAD" > "$F/state.md"
run check "$F" 1.1.0 "$HEAD"; [ "$rc" = 0 ] && ok "check: a matching folder passes" || bad "check: match (rc $rc, $out $(cat "$D/err"))"
run check "$F" 1.1.0 "${HEAD:0:12}"; [ "$rc" = 0 ] && ok "check: a short sha of the same head passes" || bad "check: short sha (rc $rc)"
run check "$F" 1.2.0 "$HEAD"; [ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'release' && ok "check: another release is refused" || bad "check: release mismatch (rc $rc)"
run check "$F" 1.1.0 0123456789abcdef; [ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'head' && ok "check: another head is refused" || bad "check: head mismatch (rc $rc)"
printf 'step 3: from an older run\n' > "$F/state.md"; run check "$F" 1.1.0 "$HEAD"
[ "$rc" = 1 ] && ok "check: a state.md without release and head lines is refused" || bad "check: old state.md (rc $rc)"
printf 'release: 1.1.0\nhead: %s\n' "$HEAD" > "$F/state.md"; rm "$F/feature-map.md"; run check "$F" 1.1.0 "$HEAD"
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'feature-map.md' && ok "check: a missing feature-map.md is refused" || bad "check: missing feature-map (rc $rc)"
cp "$D/fm.md" "$F/feature-map.md"; printf 'release: 1.1.0\nhead: 0123456789abcdef\n\n## Manual tier (pb-app-walk)\n' > "$F/verify.md"; run check "$F" 1.1.0 "$HEAD"
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'verify.md is for head' && ok "check: a verify.md from another head is refused" || bad "check: stale verify.md (rc $rc, $out)"
printf 'release: 1.1.0\nhead: %s\n\n## Manual tier (pb-app-walk)\n\n| row | result | evidence |\n|---|---|---|\n| B-01 | pass | shot.png |\n' "$HEAD" > "$F/verify.md"
run pending "$F"; [ "$rc" = 0 ] && ! printf '%s\n' "$out" | grep -q '^B-01' && printf '%s\n' "$out" | grep -q '^H-01' && ok "pending: lists the Walk rows with no result under the Manual tier heading" || bad "pending ($out)"
printf '| H-01 | not run: not reached | |\n' >> "$F/verify.md"
run pending "$F"; [ "$rc" = 0 ] && printf '%s\n' "$out" | grep -q '^H-01' && ok "pending: a row marked not reached is still pending" || bad "pending: not reached ($out)"
cp "$F/feature-map.md" "$D/fm-keep.md"; printf 'release: 1.1.0\nhead: %s\n\n| id | area |\n' "$HEAD" > "$F/feature-map.md"
run pending "$F"; [ "$rc" = 2 ] && grep -q '## Walk' "$D/err" && ok "pending: a feature-map.md without a Walk table is an error" || bad "pending: no Walk table (rc $rc)"
cp "$D/fm-keep.md" "$F/feature-map.md"
run check "rel/1.1.0" 1.1.0 "$HEAD"; [ "$rc" = 2 ] && ok "check: a relative folder path is refused" || bad "check: relative path (rc $rc)"
run; [ "$rc" = 2 ] && ok "usage: no command is a usage error" || bad "usage (rc $rc)"

echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
