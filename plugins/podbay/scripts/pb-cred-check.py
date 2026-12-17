#!/usr/bin/env python3
"""pb-guard rule 0c: exit 1 when a command could read the real Claude credentials or a keychain secret, else 0.

Input in the environment: CMD (the command), CWD (the session's folder), HOME. The command is normalised first:
one line, quotes and backslashes dropped, lower case, and `//`, `/./` and `x/..` collapsed, so quoting, case and
extra path segments do not hide a path. A search, diff or log in a repo that only names the file passes.
"""
import os
import re
import sys


def norm(cmd):
    n = re.sub(r"[\r\n]", " ", cmd)
    n = n.replace('"', "").replace("'", "").replace("\\", "").lower()
    prev = None
    while prev != n:
        prev = n
        n = re.sub(r"/\./", "/", n)
        n = re.sub(r"/{2,}", "/", n)
        n = re.sub(r"/[^/\s.][^/\s]*/\.\./", "/", n)
    return n


def main():
    cmd = os.environ.get("CMD", "")
    home = os.environ.get("HOME", "")
    cwd = os.environ.get("CWD", "")
    n = norm(cmd)
    homes = {h.lower().rstrip("/") for h in (home, os.path.realpath(home) if home else "") if h}
    H = r"(~[a-z0-9_.-]*|\$home|\$\{home\}|\$\([^)]*\)|`[^`]*`|/users/[^/\s]+|/home/[^/\s]+|/root"
    H += "".join("|" + re.escape(h) for h in homes) + ")"
    G = r"[*?\[$]"
    dirs = r"(^|[\s;&|(])(cd|pushd)(\s+--)?(\s+(" + H + r"[^\s;&|)]*|\.\.[^\s;&|)]*))?\s*($|[;&|)])"
    rules = [
        H + r"/\.claude/\S*\.cred",
        r"\.claude/[^\s/]*(\.cred|" + G + ")",
        H + r"/[^\s/]*" + G,
        r"(^|[\s/=])\.c[a-z]*[*?\[]\S*/",
        r"security(\s+-[a-z]+)*\s+(dump-keychain|export)(\s|$)",
        r"security(\s+-[a-z]+)*\s+find-(generic|internet)-password.*\s-[a-z]*[wg][a-z0-9>&]*(\s|$)",
        r"security\s.*claude code-credentials",
    ]
    for r in rules:
        if re.search(r, n):
            return 1
    if ".cred" in n and re.search(dirs, n):
        return 1
    cwdp = os.path.realpath(cwd).lower() if cwd else ""
    for h in homes:
        if cwdp == h + "/.claude" or cwdp.startswith(h + "/.claude/"):
            if re.search(r"\.cred|[*?\[]|(^|[\s=])\.\.?(/|[\s;&|)]|$)|(^|[\s;&|(])(rg|find|tar|zip|rsync|ditto|grep\s+-[a-z]*r|cp\s+-[a-z]*r)(\s|$)", n):
                return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
