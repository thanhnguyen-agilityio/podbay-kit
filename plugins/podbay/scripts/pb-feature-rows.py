#!/usr/bin/env python3
"""The release's Feature Map rows, from the project's feature data file, and the release folder check.

Usage:
  pb-feature-rows.py rows <data file> <checkout> <previous tag> <head> --release <x.y.z> [--mrs N,N] [--max-rows-per-string N]
  pb-feature-rows.py rows <data file> <checkout> --since-verify <release folder> <head> --release <x.y.z> [...]
      Prints feature-map.md; --mrs keeps only the changes of those MRs' merge commits; --since-verify starts at verify-head: in state.md.
  pb-feature-rows.py pending <absolute release folder>
      Lists the Walk rows of feature-map.md that have no result under "## Manual tier (pb-app-walk)" in verify.md.
      Prints feature-map.md (format in reference/feature-map-rows.md).
  pb-feature-rows.py check <absolute release folder> <x.y.z> <head sha>
      Exit 1 when state.md or feature-map.md in the folder is for another release or head.
Exit: 0 done, 1 mismatch, 2 usage or input error.
"""
import json
import os
import re
import subprocess
import sys

TEXT_FIELDS = ("title", "what", "where", "expect", "check")
STRING = re.compile(r'"((?:[^"\\]|\\.)*)"')


def die(msg, code=2):
    print("feature-rows: " + msg, file=sys.stderr)
    sys.exit(code)


def git(checkout, *args):
    r = subprocess.run(["git", "-C", checkout, *args], capture_output=True, text=True)
    if r.returncode != 0:
        die("git %s failed: %s" % (" ".join(args), r.stderr.strip()))
    return r.stdout


def is_test(path):
    parts = path.split("/")
    return "tests" in parts or "test" in parts or re.search(r"(_test|_tests|\.test|\.spec)\.[a-z]+$", path) is not None


PROSE = re.compile(r"(\.(md|markdown|txt|rst|adoc)$|(^|/)(CHANGELOG|README|LICENSE)[^/]*$)", re.I)


def unescape(s):
    s = s.replace("\\n", " ").replace("\\t", " ")
    return re.sub(r"\\(.)", r"\1", s)


def file_diff(checkout, a, b, files):
    """Changed lines per file: {path: [lines]}; headers read from 'diff --git' blocks only."""
    out, cur, head = {}, None, False
    if not files:
        return out
    for line in git(checkout, "-c", "diff.noprefix=false", "-c", "core.quotePath=false", "diff", "-U0", "--no-renames", a, b, "--", *files).splitlines():
        if line.startswith("diff --git "):
            cur, head = None, True
        elif head and line.startswith("+++ "):
            p = line[4:].strip().strip('"')
            cur = p[2:] if p.startswith("b/") else None
            if cur is None and line.startswith("+++ /dev/null"):
                cur = None
        elif head and line.startswith("--- "):
            p = line[4:].strip().strip('"')
            if p.startswith("a/"):
                cur = cur or p[2:]
        elif line.startswith("@@"):
            head = False
            if cur:
                out.setdefault(cur, []).append(line)
        elif not head and cur and line[:1] in ("+", "-"):
            out.setdefault(cur, []).append(line)
    return out


def ui_string(s):
    return len(s) >= 8 and re.search(r"[A-Za-z]", s) and " " in s.strip()


def src_files(src):
    out = []
    for part in src.split(";"):
        part = part.strip()
        p = part.split(" (")[0].strip()
        m = re.search(r"\((.*)\)", part)
        syms = [s.strip().split("::")[-1].split(".")[-1] for s in m.group(1).split(",")] if m else []
        if p:
            out.append((p, [s for s in syms if re.match(r"^\w+$", s)]))
    return out


def same_file(a, b):
    if a == b:
        return True
    short, long_ = (a, b) if len(a) < len(b) else (b, a)
    return "/" in short and long_.endswith("/" + short)


def rows_cmd(argv):
    pos, opt = [], {}
    i = 0
    while i < len(argv):
        if argv[i] in ("--release", "--mrs", "--max-rows-per-string", "--since-verify") and i + 1 < len(argv):
            opt[argv[i]] = argv[i + 1]
            i += 2
        else:
            pos.append(argv[i])
            i += 1
    if "--since-verify" in opt and len(pos) != 3:
        die("--since-verify takes the place of the previous tag: rows <data file> <checkout> --since-verify <release folder> <head> --release <x.y.z>")
    if "--since-verify" in opt:
        vh = header(os.path.join(opt["--since-verify"], "state.md"), ("verify-head",))
        if not vh or not vh.get("verify-head"):
            die("no verify-head: line in %s" % os.path.join(opt["--since-verify"], "state.md"))
        pos = pos[:2] + [vh["verify-head"]] + pos[2:]
    if len(pos) != 4 or "--release" not in opt:
        die(__doc__.strip().splitlines()[3].strip())
    data_path, checkout, tag, head = pos
    release = opt["--release"]
    mrs = {int(x) for x in opt.get("--mrs", "").split(",") if x.strip().isdigit()}
    if "--mrs" in opt and not mrs:
        die("--mrs needs MR numbers, for example --mrs 41,43")
    cap = opt.get("--max-rows-per-string", "5")
    if not cap.isdigit() or int(cap) < 1:
        die("--max-rows-per-string needs a number of 1 or more")
    cap = int(cap)
    try:
        data = json.load(open(data_path, encoding="utf-8"))
    except OSError as e:
        die("cannot read the data file: %s" % e)
    except ValueError as e:
        die("the data file is not JSON: %s" % e)
    rows = data.get("rows") if isinstance(data, dict) else None
    if not isinstance(rows, list) or not rows:
        die("the data file has no 'rows' list")
    for r in rows:
        if not isinstance(r, dict) or not all(isinstance(r.get(k), str) for k in ("id", "area", "title", "src")):
            die("every row needs the text fields id, area, title and src: %r" % (r.get("id") if isinstance(r, dict) else r))
    head_sha = git(checkout, "rev-parse", "--verify", head + "^{commit}").strip()
    git(checkout, "rev-parse", "--verify", tag + "^{commit}")
    pairs = [(tag, head_sha)]
    if mrs:
        pairs, seen = [], set()
        for rec in git(checkout, "log", "--first-parent", "--merges", "--format=%H%x00%B%x01", "%s..%s" % (tag, head_sha)).split("\x01"):
            if "\x00" not in rec:
                continue
            sha, body = rec.strip().split("\x00", 1)
            nums = {int(n) for n in re.findall(r"See merge request \S*!(\d+)\b", body)} & mrs
            if nums:
                pairs.append((sha + "^1", sha))
                seen |= nums
        missing = sorted(mrs - seen)
        mrs = seen
        if missing and "--since-verify" in opt:
            print("feature-rows: %s merged before the verify head; left out of this re-run" % ", ".join("!%d" % n for n in missing), file=sys.stderr)
        elif missing:
            die("no merge commit in %s..%s names %s" % (tag, head_sha, ", ".join("!%d" % n for n in missing)))
    changed, lines = [], {}
    for a, b in pairs:
        ch = [f for f in git(checkout, "-c", "core.quotePath=false", "diff", "--name-only", "--no-renames", a, b).splitlines() if f]
        for f, ls in file_diff(checkout, a, b, ch).items():
            lines.setdefault(f, []).extend(ls)
        changed += [f for f in ch if f not in changed]
    for f in changed:
        lines.setdefault(f, [])
    added, before = set(), set()
    for f, ls in lines.items():
        if is_test(f) or PROSE.search(f):
            continue
        for line in ls:
            if line.startswith("+"):
                added.update(unescape(m.group(1)) for m in STRING.finditer(line[1:]))
            elif line.startswith("-"):
                before.update(unescape(m.group(1)) for m in STRING.finditer(line[1:]))
    added = {x for x in added - before if ui_string(x)}
    texts = [" ".join(r.get(k, "") for k in TEXT_FIELDS if isinstance(r.get(k), str)).lower() for r in rows]
    common = {s for s in added if sum(1 for t in texts if s.lower() in t) > cap}
    if common:
        print("feature-rows: %d added strings are too common (in more than %d rows) and left out" % (len(common), cap), file=sys.stderr)
    added -= common
    bodies, pats = {}, {}

    def sym_re(sym):
        if sym not in pats:
            pats[sym] = re.compile(r"\b%s\b" % re.escape(sym))
        return pats[sym]

    found = []
    for r, text in zip(rows, texts):
        why = []
        for f, syms in src_files(r["src"]):
            hit = next((c for c in changed if same_file(c, f)), None)
            if not hit:
                continue
            if hit not in bodies:
                bodies[hit] = "\n".join(lines.get(hit, []))
            body = bodies[hit]
            if (not syms or any(sym_re(s).search(body) for s in syms)) and "file " + hit not in why:
                why.append("file " + hit)
        for s in sorted(added):
            if s.lower() in text:
                why.append('string "%s"' % s)
        for n in r.get("mr", []) if isinstance(r.get("mr"), list) else []:
            if n in mrs:
                why.append("mr !%d" % n)
        if why:
            found.append((r, why))
    cell = lambda s: s.replace("|", "\\|").replace("\n", " ")
    print("# Feature Map rows: release %s" % release)
    print()
    print("release: %s" % release)
    print("head: %s" % head_sha)
    print("tag: %s" % tag)
    print("source: %s (%s)" % (os.path.abspath(data_path), data.get("base", "no base")))
    print("rows: %d of %d (walk %d, file matches only %d)" % (len(found), len(rows), sum(1 for _, w in found if any(not x.startswith("file ") for x in w)), sum(1 for _, w in found if all(x.startswith("file ") for x in w))))
    print()
    walk = [(r, w) for r, w in found if any(not x.startswith("file ") for x in w)]
    files = [(r, w) for r, w in found if all(x.startswith("file ") for x in w)]
    for title, part in (("Walk", walk), ("File matches only", files)):
        print("## %s" % title)
        print()
        print("| id | area | title | why |")
        print("|---|---|---|---|")
        for r, why in part:
            print("| %s | %s | %s | %s |" % (cell(r["id"]), cell(r["area"]), cell(r["title"]), cell("; ".join(why))))
        print()
    by = lambda k: sum(1 for _, w in found if any(x.startswith(k) for x in w))
    print("feature-rows: %d of %d rows; by file %d, by string %d, by mr %d" % (len(found), len(rows), by("file "), by("string "), by("mr ")), file=sys.stderr)


def header(path, keys=("release", "head")):
    vals = {}
    try:
        for line in open(path, encoding="utf-8"):
            if line.startswith("## ") or line.startswith("|"):
                break
            m = re.match(r"^([a-z-]+): (\S+)\s*$", line)
            if m and m.group(1) in keys and m.group(1) not in vals:
                vals[m.group(1)] = m.group(2)
    except OSError:
        return None
    return vals


def check_cmd(argv):
    if len(argv) != 3:
        die(__doc__.strip().splitlines()[5].strip())
    folder, release, sha = argv
    if not os.path.isabs(folder):
        die("give the release folder as an absolute path, not %s" % folder)
    bad = []
    names = ["state.md", "feature-map.md"] + (["verify.md"] if os.path.exists(os.path.join(folder, "verify.md")) else [])
    for name in names:
        vals = header(os.path.join(folder, name))
        if vals is None:
            bad.append("%s is missing in %s" % (name, folder))
            continue
        if vals.get("release") != release:
            bad.append("%s is for release %s, not %s" % (name, vals.get("release", "(no release line)"), release))
        h = vals.get("head", "")
        if len(sha) < 7 or len(h) < 7 or not (h.startswith(sha) or sha.startswith(h)):
            bad.append("%s is for head %s, not %s" % (name, h or "(no head line)", sha))
    for b in bad:
        print("feature-rows: REFUSED: " + b)
    if not bad:
        print("feature-rows: OK: %s is for release %s at %s" % (folder, release, sha))
    sys.exit(1 if bad else 0)


def table_ids(text):
    return [l.split("|")[1].strip() for l in text.splitlines() if l.startswith("| ") and not l.startswith("| id ") and not l.startswith("| row ")]


def pending_cmd(argv):
    if len(argv) != 1 or not os.path.isabs(argv[0]):
        die("usage: pb-feature-rows.py pending <absolute release folder>")
    try:
        fm = open(os.path.join(argv[0], "feature-map.md"), encoding="utf-8").read()
    except OSError as e:
        die("cannot read feature-map.md: %s" % e)
    if "## Walk" not in fm:
        die("feature-map.md has no ## Walk table; write it again with pb-feature-rows.py rows")
    walk = fm.split("## Walk", 1)[1].split("\n## ", 1)[0]
    try:
        v = open(os.path.join(argv[0], "verify.md"), encoding="utf-8").read()
    except OSError:
        v = ""
    done = set()
    if "## Manual tier (pb-app-walk)" in v:
        sec = v.split("## Manual tier (pb-app-walk)", 1)[1].split("\n## ", 1)[0]
        reached = "\n".join(l for l in sec.splitlines() if "not reached" not in l)
        done = set(table_ids(reached))
    rows = [l for l in walk.splitlines() if l.startswith("| ") and not l.startswith("| id ")]
    left = [l for l in rows if l.split("|")[1].strip() not in done]
    for l in left:
        print(" | ".join(c.strip() for c in l.strip("|").split("|")[:3]))
    print("feature-rows: %d of %d walk rows have no result yet" % (len(left), len(rows)), file=sys.stderr)


def main():
    a = sys.argv[1:]
    if not a:
        die("usage: pb-feature-rows.py rows ... | check ... (see the file header)")
    if a[0] == "rows":
        rows_cmd(a[1:])
    elif a[0] == "check":
        check_cmd(a[1:])
    elif a[0] == "pending":
        pending_cmd(a[1:])
    else:
        die("unknown command %s" % a[0])


if __name__ == "__main__":
    main()
