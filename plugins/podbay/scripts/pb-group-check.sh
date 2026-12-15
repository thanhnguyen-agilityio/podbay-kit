#!/bin/bash
# Usage: pb-group-check.sh <int/<group>> -R <group/project>
# Exit: 0 nothing blocks (the list is printed), 1 an open blocker or should-fix without a follow-up, 2 usage or unreadable.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
. "$HERE/pb-targets.sh" 2>/dev/null || { echo "pb-group-check: cannot read pb-targets.sh"; exit 2; }
branch="${1:-}"; repo=""
[ "${2:-}" = -R ] && repo="${3:-}"
if [ -z "$branch" ] || [ -z "$repo" ] || ! pb_in_list "$branch" "${PB_INTEGRATION:-}"; then
  echo "usage: pb-group-check.sh <int/<group>> -R <group/project>   (the branch must match PB_INTEGRATION: ${PB_INTEGRATION:-none})"; exit 2
fi
list="$(glab mr list -R "$repo" --target-branch "$branch" --merged --per-page 100 --output json 2>/dev/null)" \
  || { echo "pb-group-check: cannot read the MRs merged into $branch (glab mr list failed)"; exit 2; }
enc="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$repo")"
dir="$(mktemp -d)"; trap 'rm -rf "$dir"' EXIT
printf '%s' "$list" > "$dir/list.json"
for iid in $(python3 -c 'import json, sys; print(" ".join(str(m["iid"]) for m in json.load(open(sys.argv[1]))))' "$dir/list.json" 2>/dev/null); do
  : > "$dir/$iid.pages"
  for pg in $(seq 1 50); do
    page="$(glab api "projects/$enc/merge_requests/$iid/notes?per_page=100&page=$pg" 2>/dev/null)" \
      || { echo "pb-group-check: cannot read the notes of !$iid"; exit 2; }
    printf '%s\n' "$page" >> "$dir/$iid.pages"
    [ "$(printf '%s' "$page" | python3 -c 'import json, sys; print(len(json.load(sys.stdin)))' 2>/dev/null)" = 100 ] || break
  done
done
python3 - "$dir" "$branch" <<'PY'
import json, os, re, sys
d, branch = sys.argv[1], sys.argv[2]
FC = re.compile(r"isolated[\s_-]*fix[\s_-]*check\s*,\s*after\s+round", re.I)
SEV = re.compile(r"^[\s>*]*[-*]\s*(blocker|should[ -]fix|low|nit)\s*:\s*(.+?)\s*$", re.I | re.M)
OPEN = re.compile(r"^[\s#>*]*open findings\s*:?\s*$", re.I | re.M)
CLEAN = re.compile(r"^\s*(\*\*Verdict: clean\.?\*\*|Verdict: clean\.?)\s*$", re.M)
try:
    mrs = json.load(open(os.path.join(d, "list.json")))
except Exception:
    print("pb-group-check: cannot read the MRs merged into %s (not JSON)" % branch); sys.exit(2)
follow = {}
for m in mrs:
    for n in re.findall(r"(?im)^.*\bfollow-up for !(\d+)\b", m.get("description") or ""):
        follow.setdefault(int(n), m["iid"])
lines, blocks, unlisted = [], [], []
for m in sorted(mrs, key=lambda m: m["iid"]):
    iid = m["iid"]; notes = []
    try:
        for raw in open(os.path.join(d, "%d.pages" % iid)).read().splitlines():
            if raw.strip(): notes += json.loads(raw)
    except Exception:
        print("pb-group-check: cannot read the notes of !%d (not JSON)" % iid); sys.exit(2)
    fcs = [n for n in notes if isinstance(n, dict) and FC.search(n.get("body") or "")]
    if not fcs: continue
    last = max(fcs, key=lambda n: n.get("created_at") or "")["body"]
    if CLEAN.search(last): continue
    if not OPEN.search(last):
        unlisted.append(iid); continue
    for sev, text in SEV.findall(last):
        sev = sev.lower().replace("-", " ")
        hard = sev in ("blocker", "should fix")
        note = ""
        if hard and iid in follow: note = " (follow-up !%d)" % follow[iid]
        elif hard: blocks.append(iid)
        lines.append("- !%d %s: %s%s" % (iid, sev, text, note))
if lines:
    print("## Open findings carried from the group\n"); print("\n".join(lines))
else:
    print("pb-group-check: no open findings in the MRs merged into %s" % branch)
rc = 0
for iid in unlisted:
    print("pb-group-check: FAIL the latest fix-check of !%d has findings but no 'Open findings:' list: ask its reviewer for one" % iid); rc = 1
for iid in sorted(set(blocks)):
    print("pb-group-check: FAIL !%d has an open blocker or should-fix: merge a follow-up MR into %s whose description says 'Follow-up for !%d' before the group MR" % (iid, branch, iid)); rc = 1
sys.exit(rc)
PY
