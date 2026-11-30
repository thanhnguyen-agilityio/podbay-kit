#!/usr/bin/env python3
"""Set up one Pod Bay project on this Mac from a manifest (podbay-project.json in the team's notes repo).

Usage: pb-project-setup.py <manifest.json> [--check] [--machine NAME] [--checkouts-dir DIR]

Each step prints one line: ok | fixed | needs you | would fix (--check changes nothing and says "would fix").
It never logs in for you (it prints the command), never edits ~/.claude/settings.json, never installs a plugin,
and never touches a checkout with uncommitted work. Safe to run again. Exit 0 when nothing "needs you", else 1;
exit 2 for a bad manifest or an unknown machine. Schema: reference/project-manifest.md.
"""
import argparse
import difflib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys

NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
ROLE = re.compile(r"^[a-z0-9][a-z0-9-]*$")
WS = re.compile(r"^(src|auto|src-\d\d+)$")
MODEL = re.compile(r"[A-Za-z0-9._\[\]-]+")
PLUGIN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*@[A-Za-z0-9][A-Za-z0-9._-]*$")
MAPLINE = re.compile(r"^- `([^`]+)`\s*=\s*([a-z0-9][a-z0-9-]*)(?:\s+@([A-Za-z0-9][A-Za-z0-9._-]*))?\s*$")
FORGES = ("gh", "glab", "url")


# ---------------------------------------------------------------- pure logic

def validate_manifest(d):
    """Return a list of error strings; empty means the manifest is valid."""
    errs = []
    if not isinstance(d, dict):
        return ["manifest must be a JSON object"]

    def on_ok(v, where):
        if "on" in v and not (isinstance(v["on"], list) and all(isinstance(x, str) and x for x in v["on"])):
            errs.append("%s: 'on' must be a list of machine names" % where)

    p = d.get("project")
    if not isinstance(p, str) or not NAME.fullmatch(p):
        errs.append("project: a name of letters, digits, '.', '_', '-' is required")
    if "root" in d:
        errs.append("root: this key is not supported any more; remove it (checkouts go to <checkouts>/<project>/<ws>/<repo>)")
    rm = d.get("role_map")
    if rm is not None:
        if not isinstance(rm, str) or not rm or os.path.isabs(rm) or rm.startswith("~") or ".." in rm.split("/"):
            errs.append("role_map: must be a path inside the notes repo (relative, no '..')")
    repos = d.get("repos")
    names, notes = set(), 0
    if not isinstance(repos, list) or not repos:
        errs.append("repos: a non-empty list is required")
        repos = []
    for i, r in enumerate(repos):
        w = "repos[%d]" % i
        if not isinstance(r, dict):
            errs.append("%s: must be an object" % w)
            continue
        n = r.get("name")
        if not isinstance(n, str) or not NAME.fullmatch(n):
            errs.append("%s: 'name' must be a folder name (letters, digits, '.', '_', '-')" % w)
        elif n in names:
            errs.append("%s: duplicate name '%s'" % (w, n))
        else:
            names.add(n)
        if r.get("forge") not in FORGES:
            errs.append("%s: 'forge' must be one of gh, glab, url" % w)
        for k in ("source", "branch"):
            v = r.get(k)
            if not isinstance(v, str) or not v.strip() or v.startswith("-") or re.search(r"[\s\x00-\x1f\x7f\x85]", v):
                errs.append("%s: '%s' must be a non-empty string with no whitespace or control character, not starting with '-'" % (w, k))
        for k in ("notes", "kit"):
            if k in r and not isinstance(r[k], bool):
                errs.append("%s: '%s' must be true or false" % (w, k))
        if r.get("notes") is True:
            notes += 1
        on_ok(r, w)
    if notes > 1:
        errs.append("repos: at most one repo may have notes: true")
    if rm and notes == 0:
        errs.append("role_map: needs one repo with notes: true")
    pl = d.get("plugins", [])
    if not isinstance(pl, list) or not all(isinstance(x, str) and PLUGIN.fullmatch(x) for x in pl):
        errs.append("plugins: must be a list of <plugin>@<marketplace>")
    rl = d.get("roles", {})
    if not isinstance(rl, dict):
        errs.append("roles: must be an object like {\"on_demand\": [...]}")
    else:
        od = rl.get("on_demand", [])
        if not isinstance(od, list) or not all(isinstance(x, str) and ROLE.fullmatch(x) for x in od):
            errs.append("roles.on_demand: must be a list of role names (lowercase letters, digits, hyphens)")
        elif od and not rm:
            errs.append("roles.on_demand: needs 'role_map' (the role files sit next to it)")
    cl = d.get("claude", {})
    if not isinstance(cl, dict) or set(cl) - {"modelSettings"}:
        errs.append("claude: must be an object with only the key 'modelSettings'")
    elif "modelSettings" in cl:
        ms = cl["modelSettings"]
        if not isinstance(ms, dict):
            errs.append("claude.modelSettings: must be an object of model id -> settings")
        else:
            for mid, st in ms.items():
                w = "claude.modelSettings[%s]" % mid
                if not MODEL.fullmatch(mid):
                    errs.append("%s: model id must match [A-Za-z0-9._\\[\\]-]+" % w)
                if not isinstance(st, dict) or set(st) - {"autoCompactWindow"} or not st:
                    errs.append("%s: must be an object with only 'autoCompactWindow'" % w)
                    continue
                v = st["autoCompactWindow"]
                if not (v == "auto" or (isinstance(v, int) and not isinstance(v, bool) and v >= 100000)):
                    errs.append("%s: autoCompactWindow must be an integer of at least 100000 or \"auto\"" % w)
    ss = d.get("sessions", [])
    if not isinstance(ss, list):
        errs.append("sessions: must be a list")
        ss = []
    seen_roles = set()
    for i, s in enumerate(ss):
        w = "sessions[%d]" % i
        if not isinstance(s, dict):
            errs.append("%s: must be an object" % w)
            continue
        if isinstance(s.get("role"), str):
            if s["role"] in seen_roles:
                errs.append("%s: role '%s' is used by an earlier session; give each session its own role (use 'on' to share one over machines)" % (w, s["role"]))
            seen_roles.add(s["role"])
        if s.get("repo") not in names:
            errs.append("%s: 'repo' must name a repo in 'repos'" % w)
        if not isinstance(s.get("ws"), str) or not WS.fullmatch(s["ws"]):
            errs.append("%s: 'ws' must be src, auto or src-NN" % w)
        if not isinstance(s.get("role"), str) or not ROLE.fullmatch(s["role"]):
            errs.append("%s: 'role' must be lowercase letters, digits and hyphens" % w)
        if "describe" in s:
            dsc = s["describe"]
            if (not isinstance(dsc, str) or not dsc.strip() or len(dsc) > 120 or dsc.startswith("-") or "`" in dsc
                    or any(ord(c) < 32 or ord(c) == 127 or c in "\u0085\u2028\u2029" for c in dsc)):
                errs.append("%s: 'describe' must be one line of at most 120 characters, with no backtick or control character, not starting with '-'" % w)
        if s.get("ws") == "auto" and not rm:
            errs.append("%s: ws 'auto' needs 'role_map' and a repo with notes: true" % w)
        on_ok(s, w)
    return errs


def for_machine(items, machine):
    """Items with no 'on' apply everywhere; otherwise only when the machine is listed (exact case)."""
    return [i for i in items if "on" not in i or machine in i["on"]]


def next_free_ws(existing):
    """Lowest src-NN (two digits: 01, 02, ...) that is not in `existing`."""
    taken = set(existing)
    n = 1
    while "src-%02d" % n in taken:
        n += 1
    return "src-%02d" % n


def tilde(path, home):
    path, home = os.path.normpath(path), os.path.normpath(home)
    if path == home:
        return "~"
    if path.startswith(home.rstrip(os.sep) + os.sep):
        return "~/" + os.path.relpath(path, home)
    return path


def map_entry(path, role, machine, home):
    return "- `%s` = %s @%s" % (tilde(path, home), role, machine)


def mapped_ws(text, machine, role, project_dir, repo, home):
    """The src-NN already mapped to `role` on `machine` for this repo in the role map, or None."""
    want_parent = os.path.realpath(project_dir)
    for line in text.split("\n"):
        m = MAPLINE.match(line)
        if not m or m.group(3) != machine or m.group(2) != role:
            continue
        p = os.path.realpath(os.path.expanduser(m.group(1).replace("~", home, 1) if m.group(1).startswith("~") else m.group(1)))
        ws_dir = os.path.dirname(p)
        if os.path.basename(p) == repo and os.path.dirname(ws_dir) == want_parent and re.fullmatch(r"src-\d\d+", os.path.basename(ws_dir)):
            return os.path.basename(ws_dir)
    return None


def _expand(p, home):
    return os.path.expanduser(p.replace("~", home, 1)) if p.startswith("~") else p


def _under(path, folder):
    for a in (os.path.normpath(path), os.path.realpath(path)):
        for b in (os.path.normpath(folder), os.path.realpath(folder)):
            if a == b or a.startswith(b.rstrip(os.sep) + os.sep):
                return True
    return False


def rewrite_role_map(text, machine, entries, project_dir, home, exists=os.path.exists):
    """Rewrite only this machine's lines of this project. `entries` is a list of (checkout path, role).
    Dropped: a line '@machine' under project_dir whose role is one of the entries' roles or whose checkout no
    longer exists, and a line '@machine' on an entry's own path. Everything else stays: plain lines (an '@machine'
    line wins over them in pb-role.py), lines of other machines or other projects, and all other text.
    The new lines go where the first dropped line was (else after the last map line, else at the end).
    Running it twice changes nothing more."""
    crlf = "\r\n" in text
    had_nl = text.endswith("\n") or text == ""
    text = text.replace("\r\n", "\n")
    roles = set(r for _, r in entries)
    paths = set(os.path.normpath(p) for p, _ in entries)
    new_lines = [map_entry(p, r, machine, home) for p, r in entries]
    body = text[:-1].split("\n") if text.endswith("\n") else (text.split("\n") if text else [])
    out, pos, last_map = [], None, None
    for line in body:
        m = MAPLINE.match(line)
        drop = False
        if m and m.group(3) == machine:
            p = _expand(m.group(1), home)
            drop = os.path.normpath(p) in paths or (_under(p, project_dir) and (m.group(2) in roles or not exists(p)))
        if drop:
            if pos is None:
                pos = len(out)
            continue
        out.append(line)
        if m:
            last_map = len(out) - 1
    if pos is None:
        pos = (last_map + 1) if last_map is not None else len(out)
    out[pos:pos] = new_lines
    res = "\n".join(out) + ("\n" if had_nl else "")
    return res.replace("\n", "\r\n") if crlf else res


def plain_kept(text, entries, home):
    """Plain (no machine) map lines on a path that an entry now also covers; they are kept."""
    paths = set(os.path.normpath(p) for p, _ in entries)
    res = []
    for line in text.split("\n"):
        m = MAPLINE.match(line)
        if m and m.group(3) is None and os.path.normpath(_expand(m.group(1), home)) in paths:
            res.append(m.group(1))
    return res


def claude_settings_diffs(cfg, current):
    """[(model, key, wanted, have, ok)] for the manifest's claude.modelSettings against ~/.claude/settings.json's
    modelSettings (`current` is that parsed file, or None when it is missing)."""
    have = current.get("modelSettings", {}) if isinstance(current, dict) else {}
    have = have if isinstance(have, dict) else {}
    res = []
    for mid, st in cfg.get("modelSettings", {}).items():
        for k, v in st.items():
            cur = have.get(mid, {}).get(k) if isinstance(have.get(mid), dict) else None
            res.append((mid, k, v, cur, cur is not None and cur == v and type(cur) == type(v)))
    return res


def missing_role_files(roles, roles_dir, exists=os.path.isfile):
    """Roles (each once, in order) that have no <roles_dir>/<role>.md."""
    seen, res = set(), []
    for r in roles:
        if r not in seen:
            seen.add(r)
            if not exists(os.path.join(roles_dir, r + ".md")):
                res.append(r)
    return res


def start_commands(project, pairs):
    """Lines the skill runs after the user's yes: start, then describe, per (session, checkout path)."""
    out = []
    for s, path in pairs:
        ws = os.path.basename(os.path.dirname(path))
        out.append("podbay-dev start %s %s --ws %s" % (project, s["repo"], ws))
        if s.get("describe"):
            out.append("podbay-dev describe <session id> %s" % shlex.quote(s["describe"]))
    return out


def plugin_installed(listing, name):
    return name in re.split(r"[\s,()]+", listing)


def dirty_from_porcelain(out):
    """True when `git status --porcelain --untracked-files=all` shows work, ignoring only .podbay/ and
    .claude/settings.local.json (the two paths this script writes)."""
    for line in out.split("\n"):
        if not line.strip():
            continue
        path = line[3:].strip().strip('"')
        if path == ".claude/settings.local.json" or path == ".podbay" or path.startswith(".podbay/"):
            continue
        return True
    return False


def _norm_url(u):
    """(host or None, lowercase path without .git) for gh/glab shorthand, ssh, scp-like and https forms."""
    u = u.strip()
    m = re.match(r"^[A-Za-z][A-Za-z0-9+.-]*://(?:[^@/]*@)?([^/:]+)(?::\d+)?/(.*)$", u)
    if m:
        host, path = m.group(1), m.group(2)
    else:
        m = re.match(r"^(?:[^@/:]+@)?([^/:]+):(?!//)(.*)$", u)
        if m and "/" not in m.group(1):
            host, path = m.group(1), m.group(2)
        else:
            host, path = None, u
    path = path.strip("/")
    if path.endswith(".git"):
        path = path[:-4]
    return (host.lower() if host else None), path.strip("/").lower()


def origin_matches(forge, source, origin):
    """Does the checkout's origin URL name the manifest's source? Shorthand (owner/repo) compares the path only."""
    sh, sp = _norm_url(source)
    oh, op = _norm_url(origin)
    return sp == op and (sh is None or oh is None or sh == oh)


def write_atomic(path, text):
    path = os.path.realpath(path)  # a symlinked file is written through to its target
    tmp = "%s.tmp-%d" % (path, os.getpid())
    try:
        with open(tmp, "w", encoding="utf-8", newline="") as fh:
            fh.write(text)
        if os.path.exists(path):
            shutil.copymode(path, tmp)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.remove(tmp)


def read_text(path):
    """(text, error): error is None, "missing", or the reason the file could not be read."""
    try:
        with open(path, encoding="utf-8", newline="") as fh:
            return fh.read(), None
    except FileNotFoundError:
        return None, "missing"
    except Exception as e:
        return None, str(e)


# ---------------------------------------------------------------- running things

def run(cmd, cwd=None, timeout=1800):
    try:
        env = dict(os.environ, GIT_TERMINAL_PROMPT="0")
        p = subprocess.run(cmd, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           universal_newlines=True, timeout=timeout)
        return p.returncode, p.stdout.strip()
    except FileNotFoundError:
        return 127, "%s: command not found" % cmd[0]
    except Exception as e:  # timeout and the like
        return 1, str(e)


def podbay_dev():
    return shutil.which("podbay-dev") or (os.path.expanduser("~/.local/bin/podbay-dev")
                                          if os.path.exists(os.path.expanduser("~/.local/bin/podbay-dev")) else None)


def podbay_setup():
    exe = podbay_dev()
    if not exe:
        return {}
    rc, out = run([exe, "setup"], timeout=20)
    try:
        d = json.loads(out) if rc == 0 else {}
    except Exception:
        d = {}
    return d if isinstance(d, dict) else {}


def git(co, *args):
    return run(["git", "-C", co] + list(args))


def is_dirty(co):
    rc, out = git(co, "status", "--porcelain", "--untracked-files=all")
    return rc != 0 or dirty_from_porcelain(out)


class Report:
    def __init__(self, check):
        self.check, self.rows = check, []

    def add(self, step, item, status, note=""):
        self.rows.append((step, item, status, note))
        print("%-10s %s: %s%s" % (status, step, item, " - " + note if note else ""), flush=True)

    def fix(self, step, item, note=""):
        self.add(step, item, "would fix" if self.check else "fixed", note)


def ensure_branch(rep, step, item, co, branch):
    rc, cur = git(co, "rev-parse", "--abbrev-ref", "HEAD")
    if rc != 0:
        rep.add(step, item, "needs you", "not a git checkout: %s" % co)
        return
    if cur == branch:
        rep.add(step, item, "ok", "on %s" % branch)
        return
    if cur == "HEAD":
        rep.add(step, item, "needs you", "detached HEAD (maybe with commits that are on no branch), not switched to '%s'; switch by hand" % branch)
        return
    if is_dirty(co):
        rep.add(step, item, "needs you", "has uncommitted work on '%s', not switched to '%s'; commit or stash, then run again" % (cur, branch))
        return
    if rep.check:
        rep.fix(step, item, "switch from '%s' to '%s'" % (cur, branch))
        return
    rc, out = git(co, "switch", branch)
    if rc != 0:
        git(co, "fetch", "origin", branch)
        rc, out = git(co, "switch", "-c", branch, "--track", "origin/%s" % branch)
    if rc != 0:
        rep.add(step, item, "needs you", "cannot switch to '%s': %s" % (branch, out.split("\n")[-1]))
    else:
        rep.fix(step, item, "switched to %s" % branch)


# ---------------------------------------------------------------- steps

def step_tools(rep, repos):
    for tool, cmd, install, login in (("gh", ["gh", "auth", "status"], "brew install gh", "gh auth login"),):
        rc, out = run(cmd, timeout=30)
        if rc == 127:
            rep.add("tools", tool, "needs you", "not installed; run: %s" % install)
        elif rc != 0:
            rep.add("tools", tool, "needs you", "not signed in; run: ! %s" % login)
        else:
            rep.add("tools", tool, "ok", "signed in")
    if any(r["forge"] == "glab" or (r["forge"] == "url" and "gitlab" in r["source"]) for r in repos):
        rc, out = run(["glab", "auth", "status"], timeout=30)
        if rc == 127:
            rep.add("tools", "glab", "needs you", "not installed; run: brew install glab")
        elif rc != 0:
            rep.add("tools", "glab", "needs you", "not signed in; run: ! glab auth login")
        else:
            rep.add("tools", "glab", "ok", "signed in")
    for key, label in (("user.name", "Your Name"), ("user.email", "you@example.com")):
        rc, out = run(["git", "config", "--global", key])
        if rc != 0 or not out:
            rep.add("tools", "git " + key, "needs you", 'not set; run: git config --global %s "%s"' % (key, label))
        else:
            rep.add("tools", "git " + key, "ok", out)
    exe = podbay_dev()
    rc, out = run([exe, "--version"], timeout=20) if exe else (127, "")
    if rc != 0:
        rep.add("tools", "podbay-dev", "needs you", "not found; install the Pod Bay app and its podbay-dev command")
    else:
        rep.add("tools", "podbay-dev", "ok", out.split("\n")[0])


def origin_check(r, co):
    """(ok, text): does the checkout's origin name the manifest source?"""
    rc, origin = git(co, "config", "--get", "remote.origin.url")
    return (rc == 0 and origin_matches(r["forge"], r["source"], origin)), (origin if rc == 0 else "")


def step_repos(rep, project, ck_project, repos):
    """Return (names planned for clone under --check, {name: origin ok}). Gates later steps on the origin."""
    exe = podbay_dev()
    planned, origin_ok = set(), {}
    for r in repos:
        co = os.path.join(ck_project, "src", r["name"])
        item = "repo %s" % r["name"]
        if os.path.exists(co) and not os.path.isdir(co):
            rep.add("repos", item, "needs you", "%s is a file, not a checkout; move it away, then run again" % co)
            continue
        if not os.path.isdir(co):
            if rep.check:
                rep.fix("repos", item, "clone with podbay-dev clone %s %s %s" % (r["forge"], r["source"], project))
                planned.add(r["name"])
                origin_ok[r["name"]] = True
                continue
            if not exe:
                rep.add("repos", item, "needs you", "podbay-dev is missing, cannot clone")
                continue
            srcdir = os.path.join(ck_project, "src")
            before = set(os.listdir(srcdir)) if os.path.isdir(srcdir) else set()
            rc, out = run([exe, "clone", r["forge"], r["source"], project])
            if rc != 0 or not os.path.isdir(co):
                made = sorted(set(os.listdir(srcdir)) - before) if os.path.isdir(srcdir) else []
                why = ("podbay-dev clone made the folder %s, but the manifest 'name' is '%s'; make them equal" % (", ".join("'%s'" % x for x in made), r["name"])) if rc == 0 and made else \
                      "clone failed: %s" % (out.split("\n")[-1] if out else "no checkout at " + co)
                rep.add("repos", item, "needs you", why)
                continue
            rep.fix("repos", item, "cloned")
        ok, origin = origin_check(r, co)
        origin_ok[r["name"]] = ok
        if not ok:
            rep.add("repos", item + " origin", "needs you", "origin is '%s', the manifest says '%s'; nothing is done with this repo" % (origin or "none", r["source"]))
            continue
        ensure_branch(rep, "repos", item + " branch", co, r["branch"])
    return planned, origin_ok


def step_sessions(rep, project, ck_project, repos_by_name, sessions, role_text, home, planned_repos, map_planned=False, origin_ok=None):
    """Return {role: checkout path} for the sessions that resolved."""
    resolved, used = {}, set()
    origin_ok = origin_ok if origin_ok is not None else {}
    exists = lambda p: os.path.isdir(p)
    for s in sessions:
        repo, ws, role = s["repo"], s["ws"], s["role"]
        item = "session %s (%s %s)" % (role, repo, ws)
        if repo not in repos_by_name:
            rep.add("sessions", item, "needs you", "repo '%s' is not set up on this machine ('on' of the repo)" % repo)
            continue
        src = os.path.join(ck_project, "src", repo)
        src_ready = exists(src) or repo in planned_repos
        if ws == "src":
            if exists(src):
                resolved[role] = src
                rep.add("sessions", item, "ok", src)
            elif src_ready:
                resolved[role] = src
                rep.fix("sessions", item, "after clone: %s" % src)
            else:
                rep.add("sessions", item, "needs you", "no checkout at %s" % src)
            continue
        if re.fullmatch(r"src-\d\d+", ws):
            p = os.path.join(ck_project, ws, repo)
            if exists(p):
                resolved[role] = p
                rep.add("sessions", item, "ok", p)
            else:
                rep.add("sessions", item, "needs you", "no checkout at %s; run: podbay-dev ws-new %s" % (p, project))
            continue
        # ws == auto
        if role_text is None and not (rep.check and map_planned):
            rep.add("sessions", item, "needs you", "the role map cannot be read, so no workspace is chosen or cloned")
            continue
        mapped = mapped_ws(role_text or "", rep.machine, role, ck_project, repo, home)
        if mapped and exists(os.path.join(ck_project, mapped, repo)):
            p = os.path.join(ck_project, mapped, repo)
            used.add(mapped)
            ok, origin = origin_check(repos_by_name[repo], p)
            if not ok:
                rep.add("sessions", item, "needs you", "origin of %s is '%s', the manifest says '%s'; not switching its branch" % (p, origin or "none", repos_by_name[repo]["source"]))
                continue
            resolved[role] = p
            ensure_branch(rep, "sessions", item, p, repos_by_name[repo]["branch"])
            continue
        names = set(os.listdir(ck_project)) if exists(ck_project) else set()
        name = next_free_ws(names | used)
        used.add(name)
        p = os.path.join(ck_project, name, repo)
        if not src_ready:
            rep.add("sessions", item, "needs you", "no source checkout at %s to clone from" % src)
            continue
        if not origin_ok.get(repo, False):
            rep.add("sessions", item, "needs you", "the origin of %s does not match the manifest source; not cloning from it" % src)
            continue
        if rep.check:
            resolved[role] = p
            rep.fix("sessions", item, "clone %s into %s" % (repo, p))
            continue
        rc, url = git(src, "config", "--get", "remote.origin.url")
        if rc != 0:
            rep.add("sessions", item, "needs you", "no origin remote in %s" % src)
            continue
        os.makedirs(os.path.dirname(p), exist_ok=True)
        rc, out = run(["git", "clone", url, p])
        if rc != 0:
            shutil.rmtree(os.path.dirname(p), ignore_errors=True)  # the folder src-NN was free, so it is only ours
            rep.add("sessions", item, "needs you", "git clone failed: %s" % out.split("\n")[-1])
            continue
        resolved[role] = p
        rep.fix("sessions", item, "cloned into %s" % p)
        ensure_branch(rep, "sessions", item + " branch", p, repos_by_name[repo]["branch"])
    return resolved


def step_role_map(rep, map_file, role_text, role_err, sessions, resolved, home, project_dir, notes_planned=False):
    if not sessions:
        rep.add("role map", "sessions", "ok", "no sessions for this machine")
        return
    if role_text is None and notes_planned and rep.check:
        rep.fix("role map", map_file, "rewrite after clone")
        return
    if role_text is None:
        why = "file not found; the notes repo is not checked out here or the path is wrong" if role_err == "missing" else "cannot read it: %s" % role_err
        rep.add("role map", map_file, "needs you", why)
        return
    entries = [(resolved[s["role"]], s["role"]) for s in sessions if s["role"] in resolved]
    new = rewrite_role_map(role_text, rep.machine, entries, project_dir, home)
    kept = plain_kept(role_text, entries, home)
    note = "lines for %s rewritten, not committed" % rep.machine
    if kept:
        note += "; kept plain line for %s (the @%s line wins here)" % (", ".join(kept), rep.machine)
    if new == role_text:
        rep.add("role map", map_file, "ok", "lines for %s are up to date" % rep.machine + ("; kept plain line for %s" % ", ".join(kept) if kept else ""))
        return
    diff = "".join(difflib.unified_diff(role_text.splitlines(True), new.splitlines(True), "role map (now)", "role map (new)"))
    if not rep.check:
        try:
            write_atomic(map_file, new)
        except Exception as e:
            rep.add("role map", map_file, "needs you", "cannot write it: %s" % e)
            return
    rep.fix("role map", map_file, note)
    print(diff, end="", flush=True)


def step_role_files(rep, notes_co, role_map, roles, notes_planned):
    rdir = os.path.join(notes_co, os.path.dirname(role_map))
    item = "roles %s" % ", ".join(sorted(set(roles))) if roles else "roles"
    if not os.path.isdir(notes_co):
        if notes_planned:
            rep.fix("role files", item, "check after clone")
        else:
            rep.add("role files", item, "needs you", "no notes checkout at %s" % notes_co)
        return
    missing = missing_role_files(roles, rdir)
    if missing:
        rep.add("role files", ", ".join(missing), "needs you", "no file %s/<role>.md; add it in the notes repo" % rdir)
    else:
        rep.add("role files", item, "ok", "every role has a file in %s" % rdir)


def step_kit_env(rep, ck_project, repos, planned=(), origin_ok=None):
    origin_ok = origin_ok if origin_ok is not None else {}
    for r in repos:
        if not (r.get("kit") or r.get("notes")):
            continue
        co = os.path.join(ck_project, "src", r["name"])
        item = "repo %s" % r["name"]
        if not os.path.isdir(co):
            if r["name"] in planned:
                rep.fix("kit env", item, "after clone")
            else:
                rep.add("kit env", item, "needs you", "no checkout at %s" % co)
            continue
        if not origin_ok.get(r["name"], False):
            rep.add("kit env", item, "needs you", "origin does not match the manifest source; no settings or exclude written")
            continue
        real = os.path.realpath(co)
        f = os.path.join(co, ".claude", "settings.local.json")
        data, note = {}, []
        if r.get("notes") and os.path.exists(f):
            try:
                with open(f, encoding="utf-8") as fh:
                    data = json.load(fh)
                if not isinstance(data, dict) or not isinstance(data.get("env", {}), dict):
                    raise ValueError("unexpected shape")
            except Exception as e:
                rep.add("kit env", item, "needs you", "%s is not valid settings JSON (%s); fix it by hand" % (f, e))
                continue
        rc, ex = git(co, "rev-parse", "--git-path", "info/exclude")
        exf = ex if os.path.isabs(ex) else os.path.join(co, ex)
        extext = read_text(exf)[0] or ""
        has_excl = any(l.strip() in (".podbay", ".podbay/") for l in extext.split("\n"))
        # PB_KIT_REPO only for the notes repo: pb-guard never allows main in the kit, so the kit checkout gets none.
        need_env = bool(r.get("notes")) and data.get("env", {}).get("PB_KIT_REPO") != real
        if not need_env and has_excl:
            rep.add("kit env", item, "ok", "PB_KIT_REPO set, .podbay/ excluded" if r.get("notes") else ".podbay/ excluded")
            continue
        if not rep.check:
            if need_env:
                data.setdefault("env", {})["PB_KIT_REPO"] = real
                os.makedirs(os.path.dirname(f), exist_ok=True)
                write_atomic(f, json.dumps(data, indent=2, ensure_ascii=False) + "\n")
            if not has_excl and rc == 0:
                os.makedirs(os.path.dirname(exf), exist_ok=True)
                write_atomic(exf, extext + ("" if extext.endswith("\n") or not extext else "\n") + ".podbay/\n")
        if need_env:
            note.append("PB_KIT_REPO=%s" % real)
        if not has_excl:
            note.append(".podbay/ in .git/info/exclude")
        rep.fix("kit env", item, ", ".join(note))


def step_plugins(rep, plugins):
    if not plugins:
        return
    rc, out = run(["claude", "plugin", "list"], timeout=60)
    if rc != 0:
        rep.add("plugins", "claude plugin list", "needs you", "failed (%s); install each by hand: %s" % (
            out.split("\n")[0] if out else "no output", "; ".join("claude plugin install " + p for p in plugins)))
        return
    for p in plugins:
        if plugin_installed(out, p):
            rep.add("plugins", p, "ok", "installed")
        else:
            rep.add("plugins", p, "needs you", "run: claude plugin install %s" % p)


def step_claude_settings(rep, cfg, home):
    f = os.path.join(home, ".claude", "settings.json")
    text, err = read_text(f)
    current = None
    if text is not None:
        try:
            current = json.loads(text)
        except Exception as e:
            rep.add("claude settings", f, "needs you", "not valid JSON (%s); fix it by hand" % e)
            return
    elif err != "missing":
        rep.add("claude settings", f, "needs you", "cannot read it: %s" % err)
        return
    for mid, k, want, have, ok in claude_settings_diffs(cfg, current):
        item = "%s %s" % (mid, k)
        if ok:
            rep.add("claude settings", item, "ok", "%s" % json.dumps(want))
        else:
            snippet = json.dumps({"modelSettings": {mid: {k: want}}})
            rep.add("claude settings", item, "needs you", "%s; merge this into ~/.claude/settings.json: %s" % (
                "not set" if have is None else "now %s" % json.dumps(have), snippet))


def step_role_env(rep, map_file, home):
    shown = tilde(map_file, home)
    f = os.path.join(home, ".claude", "settings.json")
    cur = None
    try:
        with open(f, encoding="utf-8") as fh:
            cur = json.load(fh).get("env", {}).get("PB_ROLE_MAP")
    except Exception:
        pass
    if isinstance(cur, str) and os.path.realpath(os.path.expanduser(cur)) == os.path.realpath(map_file):
        rep.add("PB_ROLE_MAP", f, "ok", cur)
    else:
        rep.add("PB_ROLE_MAP", f, "needs you", 'add this line to the "env" block of ~/.claude/settings.json: %s: %s%s' % (
            json.dumps("PB_ROLE_MAP"), json.dumps(shown), "" if cur is None else " (now: %s)" % cur))


# ---------------------------------------------------------------- main

def main(argv=None):
    ap = argparse.ArgumentParser(description="Set up one Pod Bay project on this Mac from a manifest.")
    ap.add_argument("manifest")
    ap.add_argument("--check", action="store_true", help="change nothing; print 'would fix'")
    ap.add_argument("--machine", help="this machine's name (else PB_MACHINE, else podbay-dev setup)")
    ap.add_argument("--checkouts-dir", help="the folder for checkouts (else podbay-dev setup, else ~/myprojects)")
    a = ap.parse_args(argv)
    try:
        with open(a.manifest, encoding="utf-8") as fh:
            man = json.load(fh)
    except Exception as e:
        print("Cannot read the manifest %s: %s" % (a.manifest, e), file=sys.stderr)
        return 2
    errs = validate_manifest(man)
    if errs:
        print("Invalid manifest %s:" % a.manifest, file=sys.stderr)
        for e in errs:
            print("  - " + e, file=sys.stderr)
        return 2
    setup = None
    machine = a.machine or os.environ.get("PB_MACHINE", "").strip()
    if not machine:
        setup = podbay_setup()
        machine = setup.get("machine") if isinstance(setup.get("machine"), str) else ""
    if not machine:
        print("This machine's name is unknown. Pass --machine NAME, set PB_MACHINE, or run: podbay-dev setup", file=sys.stderr)
        return 2
    if not NAME.fullmatch(machine):
        print("The machine name %r is not valid (letters, digits, '.', '_', '-'; the same rule as the role map). Pass --machine NAME." % machine, file=sys.stderr)
        return 2
    ck = a.checkouts_dir
    if not ck:
        if setup is None:
            setup = podbay_setup()
        ck = setup.get("checkouts") if isinstance(setup.get("checkouts"), str) and setup.get("checkouts") else "~/myprojects"
    if "`" in ck or "\n" in ck or "\r" in ck:
        print("The checkouts folder %r has a backtick or a newline; the role map cannot hold such a path." % ck, file=sys.stderr)
        return 2
    ck = os.path.abspath(os.path.expanduser(ck))
    home = os.path.expanduser("~")
    project = man["project"]
    ck_project = os.path.join(ck, project)
    repos = for_machine(man["repos"], machine)
    by_name = dict((r["name"], r) for r in repos)
    sessions = for_machine(man.get("sessions", []), machine)
    rep = Report(a.check)
    rep.machine = machine
    print("%s on %s, checkouts in %s%s" % (project, machine, ck, " (check only)" if a.check else ""))

    step_tools(rep, repos)
    planned, origin_ok = step_repos(rep, project, ck_project, repos)
    notes = next((r for r in repos if r.get("notes")), None)
    map_file = os.path.join(ck_project, "src", notes["name"], man["role_map"]) if notes and man.get("role_map") else None
    role_text, role_err = read_text(map_file) if map_file else (None, "missing")
    notes_planned = bool(notes) and notes["name"] in planned
    resolved = step_sessions(rep, project, ck_project, by_name, sessions, role_text, home, planned, notes_planned, origin_ok)
    if map_file and origin_ok.get(notes["name"]) is False:
        rep.add("role map", map_file, "needs you", "origin of the notes repo does not match the manifest source; not rewritten")
    elif map_file:
        step_role_map(rep, map_file, role_text, role_err, sessions, resolved, home, ck_project, notes_planned)
    if map_file:
        all_roles = [s["role"] for s in man.get("sessions", [])] + list(man.get("roles", {}).get("on_demand", []))
        if origin_ok.get(notes["name"]) is False:
            rep.add("role files", "roles", "needs you", "origin of the notes repo does not match; role files not checked")
        else:
            step_role_files(rep, os.path.join(ck_project, "src", notes["name"]), man["role_map"], all_roles, notes_planned)
    step_kit_env(rep, ck_project, repos, planned, origin_ok)
    step_plugins(rep, man.get("plugins", []))
    if man.get("claude", {}).get("modelSettings"):
        step_claude_settings(rep, man["claude"], home)
    if map_file:
        step_role_env(rep, map_file, home)

    print("\nSummary")
    for step, item, status, note in rep.rows:
        print("| %-10s | %-9s | %s%s |" % (step, status, item, " - " + note if note else ""))
    need = sum(1 for r in rep.rows if r[2] == "needs you")
    todo = sum(1 for r in rep.rows if r[2] in ("fixed", "would fix"))
    cmds = start_commands(project, [(s, resolved[s["role"]]) for s in sessions if s["role"] in resolved])
    if cmds:
        print("\nStart commands for this machine (the skill runs them after the user's yes; <session id> is what start prints)")
        for c in cmds:
            print(c)
    print("\n%d needs you, %d %s, %d ok" % (need, todo, "would fix" if a.check else "fixed", len(rep.rows) - need - todo))
    return 1 if need else 0


if __name__ == "__main__":
    sys.exit(main())
