#!/bin/bash
# Usage: pb-group-check.sh <int/<group>> -R <group/project>
# Exit: 0 nothing blocks (the list is printed), 1 an open blocker or should-fix without a follow-up, or a list it cannot read, 2 usage or unreadable.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
. "$HERE/pb-targets.sh" 2>/dev/null || { echo "pb-group-check: cannot read pb-targets.sh"; exit 2; }
branch="${1:-}"; repo=""
[ "${2:-}" = -R ] && repo="${3:-}"
if [ -z "$branch" ] || [ -z "$repo" ] || ! pb_in_list "$branch" "${PB_INTEGRATION:-}"; then
  echo "usage: pb-group-check.sh <int/<group>> -R <group/project>   (the branch must match PB_INTEGRATION: ${PB_INTEGRATION:-none})"; exit 2
fi
dir="$(mktemp -d)"; trap 'rm -rf "$dir"' EXIT
count() { python3 -c 'import json, sys; print(len(json.load(sys.stdin)))' 2>/dev/null; }
: > "$dir/list.pages"; pg=1
while :; do
  page="$(glab mr list -R "$repo" --target-branch "$branch" --merged --per-page 100 --page "$pg" --output json 2>/dev/null)" \
    || { echo "pb-group-check: cannot read the MRs merged into $branch (glab mr list failed)"; exit 2; }
  printf '%s\n' "$page" >> "$dir/list.pages"
  [ "$(printf '%s' "$page" | count)" = 100 ] || break
  pg=$((pg + 1)); [ "$pg" -le 50 ] || { echo "pb-group-check: cannot read the MRs merged into $branch: over 50 pages"; exit 2; }
done
glab mr list -R "$repo" --source-branch "$branch" --target-branch develop --merged --per-page 100 --output json > "$dir/group.json" 2>/dev/null \
  || { echo "pb-group-check: cannot read the earlier group MRs of $branch (glab mr list failed)"; exit 2; }
enc="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$repo")"
for iid in $(python3 -c '
import json, sys
seen = []
for raw in open(sys.argv[1]).read().splitlines():
    if raw.strip(): seen += [str(m["iid"]) for m in json.loads(raw)]
print(" ".join(seen))' "$dir/list.pages" 2>/dev/null); do
  : > "$dir/$iid.pages"; pg=1
  while :; do
    page="$(glab api "projects/$enc/merge_requests/$iid/notes?per_page=100&page=$pg" 2>/dev/null)" \
      || { echo "pb-group-check: cannot read the notes of !$iid"; exit 2; }
    printf '%s\n' "$page" >> "$dir/$iid.pages"
    [ "$(printf '%s' "$page" | count)" = 100 ] || break
    pg=$((pg + 1)); [ "$pg" -le 50 ] || { echo "pb-group-check: cannot read the notes of !$iid: over 50 pages"; exit 2; }
  done
done
python3 - "$dir" "$branch" <<'PY'
import json, os, re, sys
d, branch = sys.argv[1], sys.argv[2]
FC = re.compile(r"isolated[\s_-]*fix[\s_-]*check\s*,\s*after\s+round", re.I)
SEV = re.compile(r"^\s*(?:[-*+]|\d+[.)])\s*[*_`]*\s*(blocker|should[ -]fix|low|nit)\s*[*_`]*\s*:\s*[*_`]*\s*(.+?)\s*$", re.I)
OPENH = re.compile(r"^[\s#>*]*open findings\s*:?\s*\**\s*$", re.I)
CLEAN = re.compile(r"\s*(\*\*Verdict: clean\.?\*\*|Verdict: clean\.?)\s*")
def is_clean(b):
    v = [l for l in b.splitlines() if re.match(r"[\s>*_]*verdict\s*:", l, re.I)]
    return len(v) == 1 and CLEAN.fullmatch(v[0]) is not None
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
def pages(name):
    out = []
    for raw in open(os.path.join(d, name)).read().splitlines():
        if raw.strip(): out += json.loads(raw)
    return out
try:
    mrs = pages("list.pages")
    groups = json.load(open(os.path.join(d, "group.json")))
except Exception:
    print("pb-group-check: cannot read the MRs merged into %s (not JSON)" % branch); sys.exit(2)
since = max([g.get("merged_at") or "" for g in groups] or [""])
mrs = [m for m in mrs if not since or not m.get("merged_at") or m["merged_at"] > since]
follow = {}
for m in mrs:
    for n in re.findall(r"(?i)\bfollow-up for !(\d+)\b", m.get("description") or ""):
        follow.setdefault(int(n), m["iid"])
lines, blocks, unlisted = [], [], []
for m in sorted(mrs, key=lambda m: m["iid"]):
    iid = m["iid"]
    try:
        notes = pages("%d.pages" % iid)
    except Exception:
        print("pb-group-check: cannot read the notes of !%d (not JSON)" % iid); sys.exit(2)
    fcs = [n for n in notes if isinstance(n, dict) and FC.search(n.get("body") or "")]
    if not fcs: continue
    last = max(fcs, key=lambda n: n.get("created_at") or "")["body"]
    if is_clean(last): continue
    items, ok = open_list(last)
    if not ok:
        unlisted.append(iid)
    for sev, text in items:
        hard = sev in ("blocker", "should fix")
        note = ""
        if hard and iid in follow: note = " (follow-up !%d)" % follow[iid]
        elif hard: blocks.append(iid)
        lines.append("- !%d %s: %s%s" % (iid, sev, text, note))
if lines:
    print("## Open findings carried from the group\n"); print("\n".join(lines))
else:
    print("pb-group-check: no open findings in the MRs merged into %s since its last group MR" % branch)
rc = 0
for iid in unlisted:
    print("pb-group-check: FAIL the latest fix-check of !%d has findings but no readable 'Open findings:' list (one '- <blocker|should fix|low|nit>: <text>' line per finding): ask its reviewer to fix it" % iid); rc = 1
for iid in sorted(set(blocks)):
    print("pb-group-check: FAIL !%d has an open blocker or should-fix: merge a follow-up MR into %s whose description says 'Follow-up for !%d' before the group MR" % (iid, branch, iid)); rc = 1
sys.exit(rc)
PY
