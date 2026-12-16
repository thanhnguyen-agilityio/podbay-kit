#!/usr/bin/env python3
"""Explain why a command that runs pb-upload.sh is not the one quiet form, and print the exact command to run.

Called by pb-guard.sh only after it has refused the command; it decides nothing. Input in the environment:
UC (the command), UPS (this plugin's pb-upload.sh), CWD (the session's folder), and HOME.
Prints one line: the failed conditions, a copy or re-save step when the picture needs one, and the exact command.
"""
import os
import re
import shlex
import subprocess

PLAIN = re.compile(r"^[A-Za-z0-9._/-]+$")
PROJ = re.compile(r"^([0-9]+|[A-Za-z0-9_][A-Za-z0-9._-]*(/[A-Za-z0-9_][A-Za-z0-9._-]*)+)$")
PICS = (".png", ".jpg", ".jpeg", ".gif")


def same_script(path, ups):
    if not path.startswith("/") or os.path.basename(path) != "pb-upload.sh":
        return False
    if os.path.realpath(path) == os.path.realpath(ups):
        return not os.path.islink(path)
    if os.path.islink(path) or not os.path.isfile(path):
        return False
    d = os.path.realpath(os.path.dirname(path))
    here = os.path.realpath(os.path.dirname(ups))
    if os.path.basename(d) != "scripts" or not re.match(r"^[0-9]+(\.[0-9]+)+$", os.path.basename(os.path.dirname(d))):
        return False
    if os.path.dirname(os.path.dirname(d)) != os.path.dirname(os.path.dirname(here)):
        return False
    try:
        return open(path, "rb").read() == open(ups, "rb").read()
    except OSError:
        return False


def main():
    uc = os.environ.get("UC", "").strip()
    ups = os.environ["UPS"]
    cwd = os.environ.get("CWD") or "."
    home = os.environ.get("HOME", "")
    why, steps = [], []
    words = None
    try:
        lex = shlex.shlex(uc, posix=True, punctuation_chars=";&|<>")
        lex.whitespace_split = True
        lex.commenters = ""
        words = list(lex)
    except ValueError:
        why.append("the quotes do not pair up")
    pic, proj = None, None
    if words is not None:
        idx = [i for i, w in enumerate(words) if w.endswith("pb-upload.sh")]
        if not idx:
            why.append("the script runs inside another command (sh -c, eval or a wrapper); run it as its own command")
            inner = [w for w in words if "pb-upload.sh" in w]
            if inner:
                try:
                    sub = shlex.split(inner[0])
                    j = [i for i, w in enumerate(sub) if w.endswith("pb-upload.sh")]
                    if j:
                        words, idx = sub, j
                except ValueError:
                    pass
        if idx and words[0] in ("cp", "mv", "rm", "ln", "chmod", "chown", "touch", "sed", "perl", "install", "truncate", "dd", "tee", "cat", "head", "tail", "ls", "grep", "rg", "less", "file", "diff", "cmp", "wc", "shasum"):
            why.append("it is not an upload: a command that names the script may only read it plainly (cat, head, tail, wc or shasum with plain options and paths); change the script's text with the Edit tool in the kit repo, never in the plugin cache")
            idx = []
        if idx:
            i = idx[0]
            pre, rest = words[:i], words[i + 1:]
            if not pre:
                why.append("it runs the script directly; start with bash")
            elif pre != ["bash"] and "inside another command" not in " ".join(why):
                why.append("it starts with %s; start with bash and the script path" % " ".join(pre))
            sp = words[i]
            if sp.startswith("~/"):
                sp = os.path.join(home, sp[2:])
            if not same_script(sp, ups):
                why.append("the script path is not this plugin's pb-upload.sh (%s)" % words[i])
            if any(q in uc for q in "\"'"):
                why.append("it has quotes; the form has none, so a name with a space or quote is copied to a plain name first")
            args = []
            for k, w in enumerate(rest):
                if w.startswith("#"):
                    why.append("it has a comment after the file")
                    break
                if w in (">", ">>", "<", "&", "2>", "&>") or w.startswith((">", "<")) or (w.isdigit() and k + 1 < len(rest) and rest[k + 1].startswith(">")):
                    why.append("it has a redirect or & after the file")
                    break
                args.append(w)
            if args and args[0].startswith("-"):
                why.append("the first word after the script starts with -")
                args = args[1:]
            if args and any(c in args[0] for c in "*?["):
                why.append("the picture name has a glob; give one literal file")
            if len(args) > 2:
                why.append("more than one file; one file per command")
            pic = args[0] if args else None
            if len(args) > 1:
                if PROJ.match(args[1]):
                    proj = args[1]
                else:
                    why.append("the project %s is not a number or group/name" % args[1])
            if not args:
                why.append("no picture is given")
    top = ""
    try:
        top = subprocess.run(["git", "-C", cwd, "rev-parse", "--show-toplevel"], capture_output=True, text=True, timeout=10).stdout.strip()
        top = os.path.realpath(top) if top else ""
    except (OSError, subprocess.SubprocessError):
        top = ""
    dest = None
    if pic:
        src = pic if os.path.isabs(pic) else os.path.join(cwd, pic)
        if not os.path.isfile(src) and top and not os.path.isabs(pic) and os.path.isfile(os.path.join(top, pic)):
            src = os.path.join(top, pic)
            pic = src
            why.append("the session is not in the checkout root, so a relative picture path is read from %s" % cwd)
        check = ""
        try:
            r = subprocess.run(["bash", ups, "--check", pic], cwd=cwd, capture_output=True, text=True, timeout=20)
            check = "" if r.returncode == 0 else (r.stderr.strip().splitlines() or ["the picture check failed"])[-1].replace("pb-upload: ", "")
        except (OSError, subprocess.SubprocessError):
            check = "the picture check could not run"
        if check:
            why.append("the picture check failed: %s" % check)
        plain_ok = not check and PLAIN.match(pic) and "/../" not in "/%s/" % pic and "/./" not in "/%s/" % pic
        if plain_ok:
            dest = pic
        elif os.path.isfile(src) and top and not check and os.path.realpath(src).startswith(top + "/.podbay/") and PLAIN.match(os.path.realpath(src)):
            dest = os.path.realpath(src)
        elif os.path.isfile(src) and top:
            name = os.path.basename(src)
            stem, ext = os.path.splitext(name)
            ext = ext.lower() if ext.lower() in PICS else ".png"
            stem = re.sub(r"[^A-Za-z0-9._-]+", "-", stem).strip("-.") or "picture"
            shots = os.path.join(top, ".podbay", "shots")
            dest = os.path.join(shots, stem + ext)
            if not PLAIN.match(dest):
                dest = os.path.join(".podbay", "shots", stem + ext)
            if "not a picture" in check:
                fmt = "jpeg" if ext in (".jpg", ".jpeg") else ext[1:]
                steps.append("re-save it as a plain picture: mkdir -p %s, then sips -s format %s %s --out %s" % (shlex.quote(shots), fmt, shlex.quote(os.path.realpath(src)), dest))
            else:
                steps.append("copy it to a plain name in this checkout: mkdir -p %s, then cp %s %s" % (shlex.quote(shots), shlex.quote(os.path.realpath(src)), dest))
    if any(w.startswith("it is not an upload") for w in why):
        print("pb-upload.sh: " + "; ".join(why) + ".")
        return
    cmd = "bash %s %s" % (ups, dest or "<picture in .podbay/shots/ with a plain name>")
    if proj:
        cmd += " " + proj
    out = "pb-upload.sh did not run quietly: " + ("; ".join(why) or "the command is not the one quiet form") + ". "
    if steps:
        out += "First " + "; ".join(steps) + " (as their own commands). "
    out += "Run exactly this, alone: " + cmd + " (single spaces, no quotes, no cd, nothing after it)."
    print(out)


if __name__ == "__main__":
    main()
