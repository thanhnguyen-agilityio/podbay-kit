#!/bin/bash
# Tests pb-merge-check.sh and pb-tier.sh with a fake glab and a throwaway git repo.
# Usage: test-merge-check.sh   (prints ok/FAIL per case and a passed/failed line; exit 1 on any failure)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
MC="$HERE/pb-merge-check.sh"; TIER="$HERE/pb-tier.sh"
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); printf 'ok    %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL  %s\n' "$1"; }

# Repo: origin/feat/epic, then a change on top (head). A second change touches a sensitive path.
R="$D/repo"; git init -q -b main "$R"; cd "$R" || exit 1
git -c user.name=t -c user.email=t@x commit -q --allow-empty -m base
git branch feat/epic; git update-ref refs/remotes/origin/feat/epic feat/epic; git update-ref refs/remotes/origin/develop feat/epic; git update-ref refs/remotes/origin/main feat/epic; git update-ref refs/remotes/origin/int/grp feat/epic
git switch -q -c fix/one; mkdir -p src/ui docs; echo a > src/ui/table.rs; git add .; git -c user.name=t -c user.email=t@x commit -q -m change
HEAD_SHA="$(git rev-parse HEAD)"
git switch -q -c fix/two; mkdir -p src/net; echo b > src/net/peer.rs; git add .; git -c user.name=t -c user.email=t@x commit -q -m net
NET_SHA="$(git rev-parse HEAD)"
git switch -q -c fix/docs feat/epic; mkdir -p docs; echo e > docs/guide.md; git add docs/guide.md; git -c user.name=t -c user.email=t@x commit -q -m docs
DOCS_SHA="$(git rev-parse HEAD)"
git switch -q -c fix/fc fix/one; echo a2 > src/ui/table.rs; git -c user.name=t -c user.email=t@x commit -q -am fix
FIX_SHA="$(git rev-parse HEAD)"
echo a3 > src/ui/table.rs; git -c user.name=t -c user.email=t@x commit -q -am fix2
FIX2_SHA="$(git rev-parse HEAD)"
echo a4 > src/ui/table.rs; git -c user.name=t -c user.email=t@x commit -q -am fix3
FIX3_SHA="$(git rev-parse HEAD)"
git switch -q -c fix/docs-fc fix/docs; echo f > docs/guide.md; git -c user.name=t -c user.email=t@x commit -q -am docsfix
DFIX_SHA="$(git rev-parse HEAD)"
git switch -q fix/one
mkdir -p .podbay/review .podbay/ci "$D/notes"; printf '.podbay/\n' >> .git/info/exclude

# Fake glab: MR 1 = head of fix/one into feat/epic; 2 = into main; 3 = sensitive (fix/two); 4 = sensitive with label; 5 = merged.
mkdir -p "$D/bin"
PIC="![after](/uploads/0123456789abcdef0123456789abcdef/after.png)"
exec 3>&2 2>"$D/glab.err"
cat > "$D/bin/glab" <<FAKE
#!/bin/bash
if [ "\$1 \$2" = "mr view" ]; then
  case "\$3" in
    1) echo '{"state":"opened","sha":"$HEAD_SHA","description":"$PIC","target_branch":"feat/epic","labels":[]}' ;;
    2) echo '{"state":"opened","sha":"$HEAD_SHA","description":"$PIC","target_branch":"main","labels":[]}' ;;
    3) echo '{"state":"opened","sha":"$NET_SHA","description":"$PIC","target_branch":"feat/epic","labels":[]}' ;;
    4) echo '{"state":"opened","sha":"$NET_SHA","description":"$PIC","target_branch":"feat/epic","labels":["human-reviewed"]}' ;;
    5) echo '{"state":"merged","sha":"$HEAD_SHA","description":"$PIC","target_branch":"feat/epic","labels":[]}' ;;
    6) echo '{"state":"opened","sha":"$NET_SHA","description":"$PIC","target_branch":"develop","labels":["area:network","human-reviewed"]}' ;;
    7) echo '{"state":"opened","sha":"$HEAD_SHA","description":"$PIC","target_branch":"feat/epic","labels":[]}' ;;
    8) echo '{"state":"opened","sha":"feat/x","description":"$PIC","target_branch":"feat/epic","labels":[]}' ;;
    10) echo '{"state":"opened","sha":"$DOCS_SHA","description":"$PIC","target_branch":"feat/epic","labels":[]}' ;;
    13) echo '{"state":"opened","sha":"$NET_SHA","description":"$PIC","target_branch":"develop","labels":["needs-human"]}' ;;
    14) echo '{"state":"opened","sha":"$NET_SHA","description":"$PIC","target_branch":"develop","labels":["pb::human-reviewed"]}' ;;
    15) echo '{"state":"opened","sha":"$NET_SHA","description":"$PIC","target_branch":"develop","labels":[]}' ;;
    16) echo '{"state":"opened","sha":"$NET_SHA","description":"$PIC","target_branch":"develop","labels":["human-reviewed"]}' ;;
    17) echo '{"state":"opened","sha":"$NET_SHA","description":"$PIC","target_branch":"main","labels":[]}' ;;
    18) echo '{"state":"opened","sha":"$NET_SHA","description":"$PIC","target_branch":"main","labels":["human-reviewed"]}' ;;
    11) echo '{"state":"opened","sha":"$HEAD_SHA","description":"$PIC","target_branch":"develop","labels":[]}' ;;
    12) echo '{"state":"opened","sha":"$HEAD_SHA","description":"$PIC","target_branch":"fix/other-worker","labels":[]}' ;;
    19) echo '{"state":"opened","sha":"$HEAD_SHA","description":"$PIC","target_branch":"feat/issue-41-slice-1","labels":[]}' ;;
    [89][0-9]) echo '{"state":"opened","sha":"'"\$(cat "$D/notes/head.\$3")"'","description":"$PIC","target_branch":"int/grp","labels":[]}' ;;
    [235][0-9]) echo '{"state":"opened","sha":"'"\$(cat "$D/notes/head.\$3")"'","description":"$PIC","target_branch":"feat/epic","labels":[]}' ;;
    40) echo '{"state":"opened","sha":"$HEAD_SHA","target_branch":"feat/epic","labels":[]}' ;;
    41) echo '{"state":"opened","sha":"$HEAD_SHA","description":"Fixes the table. Tested by hand.","target_branch":"feat/epic","labels":[]}' ;;
    42) echo '{"state":"opened","sha":"$HEAD_SHA","description":"## Test evidence\\nno visual evidence: tests only, nothing on screen changes","target_branch":"feat/epic","labels":[]}' ;;
    43) echo '{"state":"opened","sha":"$HEAD_SHA","description":"no visual evidence: <reason>","target_branch":"feat/epic","labels":[]}' ;;
    44) echo '{"state":"opened","sha":"$HEAD_SHA","description":"no visual evidence:   ","target_branch":"feat/epic","labels":[]}' ;;
    45) echo '{"state":"opened","sha":"$HEAD_SHA","description":"Video: [fix](/uploads/0123456789abcdef0123456789abcdef/fix.mp4)","target_branch":"feat/epic","labels":[]}' ;;
    46) echo '{"state":"opened","sha":"$HEAD_SHA","description":"![after](https://gitlab.example/-/project/7/uploads/0123456789abcdef0123456789abcdef/after.GIF)","web_url":"https://gitlab.example/g/p/-/merge_requests/46","target_branch":"feat/epic","labels":[]}' ;;
    47) echo '{"state":"opened","sha":"$HEAD_SHA","description":"Log: [log](/uploads/0123456789abcdef0123456789abcdef/run.txt)","target_branch":"feat/epic","labels":[]}' ;;
    48) echo '{"state":"opened","sha":"$HEAD_SHA","description":"- No visual evidence: refactor only, no screen change","target_branch":"feat/epic","labels":[]}' ;;
    49) echo '{"state":"opened","sha":"$HEAD_SHA","description":"Before: ![b](https://example.com/b.png) and the line: see no visual evidence: none","target_branch":"feat/epic","labels":[]}' ;;
    60) echo '{"state":"opened","sha":"$HEAD_SHA","description":"![a](https://evil.example/uploads/0123456789abcdef0123456789abcdef/a.png)","web_url":"https://gitlab.example/g/p/-/merge_requests/60","target_branch":"feat/epic","labels":[]}' ;;
    61) echo '{"state":"opened","sha":"$HEAD_SHA","description":"\`\`\`\\n![a](/uploads/0123456789abcdef0123456789abcdef/a.png)\\n\`\`\`","web_url":"https://gitlab.example/g/p/-/merge_requests/61","target_branch":"feat/epic","labels":[]}' ;;
    62) echo '{"state":"opened","sha":"$HEAD_SHA","description":"<!-- ![a](/uploads/0123456789abcdef0123456789abcdef/a.png) -->","web_url":"https://gitlab.example/g/p/-/merge_requests/62","target_branch":"feat/epic","labels":[]}' ;;
    63) echo '{"state":"opened","sha":"$HEAD_SHA","description":"[r](/uploads/0123456789abcdef0123456789abcdef/report.png.exe)","web_url":"https://gitlab.example/g/p/-/merge_requests/63","target_branch":"feat/epic","labels":[]}' ;;
    64) echo '{"state":"opened","sha":"$HEAD_SHA","description":"no visual evidence: n/a","web_url":"https://gitlab.example/g/p/-/merge_requests/64","target_branch":"feat/epic","labels":[]}' ;;
    65) echo '{"state":"opened","sha":"$HEAD_SHA","description":"no visual evidence: refactor","web_url":"https://gitlab.example/g/p/-/merge_requests/65","target_branch":"feat/epic","labels":[]}' ;;
    66) echo '{"state":"opened","sha":"$HEAD_SHA","description":"**no visual evidence**: tests only, no screen changes","web_url":"https://gitlab.example/g/p/-/merge_requests/66","target_branch":"feat/epic","labels":[]}' ;;
    67) echo '{"state":"opened","sha":"$HEAD_SHA","description":"![a](/-/project/12/uploads/0123456789abcdef0123456789abcdef/after.png \"after the fix\")","web_url":"https://gitlab.example/g/p/-/merge_requests/67","target_branch":"feat/epic","labels":[]}' ;;
    68) echo '{"state":"opened","sha":"$HEAD_SHA","description":"\`![a](/uploads/0123456789abcdef0123456789abcdef/a.png)\`","web_url":"https://gitlab.example/g/p/-/merge_requests/68","target_branch":"feat/epic","labels":[]}' ;;
    69) echo '{"state":"opened","sha":"$HEAD_SHA","description":"\`\`\`\\nno visual evidence: tests only, nothing on screen\\n\`\`\`","web_url":"https://gitlab.example/g/p/-/merge_requests/69","target_branch":"feat/epic","labels":[]}' ;;
    70) echo '{"state":"opened","sha":"$HEAD_SHA","description":"- [x] no visual evidence: tests only, nothing on screen","target_branch":"feat/epic","labels":[]}' ;;
    71) echo '{"state":"opened","sha":"$HEAD_SHA","description":"1. no visual evidence: tests only, nothing on screen","target_branch":"feat/epic","labels":[]}' ;;
    72) echo '{"state":"opened","sha":"$HEAD_SHA","description":"## No visual evidence: CI change, nothing on screen","target_branch":"feat/epic","labels":[]}' ;;
    73) echo '{"state":"opened","sha":"$HEAD_SHA","description":"no visual evidence: n/a n/a n/a","target_branch":"feat/epic","labels":[]}' ;;
    74) echo '{"state":"opened","sha":"$HEAD_SHA","description":"no visual evidence: <reason> for tests","target_branch":"feat/epic","labels":[]}' ;;
    75) echo '{"state":"opened","sha":"$HEAD_SHA","description":"no visual evidence: refactor Vec<u8> helpers, tests only","target_branch":"feat/epic","labels":[]}' ;;
    76) echo '{"state":"opened","sha":"$HEAD_SHA","description":"\`\`\`\\n![a](/uploads/0123456789abcdef0123456789abcdef/a.png)","target_branch":"feat/epic","labels":[]}' ;;
    77) echo '{"state":"opened","sha":"$HEAD_SHA","description":"\`\`\`\\ncode\\n\`\`\`\\n![a](/uploads/0123456789abcdef0123456789abcdef/a.png)","target_branch":"feat/epic","labels":[]}' ;;
    78) echo '{"state":"opened","sha":"$HEAD_SHA","description":"Use \`code\` here. ![a](/uploads/0123456789abcdef0123456789abcdef/a.png)","target_branch":"feat/epic","labels":[]}' ;;
    *) exit 1 ;;
  esac
  exit 0
fi
[ "\$1" = api ] && { case "\$2" in projects/*/merge_requests/[23589][0-9]/notes*) n="\${2#*merge_requests/}"; n="\${n%%/*}"; pg=1; case "\$2" in *[?\&]page=*) pg="\${2##*[?\&]page=}" ;; esac
    if [ -f "$D/notes/\$n.p\$pg.json" ]; then cat "$D/notes/\$n.p\$pg.json"; elif [ "\$pg" = 1 ]; then cat "$D/notes/\$n.json" 2>/dev/null || echo '[]'; else echo '[]'; fi ;; projects/*/merge_requests/7/notes*) echo '[{"body":"Isolated review, round 1, commit ${HEAD_SHA:0:7}\\n\\nNo findings."}]' ;; projects/*/notes*) echo '[]' ;; *) echo '{"id":1}' ;; esac; exit 0; }
exit 1
FAKE
exec 2>&3 3>&-
chmod +x "$D/bin/glab"; export PATH="$D/bin:$PATH"

review() { printf 'Findings: none.\nReviewer: fresh agent, claude-opus-5-5, 2026-11-21, head %s\n' "${1:0:7}" > .podbay/review/fix-one-2026-11-21-r1.md; }
ci() { printf 'PBCI-HEAD sha=%s checkout=x target=y\npb-ci %s build=pass clippy=pass test=%s mesh=pass total=1s\n' "$1" "${1:0:12}" "${2:-pass}" > ".podbay/ci/${1:0:12}.log"; }
# mc <want-rc> <label> <iid> [grep pattern in output]
mc() { local out rc; out="$("$MC" "$3" -R group/project --checkout "$R" 2>&1)"; rc=$?
  if [ "$rc" = "$1" ] && { [ -z "${4:-}" ] || printf '%s' "$out" | grep -q -- "$4"; }; then ok "$2"; else bad "$2 (rc $rc: $(printf '%s' "$out" | grep -m1 -E 'FAIL|merge-check|usage' | cut -c1-110))"; fi; }

mc 1 "no review and no pb-ci: blocked" 1 "no isolated review"
review "$HEAD_SHA"
mc 1 "review but no pb-ci log: blocked" 1 "no pb-ci log"
ci "$HEAD_SHA" fail
mc 1 "pb-ci failed on head: blocked" 1 "pb-ci failed"
ci "$HEAD_SHA" pass
mc 0 "review, pb-ci and head match: pass, pinned to the head" 1 "--sha $HEAD_SHA"
# T62 (2026-12-04): every MR shows visual evidence, or the line "no visual evidence: <reason>".
mc 1 "no description: blocked, no visual evidence" 40 "no visual evidence"
mc 1 "description without a picture or the line: blocked" 41 "no visual evidence"
mc 0 "the line no visual evidence with a reason: pass" 42 "--sha $HEAD_SHA"
mc 1 "the line with the placeholder <reason>: blocked" 43 "no visual evidence"
mc 1 "the line with an empty reason: blocked" 44 "no visual evidence"
mc 0 "an uploaded video: pass" 45 "--sha $HEAD_SHA"
mc 0 "an uploaded picture on a full GitLab URL, upper-case extension: pass" 46 "--sha $HEAD_SHA"
mc 1 "an uploaded text file is not a picture: blocked" 47 "no visual evidence"
mc 0 "the line in a list item, any case: pass" 48 "--sha $HEAD_SHA"
mc 1 "a picture not uploaded to GitLab, and the words mid-line: blocked" 49 "no visual evidence"
mc 1 "an upload path on another host: blocked" 60 "no visual evidence"
mc 1 "a picture inside a code fence: blocked" 61 "no visual evidence"
mc 1 "a picture inside an HTML comment: blocked" 62 "no visual evidence"
mc 1 "a double extension (.png.exe): blocked" 63 "no visual evidence"
mc 1 "the line with n/a as the reason: blocked" 64 "no visual evidence"
mc 1 "the line with a one-word reason: blocked" 65 "no visual evidence"
mc 0 "the line with the bold closing before the colon: pass" 66 "--sha $HEAD_SHA"
mc 0 "a picture on the /-/project/<id>/uploads/ path with a title: pass" 67 "--sha $HEAD_SHA"
mc 1 "a picture inside inline code: blocked" 68 "no visual evidence"
mc 1 "the line inside a code fence: blocked" 69 "no visual evidence"
mc 0 "the line as a ticked checklist item: pass" 70 "--sha $HEAD_SHA"
mc 0 "the line as a numbered item: pass" 71 "--sha $HEAD_SHA"
mc 0 "the line as a heading: pass" 72 "--sha $HEAD_SHA"
mc 1 "the line with one word repeated: blocked" 73 "no visual evidence"
mc 1 "the line with the placeholder plus words: blocked" 74 "no visual evidence"
mc 0 "a reason with a generic type (Vec<u8>): pass" 75 "--sha $HEAD_SHA"
mc 1 "a picture after an unclosed code fence: blocked" 76 "no visual evidence"
mc 0 "a picture after a closed code fence: pass" 77 "--sha $HEAD_SHA"
mc 0 "a picture after inline code on the same line: pass" 78 "--sha $HEAD_SHA"
# The fake glab must print the descriptions with their backticks: no command substitution while it is written.
grep -q 'command substitution' "$D/glab.err" 2>/dev/null && bad "fake glab written without shell errors" || ok "fake glab written without shell errors"
review "$NET_SHA"
mc 1 "review of another commit: blocked" 1 "no isolated review of head"
review "$HEAD_SHA"
printf 'PBCI-HEAD sha=%s\npb-ci %s build=pass total=1s\n' "$NET_SHA" "${HEAD_SHA:0:12}" > ".podbay/ci/${HEAD_SHA:0:12}.log"
mc 1 "pb-ci log built from another commit: blocked" 1 "another commit"
ci "$HEAD_SHA" pass
mc 1 "target main: a person merges" 2 "a person merges"
mc 1 "target develop: a person merges" 11 "a person merges"
mc 1 "target fix/other-worker: no epic branch, the guard would block" 12 "epic or feature integration branch"
mc 1 "target feat/issue-*: a ticket branch, not an epic" 19 "target feat/issue-41-slice-1: a skill merges only"
mc 1 "MR not open: blocked" 5 "not open"
review "$NET_SHA"; ci "$NET_SHA" pass
mc 0 "sensitive change into an epic without human-reviewed: pass" 3 "merge-check: OK"
mc 1 "sensitive change into develop without human-reviewed: blocked" 15 "label human-reviewed"
mc 1 "sensitive change into develop with human-reviewed: label ok, a person still merges" 16 "ok    sensitive change has human-reviewed"
mc 0 "sensitive change into an epic with human-reviewed: pass" 4 "merge-check: OK"
mc 1 "sensitive change into develop, another label next to human-reviewed: label ok" 6 "ok    sensitive change has human-reviewed"
mc 1 "sensitive change into main without human-reviewed: blocked" 17 "label human-reviewed"
mc 1 "sensitive change into main with human-reviewed: label ok, a person still merges" 18 "ok    sensitive change has human-reviewed"
mc 1 "needs-human is never approval (develop): blocked" 13 "label human-reviewed"
mc 1 "the old pb::human-reviewed no longer counts (develop): blocked" 14 "label human-reviewed"
mc 2 "MR head that is not a full sha: refused" 8 "no head sha"
review "$HEAD_SHA"
printf 'PBCI-HEAD sha=%s\npb-ci %s total=1s\n' "$HEAD_SHA" "${HEAD_SHA:0:12}" > ".podbay/ci/${HEAD_SHA:0:12}.log"
mc 1 "pb-ci log with no build and test steps: blocked" 1 "build=pass"
printf 'PBCI-HEAD sha=%s\nPBCI build=pass\n' "$HEAD_SHA" > ".podbay/ci/${HEAD_SHA:0:12}.log"
mc 1 "pb-ci log with no summary (run not finished): blocked" 1 "no summary"
ci "$HEAD_SHA" pass
rm -f .podbay/review/*.md; printf 'Notes: we are ahead, head %s\n' "${HEAD_SHA:0:7}" > .podbay/review/other.md
mc 1 "a line that is not the Reviewer line does not count as a review" 1 "no isolated review of head"
rm -f .podbay/review/*.md
mc 0 "review found in an MR note: pass" 7 "MR note"
review "$HEAD_SHA"
printf '**Reviewer:** "fresh agent, claude-opus-5-5, 2026-11-22, head %s".\n' "${HEAD_SHA:0:7}" > .podbay/review/fix-one-2026-11-22-r2.md; rm -f .podbay/review/fix-one-2026-11-21-r1.md
mc 0 "bold Reviewer line from the reviewer prompt counts" 1 "merge-check: OK"
printf 'PBCI-HEAD sha=%s\npb-ci %s build=pass test=pass total=1s\n' "$HEAD_SHA" "${HEAD_SHA:0:12}" > ".podbay/ci/${HEAD_SHA:0:12}.log"
mc 1 "pb-ci summary without clippy=pass: blocked" 1 "clippy=pass"
ci "$HEAD_SHA" pass
printf 'Reviewer: fresh agent, claude-opus-5-5, 2026-11-22, head %s\n' "${DOCS_SHA:0:7}" > .podbay/review/fix-docs-r1.md
mc 0 "light (docs-only) change with a review and no pb-ci log: pass" 10 "pb-ci optional"
printf 'PBCI-HEAD sha=%s\npb-ci %s build=fail total=1s\n' "$DOCS_SHA" "${DOCS_SHA:0:12}" > ".podbay/ci/${DOCS_SHA:0:12}.log"
mc 1 "light change whose pb-ci log failed: blocked" 10 "pb-ci failed"
mc 2 "unknown MR: usage error" 9

# Fix-check after the last allowed round. MR 2x: head from $D/notes/head.2x, notes from $D/notes/2x.json.
# fc <iid> <head sha> <note body>...: one MR note per body (a JSON list).
fc() { local iid="$1" h="$2"; shift 2; printf '%s' "$h" > "$D/notes/head.$iid"; python3 -c 'import json,sys; print(json.dumps([{"body": b} for b in sys.argv[1:]]))' "$@" > "$D/notes/$iid.json"; }
rnd() { printf '### Isolated review, round %s, commit %s\nFresh agent, claude-opus-5-5, 2026-12-02.\n\n**Handling:** fixed in the next commit.' "$1" "${2:0:7}"; }
fcn() { printf '## Isolated fix-check, after round %s, commit %s, covers %s..%s\nFresh agent, claude-opus-5-5, 2026-12-02. Input: the fix diff and the round %s findings.\n\n%s' "$1" "${3:0:7}" "${2:0:7}" "${3:0:7}" "$1" "${4:-**Verdict: clean.**}"; }
rm -f .podbay/review/*.md; ci "$FIX_SHA" pass; ci "$FIX2_SHA" pass
fc 20 "$FIX_SHA" "$(rnd 1 "$HEAD_SHA")" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")"
mc 0 "fix-check (the !260 form) after the last round, base covered by that round: pass" 20 "isolated fix-check covers head"
fc 21 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")"
mc 1 "fix commit after the last round and no fix-check: blocked" 21 "no isolated review of head"
fc 22 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$NET_SHA" "$FIX_SHA")"
mc 1 "fix-check whose base no round note covers: blocked" 22 "fix-check"
fc 23 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" '**Verdict: findings.** src/ui/table.rs:1 drops the second row.')"
mc 1 "fix-check with findings: blocked, goes to a person" 23 "not clean"
fc 24 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(printf '### Isolated review, round 2, commit %s, covers %s..%s\n\n**Verdict: clean.**' "${FIX_SHA:0:7}" "${HEAD_SHA:0:7}" "${FIX_SHA:0:7}")"
mc 1 "a round note forged as a fix-check counts as neither: blocked" 24 "no isolated review of head"
fc 25 "$FIX2_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA")"
mc 0 "fix-check chain: a second clean fix-check on the first one's commit: pass" 25 "isolated fix-check chain covers head"
fc 26 "$FIX_SHA" "$(rnd 1 "$HEAD_SHA")" "$(fcn 1 "$HEAD_SHA" "$FIX_SHA")"
mc 1 "fix-check after round 1 of 2 (not the last round): blocked" 26 "fix-check"
fc 27 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" '**Verdict: findings.**')" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")"
mc 1 "a later clean fix-check does not clear an earlier one with findings" 27 "not clean"
fc 28 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$(printf '**Verdict: clean.**\nVerdict: findings')")"
mc 1 "fix-check with two Verdict lines: blocked" 28 "not clean"
fc 29 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(printf '%s\n### Isolated review, round 2, commit %s' "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" '**Verdict: findings.**')" "${FIX_SHA:0:7}")"
mc 1 "a round heading inside a fix-check note is not a round note" 29 "not clean"
fc 20 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" 'Verdict: clean')"
mc 0 "plain 'Verdict: clean' line: pass" 20 "isolated fix-check covers head"
fc 21 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" 'verdict: Clean.')"
mc 1 "verdict is case-sensitive: blocked" 21 "not clean"
fc 22 "$FIX_SHA" "$(rnd 2 "$FIX_SHA")" "$(fcn 2 "$FIX_SHA" "$FIX_SHA")"
mc 0 "round note on the head still passes on its own" 22 "isolated review covers head"
fc 23 "$FIX_SHA" "$(rnd 2 "$FIX2_SHA")" "$(fcn 2 "$FIX2_SHA" "$FIX_SHA")"
mc 1 "fix-check whose base is not an ancestor of the head: blocked" 23 "fix-check"
fc 24 "$FIX_SHA" "$(rnd 3 "$HEAD_SHA")" "$(fcn 3 "$HEAD_SHA" "$FIX_SHA")"
out="$(PB_REVIEW_MAX_ROUNDS=3 "$MC" 24 -R group/project --checkout "$R" 2>&1)"; [ $? -eq 0 ] && ok "fix-check after round 3 with PB_REVIEW_MAX_ROUNDS=3: pass" || bad "fix-check after round 3 with PB_REVIEW_MAX_ROUNDS=3: pass ($(printf '%s' "$out" | grep -m1 FAIL))"
mc 1 "fix-check after round 3 with the default limit 2: blocked" 24 "fix-check"
fc 25 "$DFIX_SHA" "$(rnd 1 "$DOCS_SHA")" "$(fcn 1 "$DOCS_SHA" "$DFIX_SHA")"
mc 0 "light change: fix-check after round 1 (its limit): pass" 25 "isolated fix-check covers head"
fc 26 "$DFIX_SHA" "$(rnd 2 "$DOCS_SHA")" "$(fcn 2 "$DOCS_SHA" "$DFIX_SHA")"
mc 1 "light change: fix-check after round 2 (past its limit of 1): blocked" 26 "fix-check"
printf 'Reviewer: fresh agent, claude-opus-5-5, 2026-12-02, fix-check %s..%s\n**Verdict: findings.**\n' "${HEAD_SHA:0:7}" "${FIX_SHA:0:7}" > .podbay/review/fix-fc-2026-12-02-fc2.md
fc 27 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")"
mc 1 "a saved fix-check report is not a review of the head" 27 "no isolated review of head"
rm -f .podbay/review/fix-fc-2026-12-02-fc2.md
fc 30 "$FIX2_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")" "$(printf '### Isolated review, round 2, commit %s\nClean rebase of the round 2 review on %s; no code change (range-diff empty).' "${FIX_SHA:0:7}" "${HEAD_SHA:0:7}")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA")"
mc 0 "two fix-checks with a carry-over note between them: pass (the carry-over covers the second base)" 30 "isolated fix-check covers head"
# T62: a fix-check chain: at most two clean fix-checks, the second covers <first commit>..<head>.
ci "$FIX3_SHA" pass
fc 50 "$FIX3_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA")" "$(fcn 2 "$FIX2_SHA" "$FIX3_SHA")"
mc 1 "a third fix-check in a chain: blocked" 50 "at most two fix-checks"
fc 51 "$FIX2_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" '**Verdict: findings.**')" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA")"
mc 1 "a chain whose first fix-check has findings: blocked" 51 "not clean"
fc 52 "$FIX2_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA")"
mc 1 "a second fix-check with no first one on its base: blocked" 52 "fix-check"
fc 53 "$FIX2_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$NET_SHA" "$FIX_SHA")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA")"
mc 1 "a chain whose first fix-check has no round note on its base: blocked" 53 "fix-check"
fc 54 "$FIX2_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 1 "$HEAD_SHA" "$FIX_SHA")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA")"
mc 1 "a chain whose fix-checks name different rounds: blocked" 54 "fix-check"
fc 56 "$FIX2_SHA" "$(rnd 2 "$NET_SHA")" "$(fcn 2 "$NET_SHA" "$FIX_SHA")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA")"
mc 1 "a chain whose first base is not an earlier commit of the first fix: blocked" 56 "fix-check"
fc 57 "$FIX2_SHA" "$(rnd 2 "$HEAD_SHA")" "$(printf '## Isolated fix-check, after round 2, commit %s, covers %s..%s\n\n**Verdict: clean.**' "${FIX_SHA:0:7}" "${HEAD_SHA:0:7}" "${FIX2_SHA:0:7}")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA")"
mc 1 "a chain whose first fix-check names another covers-end: blocked" 57 "fix-check"
fc 55 "$FIX2_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX2_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")"
mc 0 "a fix-check of the head straight from the round still passes next to an older one" 55 "isolated fix-check covers head"
fc 31 "$FIX_SHA" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")" "$(rnd 2 "$HEAD_SHA")"
python3 -c 'import json,sys; print(json.dumps([{"body": "note %d" % i} for i in range(100)]))' > "$D/notes/31.p1.json"
python3 -c 'import json,sys; print(json.dumps([{"body": sys.argv[1]}, {"body": sys.argv[2]}, {"body": sys.argv[3]}]))' "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" '**Verdict: findings.**')" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")" > "$D/notes/31.p2.json"
mc 1 "a fix-check with findings on the second page of notes still blocks" 31 "not clean"
fc 32 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" '**Verdict: findings.**')"
python3 -c 'import json; print(json.dumps([{"body": "note %d" % i} for i in range(100)]))' > "$D/notes/32.p1.json"; printf 'not json' > "$D/notes/32.p2.json"
printf 'Reviewer: fresh agent, claude-opus-5-5, 2026-12-02, head %s\n' "${FIX_SHA:0:7}" > .podbay/review/fix-fc-2026-12-02-r3.md
mc 1 "notes that cannot be read never pass, even with a review file on the head" 32 "could not be read"
rm -f .podbay/review/fix-fc-2026-12-02-r3.md
fc 33 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" '**Verdict: findings.**' | sed 's/Isolated fix-check/Isolated Fix-check/')" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")"
mc 1 "a fix-check with a mistyped heading and findings still blocks" 33 "not clean"
fc 34 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$(printf '| Finding | Verdict |\n|---|---|\n| src/ui/table.rs:1 | fixed |\n\n**Verdict: clean.**')")"
mc 0 "a table with a Verdict column next to one clean verdict line: pass" 34 "isolated fix-check covers head"
fc 35 "$FIX_SHA" "$(printf '%s\nIsolated fix-check: not needed.' "$(rnd 2 "$FIX_SHA")")"
mc 0 "a round note that mentions a fix-check is still a round note" 35 "isolated review covers head"
fc 36 "$FIX_SHA" "$(printf '### Isolated review, round 2, commit %s, clean rebase of the round 2 review on %s' "${FIX_SHA:0:7}" "${HEAD_SHA:0:7}")"
mc 0 "a carry-over heading with a comma after the sha still counts" 36 "isolated review covers head"
fc 37 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")"
printf 'Reviewer: fresh agent, claude-opus-5-5, 2026-12-02, head %s\n' "${FIX_SHA:0:7}" > .podbay/review/feat-fc3-auth-2026-12-02-r1.md
mc 0 "a round file whose change name holds -fc<digit> still counts" 37 "(.podbay/review)"
rm -f .podbay/review/feat-fc3-auth-2026-12-02-r1.md
fc 38 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(printf 'Fix-check for this MR\n%s' "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" '**Verdict: findings.**' | sed 's/Isolated fix-check/Isolated Fix check/')")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")"
mc 1 "a mistyped fix-check heading with findings on a later line still blocks" 38 "not clean"
cp -R "$R" "$D/with space"; review "$HEAD_SHA"; cp .podbay/review/*.md "$D/with space/.podbay/review/"; cp .podbay/ci/*.log "$D/with space/.podbay/ci/"
out="$("$MC" 1 -R group/project --checkout "$D/with space" 2>&1)"; printf '%s' "$out" | grep -q 'covers head .*(.podbay/review)' && ok "a checkout path with a space still reads .podbay/review" || bad "a checkout path with a space still reads .podbay/review ($(printf '%s' "$out" | grep -m1 FAIL))"
out="$("$MC" 1 --checkout "$R" 2>&1)"; [ $? -eq 2 ] && ok "missing -R: usage error" || bad "missing -R: usage error"

[ "$("$TIER" --files docs/a.md site/i.html CHANGELOG.md)" = "tier=light" ] && ok "tier: docs and site only is light" || bad "tier: docs and site only is light"
[ "$("$TIER" --files src/ui/table.rs docs/a.md)" = "tier=full" ] && ok "tier: code is full" || bad "tier: code is full"
[ "$("$TIER" --files src/ui/kit/button.rs | grep -c '^sensitive:')" = 1 ] && ok "tier: UI kit is sensitive" || bad "tier: UI kit is sensitive"
[ "$("$TIER" --files Cargo.lock src/secure.rs src/state.rs | grep -c '^sensitive:')" = 3 ] && ok "tier: dependencies, auth, state are sensitive" || bad "tier: dependencies, auth, state are sensitive"
[ "$("$TIER" feat/epic "$HEAD_SHA" "$R" | head -1)" = "tier=full" ] && ok "tier from git diff" || bad "tier from git diff"

[ "$("$TIER" --files crates/x/Cargo.toml crates/x/build.rs | grep -c '^sensitive:')" = 2 ] && ok "tier: nested Cargo.toml and build.rs are sensitive" || bad "tier: nested Cargo.toml and build.rs are sensitive"
[ "$("$TIER" --files db/Migrations/001.sql src/AuthToken.rs | grep -c '^sensitive:')" = 2 ] && ok "tier: sensitive names match in any case" || bad "tier: sensitive names match in any case"
# Renamed and non-ASCII sensitive paths.
git switch -q -c fix/move feat/epic; mkdir -p src/net; echo c > src/net/p.rs; git add src/net/p.rs; git -c user.name=t -c user.email=t@x commit -q -m add
git branch -f base-move; mkdir -p docs; git mv src/net/p.rs docs/p.md; git -c user.name=t -c user.email=t@x commit -q -m move
out="$("$TIER" base-move fix/move "$R")"
printf '%s' "$out" | grep -q '^sensitive: src/net/p.rs' && ok "tier: a sensitive file moved away is still sensitive" || bad "tier: a sensitive file moved away is still sensitive (got: $(printf '%s' "$out" | tr '\n' ' '))"
echo d > "src/net/p\303\251er.rs" 2>/dev/null; printf 'x' > "src/net/péer.rs"; git add src/net; git -c user.name=t -c user.email=t@x commit -q -m accent
out="$("$TIER" fix/move~1 fix/move "$R")"
printf '%s' "$out" | grep -q '^sensitive: src/net/p' && ok "tier: a non-ASCII sensitive path is still sensitive" || bad "tier: a non-ASCII sensitive path is still sensitive (got: $(printf '%s' "$out" | tr '\n' ' '))"
git switch -q fix/one

# Task-group integration branches (int/*): a skill may merge; findings that may wait are carried to the group MR.
rm -f .podbay/review/*.md; ci "$FIX_SHA" pass; ci "$FIX2_SHA" pass; ci "$FIX3_SHA" pass
OPEN_LOW="$(printf '**Verdict: findings.**\n\nOpen findings:\n- nit: src/ui/table.rs:1 the name row is vague\n- low: docs/guide.md:3 a typo')"
OPEN_SF="$(printf '**Verdict: findings.**\n\nOpen findings:\n- should fix: src/ui/table.rs:1 drops the second row\n- nit: a vague name')"
OPEN_BL="$(printf '**Verdict: findings.**\n\nOpen findings:\n- blocker: src/ui/table.rs:1 panics on an empty list')"
fc 80 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")"
mc 0 "int/*: a clean fix-check on an integration branch: pass" 80 "integration branch"
fc 81 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$OPEN_LOW")"
mc 0 "int/*: a fix-check with only low and nit findings: pass" 81 "carry"
mc 0 "int/*: ... and it prints each finding to carry to the group MR" 81 "carry: ${FIX_SHA:0:7} low: docs/guide.md:3 a typo"
fc 82 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$OPEN_SF")"
mc 1 "int/*: a fix-check with an open should-fix: blocked" 82 "blocker or should-fix"
fc 83 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$OPEN_BL")"
mc 1 "int/*: a fix-check with an open blocker: blocked" 83 "blocker or should-fix"
fc 84 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" '**Verdict: findings.** src/ui/table.rs:1 drops the second row.')"
mc 1 "int/*: a fix-check with findings but no Open findings list: blocked" 84 "Open findings"
fc 85 "$FIX2_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$OPEN_SF")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA" "$OPEN_BL")"
mc 0 "int/*: a chain of 2 fix-checks passes whatever its findings" 85 "chain of 2 fix-checks"
mc 0 "int/*: ... and prints every open finding, blockers too" 85 "carry: ${FIX2_SHA:0:7} blocker: src/ui/table.rs:1 panics"
mc 0 "int/*: ... with the first fix-check's findings" 85 "carry: ${FIX_SHA:0:7} should fix: src/ui/table.rs:1 drops"
fc 86 "$FIX3_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA" "$OPEN_SF")" "$(fcn 2 "$FIX2_SHA" "$FIX3_SHA")"
mc 0 "int/*: a chain of 3 fix-checks also passes" 86 "chain of 3 fix-checks"
fc 87 "$FIX3_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$OPEN_LOW")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA" "$OPEN_LOW")"
mc 1 "int/*: a chain whose last fix-check is not on the head: blocked" 87 "fix-check"
ci "$FIX2_SHA" fail
mc 1 "int/*: a chain still needs pb-ci green on the head" 85 "pb-ci failed"
ci "$FIX_SHA" pass; ci "$FIX2_SHA" pass
fc 58 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$OPEN_LOW")"
mc 1 "feat/*: a fix-check with only nit findings still stops for a person" 58 "not clean"
fc 59 "$FIX2_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$OPEN_LOW")" "$(fcn 2 "$FIX_SHA" "$FIX2_SHA" "$OPEN_LOW")"
mc 1 "feat/*: a chain with findings still stops for a person" 59 "not clean"

# Review round 1: on int/* the chain is checked like everywhere else, and an Open findings list that cannot be read fails.
fc 90 "$FIX_SHA" "$(rnd 1 "$HEAD_SHA")" "$(fcn 1 "$HEAD_SHA" "$FIX_SHA" "$OPEN_LOW")"
mc 1 "int/*: a fix-check after a round that is not the last allowed one: blocked" 90 "last allowed round"
fc 91 "$FIX_SHA" "$(rnd 1 0000000)" "$(fcn 1 1111111 deadbee "$OPEN_BL")" "$(fcn 1 deadbee "$FIX_SHA")"
mc 1 "int/*: a made-up chain (commits that do not exist, no round note on its base): blocked" 91 "fix-check"
fc 92 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$(printf '**Verdict: findings.**\n\nOpen findings:\n- **should fix**: src/ui/table.rs:1 drops a row')")"
mc 1 "int/*: a bold should-fix in Open findings blocks" 92 "blocker or should-fix"
fc 93 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$(printf '**Verdict: findings.**\n\nOpen findings:\n1. blocker: src/ui/table.rs:1 panics')")"
mc 1 "int/*: a numbered blocker in Open findings blocks" 93 "blocker or should-fix"
fc 94 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$(printf '**Verdict: findings.**\n\nOpen findings:\n')")"
mc 1 "int/*: a findings verdict with an empty Open findings list blocks" 94 "Open findings"
fc 95 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$(printf '**Verdict: findings.**\n\nOpen findings:\n- nit: a vague name\n- the second row is gone')")"
mc 1 "int/*: a line in Open findings without a severity blocks" 95 "Open findings"
fc 96 "$FIX2_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$OPEN_SF")" "$(printf '## Isolated fix-check, after round 2, commit %s, covers %s..%s\n\n%s' "${FIX2_SHA:0:7}" "${HEAD_SHA:0:7}" "${FIX2_SHA:0:7}" "$OPEN_LOW")"
mc 1 "int/*: a second fix-check that does not start at the first one's commit: blocked" 96 "fix-check"
LOOSE="$(printf '**Verdict: findings.**\n\nOpen findings:\n- nit: a vague name\n\n- blocker: src/ui/table.rs:1 panics')"
fc 97 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$LOOSE")"
mc 1 "int/*: a blocker after a blank line in Open findings blocks" 97 "Open findings"
TWO="$(printf '**Verdict: findings.**\n\nOpen findings:\n- nit: a vague name\n\nOpen findings:\n- blocker: src/ui/table.rs:1 panics')"
fc 98 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA" "$TWO")"
mc 1 "int/*: a second Open findings list blocks" 98 "Open findings"
fc 99 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX2_SHA" "$OPEN_SF")" "$(fcn 2 "$FIX2_SHA" "$FIX_SHA" "$OPEN_BL")"
mc 1 "int/*: a chain whose second link goes backwards is blocked" 99 "fix-check"
grep -q 'int/\*' "$MC" && ok "pb-merge-check.sh header names int/*" || bad "pb-merge-check.sh header lacks int/*"

# Lighter gates (0.23.0): review style recheck (PB_REVIEW_STYLE) and the fast lane (PB_FAST_LANE_MAX_LINES, PB_FAST_LANE_DENY).
rm -f .podbay/review/*.md; ci "$FIX_SHA" pass; ci "$FIX2_SHA" pass
rck() { printf '## Isolated review, round %s (re-check), commit %s, covers %s..%s\nFresh agent, claude-opus-5-5, 2026-12-18. Input: the fix diff and the round 1 findings.\n\n%s' "$1" "${3:0:7}" "${2:0:7}" "${3:0:7}" "${4:-**Verdict: clean.**}"; }
fc 39 "$FIX_SHA" "$(rnd 1 "$HEAD_SHA")" "$(rck 2 "$HEAD_SHA" "$FIX_SHA")"
PB_REVIEW_STYLE=recheck mc 0 "recheck: a clean round 2 re-check after round 1 stands in for the fix-check: pass" 39 "isolated fix-check covers head"
mc 1 "classic (default): a round 2 re-check note is not accepted" 39 "fix-check"
fc 39 "$FIX_SHA" "$(rnd 1 "$HEAD_SHA")" "$(rck 2 "$HEAD_SHA" "$FIX_SHA" '**Verdict: findings.** src/ui/table.rs:1 drops the second row.')"
PB_REVIEW_STYLE=recheck mc 1 "recheck: a re-check with findings is not clean: blocked, goes to a person" 39 "not clean"
fc 39 "$FIX_SHA" "$(rnd 1 "$HEAD_SHA")" "$(fcn 1 "$HEAD_SHA" "$FIX_SHA")"
PB_REVIEW_STYLE=recheck mc 0 "recheck: the old fix-check note after round 1 is still accepted" 39 "isolated fix-check covers head"
fc 39 "$FIX_SHA" "$(rnd 1 "$HEAD_SHA")" "$(rnd 2 "$FIX_SHA")"
PB_REVIEW_STYLE=recheck mc 0 "recheck: the old round 2 note on the head is still accepted" 39 "MR note"
fc 39 "$FIX_SHA" "$(rnd 1 "$HEAD_SHA")" "$(rck 2 "$NET_SHA" "$FIX_SHA")"
PB_REVIEW_STYLE=recheck mc 1 "recheck: a re-check whose base has no round 1 note: blocked" 39 "fix-check"
fc 39 "$HEAD_SHA" "$(rnd 1 "$HEAD_SHA")"
PB_REVIEW_STYLE=recheck mc 0 "recheck: round 1 on the head with no blocker or should-fix: pass" 39 "MR note"
PB_REVIEW_STYLE=bogus mc 1 "a bad PB_REVIEW_STYLE falls back to classic" 26 "fix-check"
fc 88 "$FIX_SHA" "$(rnd 1 "$HEAD_SHA")" "$(fcn 1 "$HEAD_SHA" "$FIX_SHA")"
PB_FAST_LANE_MAX_LINES=50 mc 0 "fast lane on int/*: 1 review round, a fix-check after round 1: pass" 88 "fast lane"
mc 1 "fast lane off (default): a fix-check after round 1 of 2: blocked" 88 "fix-check"
PB_FAST_LANE_MAX_LINES=50 PB_FAST_LANE_DENY='src/UI/*' mc 1 "fast lane: a denied path (any case) means 2 rounds: blocked" 88 "fix-check"
fc 23 "$FIX_SHA" "$(rnd 1 "$HEAD_SHA")" "$(fcn 1 "$HEAD_SHA" "$FIX_SHA")"
PB_FAST_LANE_MAX_LINES=50 mc 1 "fast lane applies only on an int/* target" 23 "fix-check"
FL="$HERE/pb-fast-lane.sh"
o="$("$FL" origin/int/grp "$FIX_SHA" "$R")"; [ $? -eq 1 ] && [ "$o" = "fast-lane: no reason=off" ] && ok "pb-fast-lane: off by default" || bad "pb-fast-lane: off by default ($o)"
o="$(PB_FAST_LANE_MAX_LINES=50 "$FL" origin/int/grp "$FIX_SHA" "$R")"; [ $? -eq 0 ] && [ "$o" = "fast-lane: yes lines=1" ] && ok "pb-fast-lane: a 1-line change is in the fast lane" || bad "pb-fast-lane: 1-line change ($o)"
o="$(PB_FAST_LANE_MAX_LINES=50 "$FL" origin/int/grp "$NET_SHA" "$R")"; [ $? -eq 1 ] && printf '%s' "$o" | grep -q 'reason=sensitive:src/net/peer.rs' && ok "pb-fast-lane: a sensitive path (pb-tier.sh) is never in the fast lane" || bad "pb-fast-lane: sensitive path ($o)"
o="$(PB_FAST_LANE_MAX_LINES=1 "$FL" origin/int/grp "$NET_SHA" "$R")"; [ $? -eq 1 ] && [ "$o" = "fast-lane: no reason=lines=2>1" ] && ok "pb-fast-lane: over the line limit is not in the fast lane" || bad "pb-fast-lane: line limit ($o)"
o="$(PB_FAST_LANE_MAX_LINES=x "$FL" origin/int/grp "$FIX_SHA" "$R" 2>/dev/null)"; [ $? -eq 1 ] && [ "$o" = "fast-lane: no reason=bad-setting" ] && ok "pb-fast-lane: a bad setting means no fast lane" || bad "pb-fast-lane: bad setting ($o)"
o="$(PB_FAST_LANE_MAX_LINES=50 "$FL" origin/int/grp "$FIX_SHA" "$R/nope" 2>/dev/null)"; [ $? -eq 2 ] && ok "pb-fast-lane: a git error exits 2" || bad "pb-fast-lane: git error ($o)"

# Review round 2 fixes: scoped logs, the old fix-check after round 2, a re-check note in classic style.
fc 39 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")"
PB_REVIEW_STYLE=recheck mc 0 "recheck: the old flow (round 2, then a fix-check after round 2) still passes" 39 "isolated fix-check covers head"
fc 88 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")"
PB_FAST_LANE_MAX_LINES=50 mc 0 "fast lane: the old flow (fix-check after round 2) still passes" 88 "fix-check"
fc 39 "$FIX_SHA" "$(rnd 2 "$HEAD_SHA")" "$(rck 2 "$HEAD_SHA" "$FIX_SHA" '**Verdict: findings.**')" "$(fcn 2 "$HEAD_SHA" "$FIX_SHA")"
mc 0 "classic: a stray re-check note with findings is ignored, not read as a fix-check" 39 "isolated fix-check covers head"
fc 39 "$FIX_SHA" "$(rnd 1 "$HEAD_SHA")" "$(rck 1 "$HEAD_SHA" "$FIX_SHA")"
PB_REVIEW_STYLE=recheck mc 1 "recheck: only a round 2 re-check counts" 39 "no isolated review of head"
fc 39 "$FIX_SHA" "$(rnd 2 "$FIX_SHA")"
scoped_log() { printf 'PBCI-HEAD sha=%s checkout=x target=y\npb-ci %s scope=info(base=abc,files=1,run=crates:podbay-ui,mode=scoped) build=pass clippy=pass test=pass smoke=skipped mesh=skipped loop=skipped total=1s\n' "$1" "${1:0:12}" > ".podbay/ci/${1:0:12}.log"; }
scoped_log "$FIX_SHA"
mc 1 "a scoped pb-ci log is refused by default" 39 "scoped"
PB_LANE_CI=scoped mc 1 "a scoped pb-ci log is refused on a feat/* target even with PB_LANE_CI=scoped" 39 "scoped"
fc 88 "$FIX_SHA" "$(rnd 2 "$FIX_SHA")"
mc 1 "a scoped pb-ci log is refused on int/* without PB_LANE_CI=scoped" 88 "scoped"
PB_LANE_CI=scoped mc 0 "a scoped pb-ci log passes on int/* with PB_LANE_CI=scoped" 88 "pb-ci passed"
ci "$FIX_SHA" pass
o="$(PB_FAST_LANE_MAX_LINES=50 "$FL" origin/int/grp "$NET_SHA" "$R")"; printf '%s' "$o" | grep -q 'reason=' && ok "pb-fast-lane: net path refused" || bad "net path ($o)"

# pb-fast-lane built-in deny list and cap.
FLR="$D/flrepo"; git init -q -b main "$FLR"; git -C "$FLR" -c user.name=t -c user.email=t@x commit -q --allow-empty -m base
flc() { git -C "$FLR" switch -q -C "t$RANDOM" main; mkdir -p "$FLR/$(dirname "$1")"; echo x > "$FLR/$1"; git -C "$FLR" add -A; git -C "$FLR" -c user.name=t -c user.email=t@x commit -q -m c; o="$(PB_FAST_LANE_MAX_LINES=50 "$FL" main HEAD "$FLR" 2>/dev/null)"; }
for f in "ops/deploy.sh" "crates/x/src/ops/run.rs" "crates/cli/src/network/peer.rs" "crates/core/src/mesh.rs" "crates/ui/src/accounts/list.rs" "dir with space/my account.rs"; do
  flc "$f"; printf '%s' "$o" | grep -q '^fast-lane: no reason=' && ok "pb-fast-lane: built-in deny: $f" || bad "pb-fast-lane: built-in deny: $f ($o)"
done
flc "crates/ui/src/view.rs"; [ "$o" = "fast-lane: yes lines=1" ] && ok "pb-fast-lane: a plain UI file is in the fast lane" || bad "pb-fast-lane: plain UI file ($o)"
o="$(PB_FAST_LANE_MAX_LINES=99999 "$FL" main HEAD "$FLR" 2>"$D/fl.err")"; grep -q 'capped at 200' "$D/fl.err" && [ "$o" = "fast-lane: yes lines=1" ] && ok "pb-fast-lane: the line limit is capped at 200" || bad "pb-fast-lane: cap ($o; $(cat "$D/fl.err"))"

echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
