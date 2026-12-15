#!/usr/bin/env python3
# Check and join the CHANGELOG fragments of a checkout: changelog.d/<ticket>.md, one per user-visible MR.
# Usage: pb-changelog-join.py <checkout> [--check | --trace]
#   (none)   print the joined groups for the new version section (Keep a Changelog order)
#   --check  only check the fragments, and that changelog.d/README.md exists
#   --trace  print "changelog.d/<file>: <group>: <line>" per line, for the release state file
# Exit: 0 ok, 1 a fragment is malformed, 2 usage or no changelog.d folder.
import os
import re
import sys

GROUPS = ["Added", "Changed", "Deprecated", "Removed", "Fixed", "Security",
          "Upgrade notes", "Known issues", "Known limits"]
ROUTE = re.compile(r"(![0-9]+|\bmerge request\b|merge_requests/[0-9]+|\bMR\s*#?[0-9]+|\b(?=[0-9a-f]*[0-9])(?=[0-9a-f]*[a-f])[0-9a-f]{7,40}\b)", re.I)


def usage():
    print("usage: pb-changelog-join.py <checkout> [--check | --trace]")
    sys.exit(2)


def parse(path, name):
    errs, items, group = [], [], None
    try:
        with open(path, encoding="utf-8-sig") as f:
            lines = f.read().splitlines()
    except UnicodeDecodeError:
        return [], ["%s: not UTF-8 text" % name]
    for n, line in enumerate(lines, 1):
        if not line.strip():
            continue
        m = re.fullmatch(r"###\s+(.+?)\s*", line)
        if m:
            if m.group(1) not in GROUPS:
                errs.append("%s:%d: unknown group '%s' (use one of: %s)" % (name, n, m.group(1), ", ".join(GROUPS)))
                group = None
            else:
                group = m.group(1)
            continue
        if line.startswith("#"):
            errs.append("%s:%d: only '### <group>' headings belong in a fragment" % (name, n))
            continue
        m = re.fullmatch(r"- (\S.*)", line.rstrip())
        if not m:
            errs.append("%s:%d: a line must start with '- ' (one item is one line; do not wrap it)" % (name, n))
            continue
        if group is None:
            errs.append("%s:%d: a line before any '### <group>' heading" % (name, n))
            continue
        if ROUTE.search(m.group(1)):
            errs.append("%s:%d: no MR or commit references; describe the change as shipped" % (name, n))
            continue
        items.append((group, m.group(1)))
    if not items and not errs:
        errs.append("%s: no line" % name)
    return items, errs


def main():
    args = sys.argv[1:]
    if not args or args[0].startswith("-"):
        usage()
    co, mode = args[0], args[1:]
    if mode not in ([], ["--check"], ["--trace"]):
        usage()
    folder = os.path.join(co, "changelog.d")
    if not os.path.isdir(folder):
        print("pb-changelog-join: no changelog.d folder in %s" % co)
        sys.exit(2)
    def order(n):
        m = re.fullmatch(r"(\d+)(?:-(\d+))?\.md", n)
        return (0, int(m.group(1)), int(m.group(2) or 1), n) if m else (1, 0, 0, n)
    names = sorted((n for n in os.listdir(folder) if n != "README.md" and not n.startswith(".")), key=order)
    allitems, errs = [], []
    for name in names:
        rel = "changelog.d/" + name
        path = os.path.join(folder, name)
        if not name.endswith(".md") or not os.path.isfile(path):
            errs.append("%s: a fragment is a .md file" % rel)
            continue
        items, e = parse(path, rel)
        errs += e
        allitems += [(rel, g, t) for g, t in items]
    if mode == ["--check"] and not os.path.isfile(os.path.join(folder, "README.md")):
        errs.append("changelog.d/README.md: missing; the folder keeps it so that it survives the release's git rm of the fragments")
    if errs:
        print("\n".join(errs))
        sys.exit(1)
    if mode == ["--check"]:
        print("ok: %d fragment%s" % (len(names), "" if len(names) == 1 else "s"))
        return
    if mode == ["--trace"]:
        for rel, g, t in allitems:
            print("%s: %s: %s" % (rel, g, t))
        return
    out = []
    for g in GROUPS:
        lines = [t for _, gg, t in allitems if gg == g]
        if lines:
            out.append("### %s\n\n%s" % (g, "\n".join("- " + t for t in lines)))
    if out:
        print("\n\n".join(out))


main()
