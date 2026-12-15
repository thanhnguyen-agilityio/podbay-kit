#!/bin/bash
# Tests pb-group-check.sh with a fake glab: the MRs merged into an int/* branch and their fix-check notes.
# Usage: test-pb-group-check.sh   (prints ok/FAIL per case and a passed/failed line; exit 1 on any failure)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
GC="$HERE/pb-group-check.sh"
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); printf 'ok    %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL  %s\n' "$1"; }

mkdir -p "$D/bin" "$D/notes"
cat > "$D/bin/glab" <<FAKE
#!/bin/bash
echo "glab \$*" >> "$D/calls"
if [ "\$1 \$2" = "mr list" ]; then [ -f "$D/list-fail" ] && exit 1
  case "\$*" in *"--source-branch int/grp"*) cat "$D/group.json" 2>/dev/null || echo '[]'; exit 0 ;; esac
  case "\$*" in *"--page 1 "*|*"--page 1") cat "$D/list.json" ;; *) [ -f "$D/list2.json" ] && case "\$*" in *"--page 2"*) cat "$D/list2.json" ;; *) echo '[]' ;; esac || echo '[]' ;; esac; exit 0; fi
if [ "\$1" = api ]; then
  case "\$2" in projects/*/merge_requests/*/notes*) n="\${2#*merge_requests/}"; n="\${n%%/*}"
    case "\$2" in *page=1*|*[!0-9]page=*) ;; esac
    case "\$2" in *page=2*) echo '[]'; exit 0 ;; esac
    cat "$D/notes/\$n.json" 2>/dev/null || echo '[]'; exit 0 ;;
  esac
fi
exit 1
FAKE
chmod +x "$D/bin/glab"; export PATH="$D/bin:$PATH"

list() { python3 -c 'import json,sys; print(json.dumps([{"iid": int(a.split(":",1)[0]), "title": "t", "merged_at": "2026-12-15T09:00:00Z", "description": a.split(":",1)[1]} for a in sys.argv[1:]]))' "$@" > "$D/list.json"; }
notes() { local i="$1"; shift; python3 -c 'import json,sys; print(json.dumps([{"body": b, "created_at": "2026-12-15T10:%02d:00Z" % n} for n, b in enumerate(sys.argv[1:])][::-1]))' "$@" > "$D/notes/$i.json"; }
fcn() { printf '## Isolated fix-check, after round 2, commit %s, covers aaaaaaa..%s\n\n%s' "$1" "$1" "$2"; }
gc() { # gc <want rc> <label> [pattern the output must hold] [pattern it must not hold]
  local out rc; out="$("$GC" int/grp -R group/project 2>&1)"; rc=$?; printf '%s' "$out" > "$D/out"
  if [ "$rc" = "$1" ] && { [ -z "${3:-}" ] || printf '%s' "$out" | grep -qF -- "$3"; } && { [ -z "${4:-}" ] || ! printf '%s' "$out" | grep -qF -- "$4"; }; then ok "$2"; else bad "$2 (rc $rc: $(printf '%s' "$out" | head -4 | tr '\n' '|' | cut -c1-200))"; fi; }
LOW="$(printf '**Verdict: findings.**\n\nOpen findings:\n- nit: src/a.rs:1 a vague name\n- low: docs/b.md:2 a typo')"
SF="$(printf '**Verdict: findings.**\n\nOpen findings:\n- should fix: src/c.rs:5 drops the last row')"
BL="$(printf '**Verdict: findings.**\n\nOpen findings:\n- blocker: src/d.rs:9 panics on an empty list')"

list; gc 0 "no merged MR: nothing to carry" "no open findings"
list "11:a change"; notes 11 "$(fcn 1111111 "$LOW")"
gc 0 "only low and nit findings: pass" "## Open findings carried from the group"
gc 0 "... each finding is listed with its MR" "- !11 nit: src/a.rs:1 a vague name"
gc 0 "... the low one too" "- !11 low: docs/b.md:2 a typo"
list "11:a change" "12:another change"; notes 12 "$(fcn 2222222 "$SF")"
gc 1 "an open should-fix with no follow-up MR: fail" "!12" ; gc 1 "... and says a follow-up MR is needed" "follow-up"
list "11:a change" "12:another change" "13:$(printf 'Fixes the open finding.\n\nFollow-up for !12')"
gc 0 "a merged follow-up MR (Follow-up for !12) clears it" "- !12 should fix: src/c.rs:5 drops the last row (follow-up !13)"
list "12:another change" "13:Fixes it. Follow-up for !120"
gc 1 "a follow-up for another MR (!120) does not clear !12" "!12"
list "14:a chain"; notes 14 "$(fcn 4444444 "$BL")" "$(fcn 4444445 "$LOW")"
gc 0 "the latest fix-check of an MR says what is still open" "- !14 low: docs/b.md:2" "blocker"
list "15:a chain"; notes 15 "$(fcn 5555555 "$LOW")" "$(fcn 5555556 "$BL")"
gc 1 "a blocker in the latest fix-check: fail" "- !15 blocker: src/d.rs:9 panics on an empty list"
list "16:clean"; notes 16 "$(fcn 6666666 '**Verdict: clean.**')"
gc 0 "a clean fix-check carries nothing" "no open findings"
list "17:findings, no list"; notes 17 "$(fcn 7777777 '**Verdict: findings.** src/e.rs:1 is wrong.')"
gc 1 "a fix-check with findings but no Open findings list: fail (cannot tell)" "Open findings"
: > "$D/list-fail"; gc 2 "the merged list cannot be read: exit 2" "cannot read"; rm -f "$D/list-fail"
list "18:x"; printf 'not json' > "$D/notes/18.json"
gc 2 "notes that cannot be read: exit 2" "cannot read"
grep -q -- '--merged' "$D/calls" && grep -q -- '--target-branch int/grp' "$D/calls" && ok "lists the MRs merged into the same int branch" || bad "glab mr list call ($(grep 'mr list' "$D/calls" | head -1))"
out="$("$GC" develop -R group/project 2>&1)"; [ $? = 2 ] && ok "a branch that is not int/*: usage error" || bad "a non-int branch was accepted"

# Review round 1.
BOLD="$(printf '**Verdict: findings.**\n\nOpen findings:\n- **blocker**: src/d.rs:9 panics')"
list "20:bold"; notes 20 "$(fcn 2020202 "$BOLD")"
gc 1 "a bold blocker counts as a blocker" "- !20 blocker: src/d.rs:9 panics"
list "21:odd line"; notes 21 "$(fcn 2121212 "$(printf '**Verdict: findings.**\n\nOpen findings:\n- the list is wrong')")"
gc 1 "a line in Open findings without a severity fails" "Open findings"
list "22:two verdicts"; notes 22 "$(fcn 2222223 "$(printf '**Verdict: clean.**\n**Verdict: findings.**\n\nOpen findings:\n- should fix: x')")"
gc 1 "a fix-check with two verdict lines is not clean" "!22"
list "23:two follow-ups" "24:x" "25:$(printf 'Follow-up for !23 and Follow-up for !24')"; notes 23 "$(fcn 2323232 "$SF")"; notes 24 "$(fcn 2424242 "$SF")"
gc 0 "two follow-ups on one line both count" "(follow-up !25)"
list "26:old"; python3 -c 'import json; print(json.dumps([{"iid": 26, "description": "", "merged_at": "2026-12-15T08:00:00Z"}]))' > "$D/list.json"; notes 26 "$(fcn 2626262 "$SF")"
python3 -c 'import json; print(json.dumps([{"iid": 99, "merged_at": "2026-12-15T08:30:00Z"}]))' > "$D/group.json"
gc 0 "an MR merged before the last group MR into develop is not read again" "no open findings"
rm -f "$D/group.json"
python3 -c 'import json; print(json.dumps([{"iid": i, "description": "", "merged_at": "2026-12-15T09:00:00Z"} for i in range(100, 200)]))' > "$D/list.json"
python3 -c 'import json; print(json.dumps([{"iid": 200, "description": "", "merged_at": "2026-12-15T09:00:00Z"}]))' > "$D/list2.json"; notes 200 "$(fcn 2002002 "$SF")"
gc 1 "the merged list is read past its first page of 100" "!200"; rm -f "$D/list2.json"
list "27:loose"; notes 27 "$(fcn 2727272 "$(printf '**Verdict: findings.**\n\nOpen findings:\n- nit: a vague name\n\n- blocker: src/d.rs:1 panics')")"
gc 1 "a blocker after a blank line in Open findings fails" "Open findings"
python3 -c 'import json; print(json.dumps([{"iid": 28, "description": ""}]))' > "$D/list.json"; notes 28 "$(fcn 2828282 "$SF")"
gc 1 "an MR without merged_at is still read when there is no earlier group MR" "!28"
grep -q -- '--page' "$D/calls" && ok "the merged list is paged" || bad "no --page in the mr list call"

echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
