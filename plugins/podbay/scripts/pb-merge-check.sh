#!/bin/bash
# Check an MR before the orchestrator merges it: the reviewed commit, the pb-ci commit and the MR head are the same.
# Usage: pb-merge-check.sh <mr iid> -R <group/project> [--checkout <path>]
# Passes when:
#   - the MR is open and its target is in PB_MERGE_OK and not in PB_MERGE_DENY or PB_PERSON_MERGES in pb-targets.sh
#     (feat/*, feature/*, int/*, but not */issue-*; main, master, develop are the person's),
#   - an isolated review covers the head: a .podbay/review/*.md file whose "Reviewer:" line ends "head <sha prefix>",
#     or an MR note headed "Isolated review, round <k>, commit <sha7>",
#     or, after the last allowed round, a clean fix-check note (or a clean round 2 re-check note
#     "Isolated review, round 2 (re-check), commit <sha7>, covers <base7>..<sha7>", read as the fix-check after round 1) "Isolated fix-check, after round <k>, commit <sha7>, covers <base7>..<sha7>"
#     whose base has a round <k> note, or a chain of two: a clean fix-check covering <first sha7>..<sha7> whose base is the
#     commit of a first clean fix-check of the same round whose base has a round <k> note; at most two fix-checks per MR,
#     and no fix-check on the MR that is not clean; on an int/* target (PB_INTEGRATION), a valid chain of fix-checks ending
#     on the head passes when it has two or more, or one whose readable "Open findings:" list has only low or nit lines,
#     and each open finding is printed as a "carry:" line for the group MR (contract, Rounds, item 7),
#   - (skipped for a light change with no log) .podbay/ci/<sha12>.log has "PBCI-HEAD sha=<head>" and a summary with build=pass, clippy=pass, test=pass and no "=fail",
#     and is not a scoped run (mode=scoped) unless the target is int/* and PB_LANE_CI=scoped,
#   - a sensitive change (pb-tier.sh) into main, master or develop carries the label human-reviewed (only a person adds it; contract).
#   - the description shows visual evidence: a picture or video uploaded to GitLab (/uploads/<32 hex>/<name>.png|jpg|jpeg|gif|webp|mp4|mov|webm),
#     as a Markdown link or image, relative (/uploads/, /-/project/<id>/uploads/) or on the MR's own GitLab host, outside code (an unclosed fence runs to the end) and comments;
#     or a line starting "no visual evidence: <reason>" with a reason of 3 different words or more, not counting <placeholder> spans (contract, Visual evidence). Every MR, every target.
# The last allowed round is 1 for a light change, with PB_REVIEW_STYLE=recheck, or for a fast-lane change on an int/* target
# (pb-fast-lane.sh); else review.max_rounds (pb-review-rounds.sh).
# It checks commits, not findings: an open blocker in a review on the head still passes this check.
# Then it prints the merge command, pinned to the head: glab mr merge <iid> -R <repo> --sha <head>.
# Exit 0 pass, 1 a check failed, 2 bad usage or unreadable MR.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=pb-targets.sh
. "$HERE/pb-targets.sh" || { echo "pb-merge-check: cannot read pb-targets.sh" >&2; exit 2; }
iid=""; repo=""; co="."
while [ $# -gt 0 ]; do
  case "$1" in
    -R) repo="${2:-}"; shift 2 ;;
    --checkout) co="${2:-}"; shift 2 ;;
    *) [ -z "$iid" ] && iid="${1#!}" || { echo "pb-merge-check: unexpected $1" >&2; exit 2; }; shift ;;
  esac
done
case "$iid" in ''|*[!0-9]*) echo "usage: pb-merge-check.sh <mr iid> -R <group/project> [--checkout <path>]" >&2; exit 2 ;; esac
[ -n "$repo" ] || { echo "pb-merge-check: give -R <group/project>" >&2; exit 2; }
co="$(cd "$co" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null)" || { echo "pb-merge-check: --checkout is not a git checkout" >&2; exit 2; }

json="$(glab mr view "$iid" -R "$repo" --output json 2>/dev/null)" || { echo "pb-merge-check: cannot read MR !$iid" >&2; exit 2; }
# Fields are joined with the unit separator (0x1f), so an empty field cannot shift the others.
US="$(printf '\037')"
IFS="$US" read -r state sha target labels <<< "$(printf '%s' "$json" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("\x1f".join([d.get("state") or "", d.get("sha") or "", d.get("target_branch") or "", ",".join(d.get("labels") or [])]))')"
printf '%s' "$sha" | grep -Eq '^[0-9a-f]{40}$' || { echo "pb-merge-check: MR !$iid has no head sha (got: ${sha:-none})" >&2; exit 2; }
s7="${sha:0:7}"; s12="${sha:0:12}"
fails=0
ok()   { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }

[ "$state" = opened ] && ok "MR !$iid is open" || fail "MR !$iid is $state, not open"
if [ -z "$target" ]; then
  fail "no target branch"
elif pb_in_list "$target" "$PB_PERSON_MERGES"; then
  fail "target $target: a person merges into $PB_PERSON_MERGES (contract, Gate 2)"
elif ! pb_merge_ok "$target"; then
  fail "target $target: a skill merges only into an epic or feature integration branch ($PB_MERGE_OK, not a ticket branch $PB_MERGE_DENY; contract, Gate 2)"
else
  ok "target $target is an epic or feature integration branch (pb-targets.sh)"
fi

# Visual evidence (contract, Visual evidence): pic | line | none.
ev="$(printf '%s' "$json" | python3 -c '
import json, re, sys
from urllib.parse import urlparse
j = json.load(sys.stdin)
d = j.get("description") or ""
host = (urlparse(j.get("web_url") or "").hostname or "").lower()
# Text in code or comments shows nothing: drop fenced blocks, inline code and HTML comments first.
d = re.sub(r"(?ms)^[ \t]*(```|~~~).*?(?:^[ \t]*\1[^\n]*$|\Z)", "", d)
d = re.sub(r"(?s)<!--.*?-->", "", d)
d = re.sub(r"`[^`\n]*`", "", d)
pic = False
for m in re.finditer(r"\]\(\s*<?([^\s)<>]+?\.(?:png|jpe?g|gif|webp|mp4|mov|webm))>?(?=[\s)\"?#]|$)", d, re.I):
    u = urlparse(m.group(1))
    if u.scheme or u.netloc:
        if u.scheme.lower() != "https" or (u.hostname or "").lower() != host or not host:
            continue
    if re.match(r"^(/[^/]+)*/uploads/[0-9a-f]{32}/[^/]+$", u.path, re.I) and (u.netloc or re.match(r"^/(uploads|-/project/\d+/uploads)/", u.path)):
        pic = True; break
line = None
for l in d.splitlines():
    m = re.match(r"^[\s>*_+-]*(?:\[[ xX]\]\s*|\d+[.)]\s*|#+\s*)?[*_]*no visual evidence[*_]*\s*:[*_]*\s*(.*?)[\s*_.]*$", l, re.I)
    if not m:
        continue
    r = m.group(1)
    if r.lower().strip(" .") in ("n/a", "na", "none", "tbd", "todo", "-", "x"):
        continue
    # A <placeholder> is not a reason: drop each <...> span, then count the words that are left.
    if len({w.lower() for w in re.findall(r"[A-Za-z0-9]+", re.sub(r"<[^<>]*>", " ", r))}) >= 3:
        line = r; break
print("pic" if pic else "line" if line else "none")' 2>/dev/null)"
case "$ev" in
  pic)  ok "visual evidence: a picture or video uploaded to GitLab" ;;
  line) ok "visual evidence: the line \"no visual evidence: <reason>\"" ;;
  *)    fail "no visual evidence on MR !$iid: the description needs a picture or video uploaded to GitLab (pb-upload.sh), or a line \"no visual evidence: <reason>\" for a change nobody can see (contract, Visual evidence)" ;;
esac

light=0
if git -C "$co" cat-file -e "$sha" 2>/dev/null && git -C "$co" rev-parse -q --verify "origin/$target" >/dev/null; then
  tier="$("$HERE/pb-tier.sh" "origin/$target" "$sha" "$co")"
  case "$tier" in tier=light*) light=1 ;; esac
  echo "      $(printf '%s' "$tier" | head -1)"
  if pb_in_list "$target" "$PB_PERSON_MERGES" && printf '%s' "$tier" | grep -q '^sensitive:'; then
    case ",$labels," in *,human-reviewed,*) ok "sensitive change has human-reviewed" ;;
      *) fail "sensitive change ($(printf '%s' "$tier" | grep -c '^sensitive:') paths): needs a person's review note and the label human-reviewed" ;; esac
  fi
else
  fail "head $s7 or origin/$target is not in the checkout: git fetch origin, then rerun"
fi

# covers <sha prefix ...>: true when one of the given short shas (7 to 40 hex) is a prefix of the head.
covers() { local x; for x in "$@"; do case "$sha" in "$x"*) return 0 ;; esac; done; return 1; }
# The last allowed round: 1 for a light change, else review.max_rounds (pb-review-rounds.sh; contract, Rounds).
maxr="$("$HERE/pb-review-rounds.sh" 2>/dev/null)"; maxr="${maxr:-2}"
if [ "$light" = 1 ]; then last=1; else last="$maxr"; fi
alt="$last"
# Review style recheck (PB_REVIEW_STYLE): round 2 is a re-check of the fixes and stands in for the fix-check after round 1.
style="$("$HERE/pb-review-rounds.sh" --style 2>/dev/null)"
[ "$style" = recheck ] && last=1
# Fast lane (pb-fast-lane.sh, off unless PB_FAST_LANE_MAX_LINES is set): on an int/* target, a small change with no
# sensitive or denied path gets 1 review round.
if pb_in_list "$target" "${PB_INTEGRATION:-}"; then
  fl="$("$HERE/pb-fast-lane.sh" "origin/$target" "$sha" "$co" 2>/dev/null)"
  case "$fl" in "fast-lane: yes"*) last=1; echo "      $fl (fast lane: 1 review round)" ;; esac
fi
# A fix-check after the last full round (the old flow) still counts when a lighter gate made round 1 the last.
[ "$light" = 1 ] || alt="$maxr"
# The Reviewer line may carry Markdown (**Reviewer:**, a list number) and end in a quote, dot or star.
# A saved fix-check report (*-fc<k>.md, "Reviewer: ... fix-check <base>..<sha>") is never a review of the head.
rev_shas="$(for f in "$co"/.podbay/review/*.md; do [ "${f%-fc[0-9].md}" != "$f" ] && continue; [ "${f%-fc[0-9][0-9].md}" != "$f" ] && continue; [ -f "$f" ] && cat "$f"; done | grep -E '^[^A-Za-z]*Reviewer[^A-Za-z].*head [0-9a-f]{7,40}[^0-9A-Za-z]*$' | grep -oE 'head [0-9a-f]{7,40}[^0-9A-Za-z]*$' | grep -oE '[0-9a-f]{7,40}')"
pid="$(glab api "projects/$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$repo")" 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))' 2>/dev/null)"
# Every page of notes: a fix-check with findings must not drop off page 1. More than 50 pages: unreadable (fails closed).
notes="$([ -n "$pid" ] && python3 -c '
import json, subprocess, sys
out = []
for pg in range(1, 51):
    r = subprocess.run(["glab", "api", "projects/%s/merge_requests/%s/notes?per_page=100&page=%d" % (sys.argv[1], sys.argv[2], pg)], capture_output=True, text=True)
    if r.returncode != 0: sys.exit(1)
    page = json.loads(r.stdout or "[]")
    if not isinstance(page, list): sys.exit(1)
    out += page
    if len(page) < 100: print(json.dumps(out)); sys.exit(0)
sys.exit(1)' "$pid" "$iid" 2>/dev/null)"
# Round notes: a line "Isolated review, round <k>, commit <sha7>" (a heading, carry-over too) in a note that is not a fix-check.
# Fix-check notes: "Isolated fix-check, after round <k>, commit <sha7>, covers <base7>..<sha7>" and one line "Verdict: clean".
# Prints: round | fixcheck <k> <base7> | unclean <sha7> | badfix <why> | none.
intg=0; pb_in_list "$target" "${PB_INTEGRATION:-}" && intg=1
nv="$(printf '%s' "${notes:-[]}" | python3 -c '
import json, re, subprocess, sys
head, last, co, intmode = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4] == "1"
lasts, style = {last, int(sys.argv[5])}, sys.argv[6]
try:
    notes = [n.get("body") or "" for n in json.load(sys.stdin) if isinstance(n, dict)]
except Exception:
    notes = []
# A round 2 re-check note (review style recheck) is read as the fix-check after round 1.
RECHECK = re.compile(r"^([#\s*]*)Isolated review, round 2 \(re-check\), commit", re.M)
if style == "recheck":
    notes = [RECHECK.sub(lambda m: "%sIsolated fix-check, after round 1, commit" % m.group(1), b) for b in notes]
else:
    notes = [b for b in notes if not RECHECK.search(b)]
ROUND = re.compile(r"^[#\s*`>]*Isolated review, round (\d+), commit ([0-9a-f]{7,40})(?![0-9a-f])(?!,\s*covers\b)", re.M)
# A fix-check note: its first line loosely names a fix-check (any case, "fix check" too), or any line holds a heading
# "isolated fix-check, after round" in any spelling or case.
FCANY = re.compile(r"isolated[\s_-]*fix[\s_-]*check\s*,\s*after\s+round", re.I)
FCLOOSE = re.compile(r"^[#\s*`>]*isolated[\s_-]*fix[\s_-]*check", re.I)
def is_fc(b):
    first = next((l for l in b.splitlines() if l.strip()), "")
    return bool(FCLOOSE.match(first) or FC.search(b) or FCANY.search(b))
FC = re.compile(r"^[#\s*]*Isolated fix-check, after round (\d+), commit ([0-9a-f]{7,40}), covers ([0-9a-f]{7,40})\.\.([0-9a-f]{7,40})[\s*]*$", re.M)
CLEAN = re.compile(r"\s*(\*\*Verdict: clean\.?\*\*|Verdict: clean\.?)\s*")
def git(*a):
    return subprocess.run(["git", "-C", co, *a], capture_output=True, text=True)
rounds, fixes, unclean, allfc, odd = [], [], [], [], False
for b in notes:
    if is_fc(b):
        m = FC.search(b)
        verdicts = [l for l in b.splitlines() if re.match(r"[\s>*_]*verdict\s*:", l, re.I)]
        clean = len(verdicts) == 1 and CLEAN.fullmatch(verdicts[0]) is not None
        if m: allfc.append((m, clean, b))
        else: odd = True
        if not clean:
            unclean.append(m.group(2) if m else "?")
        elif m:
            fixes.append(m)
    else:
        rounds += [(int(k), s) for k, s in ROUND.findall(b)]
SEV = re.compile(r"^\s*(?:[-*+]|\d+[.)])\s*[*_`]*\s*(blocker|should[ -]fix|low|nit)\s*[*_`]*\s*:\s*[*_`]*\s*(.+?)\s*$", re.I)
OPENH = re.compile(r"^[\s#>*]*open findings\s*:?\s*\**\s*$", re.I)
def open_list(b):
    lines = b.splitlines()
    i = next((k for k, l in enumerate(lines) if OPENH.match(l)), None)
    if i is None:
        return [], False
    items, end = [], len(lines)
    for k in range(i + 1, len(lines)):
        l = lines[k]
        if not l.strip():
            if items:
                end = k; break
            continue
        if re.match(r"^\s*#", l):
            end = k; break
        m = SEV.match(l)
        if not m:
            return items, False
        items.append((m.group(1).lower().replace("-", " "), m.group(2)))
    if any(SEV.match(l) or OPENH.match(l) for l in lines[end:]):
        return items, False
    return items, bool(items)
def gitfull(x):
    r = subprocess.run(["git", "-C", co, "rev-parse", "-q", "--verify", x + "^{commit}"], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else ""
def gitearlier(base, of):
    return bool(base) and base != of and subprocess.run(["git", "-C", co, "merge-base", "--is-ancestor", base, of], capture_output=True).returncode == 0
def int_chain():
    wf = [x for x in allfc if x[0].group(2)[:7] == x[0].group(4)[:7]]
    if len(wf) != len(allfc):
        return None
    top = [x for x in allfc if head.startswith(x[0].group(2))]
    if len(top) != 1:
        return None
    chain = [top[0]]
    while True:
        base = gitfull(chain[-1][0].group(3))
        prev = [x for x in allfc if x not in chain and base and gitfull(x[0].group(2)) == base and gitearlier(base, gitfull(chain[-1][0].group(2)))]
        if len(prev) != 1:
            break
        chain.append(prev[0])
    chain.reverse()
    if len(chain) != len(allfc):
        return None
    ks = {int(x[0].group(1)) for x in chain}
    if len(ks) != 1 or not ks <= lasts:
        return "it is after round %s, but the last allowed round is %d" % ("/".join(str(k) for k in sorted(ks)), last)
    k0 = next(iter(ks))
    first = chain[0][0]
    b1, c1 = gitfull(first.group(3)), gitfull(first.group(2))
    if not c1 or not gitearlier(b1, c1) or not gitearlier(b1, head) or not any(rk == k0 and b1.startswith(rs) for rk, rs in rounds):
        return "the first fix-check of the chain (%s) has no round %d note on an earlier base" % (first.group(2)[:7], k0)
    return chain
if intmode and rounds and not odd and allfc:
    ch = int_chain()
    if isinstance(ch, str):
        print("badfix " + ch); sys.exit()
    if ch and (len(ch) >= 2 or any(not c for _, c, _ in ch)):
        carry, unlisted, hard = [], False, False
        for m, c, b in ch:
            if c: continue
            items, ok = open_list(b)
            unlisted = unlisted or not ok
            for sev, text in items:
                carry.append("carry: %s %s: %s" % (m.group(2)[:7], sev, text))
                hard = hard or sev in ("blocker", "should fix")
        print("intunlisted" if unlisted else "intchain %d" % len(ch) if len(ch) >= 2 else "intblock" if hard else "intpass")
        print("\n".join(carry)); sys.exit()
if unclean:
    print("unclean", unclean[0]); sys.exit()
if len({m.group(2)[:7] for m in fixes}) > 2:
    print("multi"); sys.exit()
if any(head.startswith(s) for _, s in rounds):
    print("round"); sys.exit()
why = ""
def full(x):
    r = git("rev-parse", "-q", "--verify", x + "^{commit}")
    return r.stdout.strip() if r.returncode == 0 else ""
def earlier(base, of):
    return bool(base) and base != of and git("merge-base", "--is-ancestor", base, of).returncode == 0
def covered(k, base):
    return any(rk == k and base.startswith(rs) for rk, rs in rounds)
for m in fixes:
    k, c, b, c2 = int(m.group(1)), m.group(2), m.group(3), m.group(4)
    if not (head.startswith(c) and head.startswith(c2)):
        continue
    if k not in lasts:
        why = "it is after round %d, but the last allowed round is %d" % (k, last); continue
    base = full(b)
    if not earlier(base, head):
        why = "its base %s is not an earlier commit of the head" % b; continue
    if covered(k, base):
        print("fixcheck", k, b); sys.exit()
    # A chain: a first clean fix-check whose commit is this base, and whose own base has a round <k> note.
    why = "no round %d note covers its base %s, and no clean fix-check of %s comes first" % (k, b, b)
    for m1 in fixes:
        if m1 is m or full(m1.group(2)) != base or m1.group(2)[:7] != m1.group(4)[:7]:
            continue
        if int(m1.group(1)) != k:
            why = "the fix-checks of the chain name rounds %s and %d" % (m1.group(1), k); continue
        base1 = full(m1.group(3))
        if not earlier(base1, base) or not covered(k, base1):
            why = "the first fix-check of the chain (%s) has no round %d note on an earlier base" % (m1.group(2)[:7], k); continue
        print("chain", k, m1.group(3)[:7], b[:7]); sys.exit()
print("badfix " + why if why else "none")
' "$sha" "${last:-2}" "$co" "$intg" "${alt:-2}" "${style:-classic}" 2>/dev/null)"
carry="$(printf '%s\n' "$nv" | sed -n '2,$p' | grep -v '^$')"; nv="$(printf '%s\n' "$nv" | head -1)"
nv="${nv:-none}"
# Notes that cannot be read never pass: a fix-check with findings could hide in them (contract, Rounds).
[ -n "$notes" ] || nv=unreadable
# shellcheck disable=SC2086
if [ "$nv" = unreadable ]; then
  fail "the MR notes could not be read (glab api failed, or not JSON, or over 50 pages): cannot rule out a fix-check with findings"
elif [ "${nv%% *}" = intchain ]; then
  ok "a chain of ${nv#intchain } fix-checks covers head $s7 on integration branch $target: it does not stop the merge; put every open finding below at the top of the group MR (contract, Rounds)"
  [ -z "$carry" ] || printf '%s\n' "$carry"
elif [ "$nv" = intpass ]; then
  ok "the fix-check of head $s7 lists only low and nit findings: they carry to the group MR of $target (contract, Rounds)"
  printf '%s\n' "$carry"
elif [ "$nv" = intblock ]; then
  fail "the fix-check of head $s7 lists an open blocker or should-fix: fix it first; on an integration branch only low and nit findings carry to the group MR (contract, Rounds)"
  printf '%s\n' "$carry"
elif [ "$nv" = intunlisted ]; then
  fail "a fix-check of head $s7 with findings has no readable 'Open findings:' list (one '- <blocker|should fix|low|nit>: <text>' line per finding, nothing else): ask the reviewer to fix the list, or a person decides"
elif [ "${nv%% *}" = unclean ]; then
  fail "a fix-check (commit ${nv#unclean }) is not clean (needs exactly one line \"Verdict: clean\"): stop, a person decides (contract, Rounds)"
elif [ "$nv" = multi ]; then
  fail "the MR has fix-checks of more than two commits: at most two fix-checks per MR, in a chain (contract, Rounds); a person decides"
elif [ -n "$rev_shas" ] && covers $rev_shas; then
  ok "isolated review covers head $s7 (.podbay/review)"
elif [ "$nv" = round ]; then
  ok "isolated review covers head $s7 (MR note)"
elif [ "${nv%% *}" = fixcheck ]; then
  set -- $nv; ok "isolated fix-check covers head $s7 (after round $2, the last allowed, from $3)"
elif [ "${nv%% *}" = chain ]; then
  set -- $nv; ok "isolated fix-check chain covers head $s7 (after round $2, the last allowed: $3, then $4, then the head)"
elif [ "${nv%% *}" = badfix ]; then
  fail "the fix-check of head $s7 does not count: ${nv#badfix }"
else
  fail "no isolated review of head $s7: run pb-review on the current head (after a clean rebase, post the carry-over note; after the last round, a fix-check; contract)"
fi

log="$co/.podbay/ci/$s12.log"
if [ ! -f "$log" ] && [ "$light" = 1 ]; then ok "pb-ci optional for a light (docs or site only) change; no log"
elif [ ! -f "$log" ]; then fail "no pb-ci log for head ($log): run pb-ci on the head"
elif ! grep -q "^PBCI-HEAD sha=$sha" "$log"; then fail "pb-ci log $s12 was built from another commit"
elif ! grep -q "^pb-ci $s12 " "$log"; then fail "pb-ci log $s12 has no summary line (run not finished)"
elif grep "^pb-ci $s12 " "$log" | tail -1 | grep -q "=fail"; then fail "pb-ci failed on head: $(grep "^pb-ci $s12 " "$log" | tail -1 | cut -c1-160)"
elif grep "^pb-ci $s12 " "$log" | tail -1 | grep -q "mode=scoped" && { [ "$intg" != 1 ] || [ "${PB_LANE_CI:-}" != scoped ]; }; then
  fail "pb-ci log $s12 is a scoped run: it counts only on an int/* target with PB_LANE_CI=scoped (contract, Rounds, item 8); run pb-ci without --scoped"
elif ! grep "^pb-ci $s12 " "$log" | tail -1 | grep -q " build=pass" || ! grep "^pb-ci $s12 " "$log" | tail -1 | grep -q " clippy=pass" || ! grep "^pb-ci $s12 " "$log" | tail -1 | grep -q " test=pass"; then
  fail "pb-ci summary for $s12 lacks build=pass, clippy=pass and test=pass (steps missing): run pb-ci again"
else ok "pb-ci passed on head $s12"; fi

if [ "$fails" -eq 0 ]; then
  echo "merge-check: OK. Merge with: glab mr merge $iid -R $repo --sha $sha"
  exit 0
fi
echo "merge-check: $fails check(s) failed, do not merge"
exit 1
