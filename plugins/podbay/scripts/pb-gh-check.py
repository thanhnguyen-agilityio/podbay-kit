#!/usr/bin/env python3
"""pb-gh-check.py <command file> <out file> <cwd>: the GitHub (gh) and git push rules of pb-guard.

The command is read like a shell reads it (quotes, $( ), here-documents, simple variables), so only a gh or git that
RUNS is judged, never the same words inside a text, a path or a comment. It looks through env, command, exec, time,
timeout, nice, nohup, sudo, xargs, find -exec, bash -c, eval, a shell fed by echo or a here-document, and gh and git
aliases. The rules hold for every GitHub repository, so -R, GH_REPO and GH_HOST change nothing.

gh is allow-listed: a gh command that is not known here is blocked. Lines on stdout:
  BLOCK<TAB><why>   never allowed for a session, with the allowed route
  ASK<TAB><why>     a person decides in the permission prompt
  BODY<TAB><path>   a file whose content is posted; the guard scans it
  POST              text is posted: the guard scans the command and the out file (all posted text, without quotes)
Exit 0 on success. Any other exit means the guard blocks a command that names gh or git push.

Not seen: a script file, a program that calls the GitHub API itself (curl, python, node), a copy or link of gh under
another name, a GitHub action, a variable or alias file set outside the command.
"""
import json
import os
import re
import signal
import subprocess
import sys

NO_PUSH = (os.environ.get("PB_NO_PUSH") or "main master develop").split()
SHELLS = {"bash", "sh", "zsh", "dash", "ksh", "fish"}
KEYWORDS = {"then", "do", "else", "elif", "if", "while", "until", "!", "{", "}", "time", "coproc", "noglob",
            "nocorrect", "builtin", "-", "nohup", "setsid", "always"}
WRAPPERS = {"env", "command", "exec", "nice", "ionice", "timeout", "gtimeout", "sudo", "doas", "caffeinate", "stdbuf",
            "arch"}
# Commands whose arguments are only text or paths: a "gh" among them does not run.
DATA = {"echo", "printf", "print", "grep", "egrep", "fgrep", "rg", "ag", "ack", "cat", "bat", "less", "more", "head",
        "tail", "ls", "which", "type", "whereis", "whence", "where", "man", "file", "stat", "wc", "sed", "jq", "yq",
        "cut", "sort", "uniq", "tr", "diff", "cmp", "cp", "mv", "rm", "mkdir", "touch", "ln", "test", "[", "[[", "tee",
        "open", "basename", "dirname", "pgrep", "pkill", "read", "true", "false", "return", "for", "case", "select",
        "glab", "curl", "brew", "cargo", "export", "local", "declare", "typeset", "readonly", "alias", "hash", "tree"}
LAUNCH = {"tmux", "ssh", "screen", "script", "watch", "su", "parallel", "entr", "hyperfine", "expect", "xargs",
          "npx", "npm", "pnpm", "yarn", "bunx"}
INTERP = re.compile(r"^(python[\d.]*|perl|ruby|node|deno|bun|php|osascript|awk|gawk|swift)$")
RUNS_GIT = re.compile(r"((system|popen|run|call|check_output|check_call|exec\w*|spawn\w*)\s*[(\"']|shell\s+script|qx)"
                      r"[\s(\[{\"'`,/]*(?:[\w./-]*/)?git[\s\"',]", re.I)
RUNS_GH = re.compile(r"(system|popen|run|call|check_output|check_call|exec\w*|spawn\w*|shell\s+script|qx|`)"
                     r"[\s(\[{\"'`,/]*(?:[\w./-]*/)?gh[\s\"',]", re.I)

GH_GROUP = {"ls": "list", "new": "create"}
READ = {
    "pr": "list view diff status checks checkout", "issue": "list view status", "release": "list view download",
    "gist": "list view clone", "workflow": "list view", "run": "list view watch download",
    "repo": "list view clone set-default", "cache": "list", "secret": "list", "variable": "list get",
    "ssh-key": "list", "gpg-key": "list", "label": "list", "alias": "list", "config": "list get",
    "extension": "list search browse", "ruleset": "list view check", "org": "list",
    "project": "list view field-list item-list", "search": "*", "status": "*", "browse": "*", "completion": "*",
    "help": "*", "version": "*", "licenses": "*", "attestation": "verify download", "codespace": "list view",
    "actions": "*", "environment": "*", "exit-codes": "*", "formatting": "*", "reference": "*", "mintty": "*",
}
READ = {k: set(v.split()) for k, v in READ.items()}
ASK = {
    "release": "create edit upload delete delete-asset", "gist": "create edit delete rename", "workflow": "run",
    "run": "rerun cancel",
}
ASK = {k: set(v.split()) for k, v in ASK.items()}
TEXT = {"pr": {"create", "edit", "comment", "review", "close", "reopen"},
        "issue": {"create", "edit", "comment", "close", "reopen"}}
GROUPS = set(READ) | {"api", "auth", "co"}
# Short flags that take a value, per command ("" = none known); R is always one.
SHORT = {
    "pr create": "abBFHlmprtT", "pr edit": "bBFmt", "pr comment": "bF", "pr review": "bF", "pr close": "c",
    "pr reopen": "c", "issue create": "abFlmptT", "issue edit": "bFmt", "issue comment": "bF", "issue close": "cr",
    "issue reopen": "c", "release create": "nFt", "release edit": "nFt", "gist create": "df", "gist edit": "adfr",
    "workflow run": "fFr", "api": "XfFHqtp",
}
LONG = set("""assignee base body body-file head label milestone project reviewer recover template title repo add-assignee
add-label add-project add-reviewer remove-assignee remove-label remove-project remove-reviewer comment reason notes
notes-file notes-start-tag target discussion-category desc filename ref field raw-field method header input jq preview
cache hostname tag add remove attach json duplicate-of type parent""".split())
BOOL_LONG = {"pr review": {"comment"}}     # --comment is a switch there, a text elsewhere
LONG_OF = {"b": "body", "F": "body-file", "t": "title", "c": "comment", "l": "label", "R": "repo", "n": "notes"}
API_LONG = {"X": "method", "f": "raw-field", "F": "field", "H": "header", "q": "jq", "t": "template", "p": "preview"}

REPO = r"(?:repos/[^/]+/[^/]+|repositories/\d+)"
API_TEXT = [        # (method, path): the only gh api writes a session may do, each with scanned text
    ("POST", r"/issues"), ("PATCH", r"/issues/\d+"), ("POST", r"/issues/\d+/comments"),
    ("PATCH", r"/issues/comments/\d+"), ("POST", r"/pulls"), ("PATCH", r"/pulls/\d+"),
    ("POST", r"/pulls/\d+/comments"), ("POST", r"/pulls/\d+/comments/\d+/replies"),
    ("PATCH", r"/pulls/comments/\d+"), ("POST", r"/pulls/\d+/reviews"),
    ("POST", r"/pulls/\d+/reviews/\d+/events"), ("PUT", r"/pulls/\d+/reviews/\d+"),
]
FILE_ROUTE = "Write the text to a file in the working tree or the session scratchpad and pass it with --body-file <file>."
HAND = "Leave it to the person and report the pull request's or issue's URL."


class Unreadable(Exception):
    pass


class Word:
    """A shell word as parts: (kind, text, quoted), kind lit, var or sub."""
    def __init__(self):
        self.parts, self.cats, self.start = [], [], False

    def lit(self, s, quoted=False):
        self.start = True
        self.parts.append(("lit", s, quoted))


class Val:
    """A word after expansion. dyn: a part is not known. exp: it had an expansion at all. q: every unknown part was
    quoted. cats: files read by $(cat <file>)."""
    def __init__(self, val, dyn=False, exp=False, q=True, cats=(), badsub=False, glob=False):
        self.val, self.dyn, self.exp, self.q = val, dyn, exp, q
        self.cats, self.badsub, self.glob = list(cats), badsub, glob

    def cut(self, s):
        return Val(s, self.dyn, self.exp, self.q, self.cats, self.badsub)


class Cmd:
    def __init__(self, op, depth):
        self.op, self.depth, self.words, self.docs, self.here, self.raw = op, depth, [], [], [], ""
        self.outs = []      # the target words of redirects other than <
        self.path = ()      # the subshells ( ) and $( ) it stands in; a folder change ends with its subshell
        self.sub = False
        self.next_op = ""


class Parser:
    shells = 0

    def __init__(self, text, depth=0, sub=False, path=()):
        self.t, self.cmds, self.depth, self.waiting, self.issub = text, [], depth, [], sub
        self.path = path
        self.enter()
        self.base = len(self.path)

    def enter(self):
        Parser.shells += 1
        self.path += (Parser.shells,)

    def child(self, text): return Parser(text, self.depth + 1, True, self.path)

    def parse(self):
        end = self.run(0, None)
        if end < len(self.t): self.run(end, None)
        return self.cmds

    def heredocs(self, i):
        t, n = self.t, len(self.t)
        while self.waiting:
            cmd, delim, quoted = self.waiting.pop(0)
            lines = []
            while i < n:
                end = t.find("\n", i)
                end = n if end < 0 else end
                line, i = t[i:end], end + 1
                if line.lstrip("\t") == delim: break
                lines.append(line)
            body = "\n".join(lines)
            cmd.docs.append(body)
            if not quoted: self.inner(body)
        return min(i, n)

    def inner(self, body):
        """The $( ) and backtick parts of a here-document body run."""
        i = 0
        while i < len(body):
            if body[i] == "\\": i += 2; continue
            if body.startswith("$(", i) or body[i] == "`":
                p = self.child(body)
                i = p.expansion(i, Word(), True)
                self.cmds.extend(p.cmds)
                continue
            i += 1

    def expansion(self, i, w, quoted):
        """Reads a $... or `...` at i into w; returns the index after it."""
        t, n = self.t, len(self.t)
        w.start = True
        if t[i] == "`":
            j, buf = i + 1, []
            while j < n and t[j] != "`":
                if t[j] == "\\" and j + 1 < n: j += 1 if t[j + 1] in "`\\$" else 0
                buf.append(t[j]); j += 1
            if j >= n: raise Unreadable("backtick")
            self.sub("".join(buf), w, quoted)
            return j + 1
        if t.startswith("$((", i):
            end = t.find("))", i)
            if end > 0:
                self_code = t[i + 3:end]
                if "$(" in self_code or "`" in self_code: self.inner(self_code)
                w.parts.append(("var", "", quoted))
                return end + 2
        if t.startswith("$(", i):
            p = self.child(t)
            end = p.run(i + 2, ")")
            code = t[i + 2:end]
            self.cmds.extend(p.cmds)
            self.note_sub(p.cmds, code, w, quoted)
            return end + 1
        if t.startswith("${", i):
            d, j = 1, i + 2
            while j < n and d:
                d += (t[j] == "{") - (t[j] == "}"); j += 1
            if d: raise Unreadable("${")
            name = t[i + 2:j - 1]
            if "$(" in name or "`" in name: self.inner(name)
            w.parts.append(("var", name, quoted))
            return j
        m = re.compile(r"\$(?:[=~^]+(?=[A-Za-z_]))?([A-Za-z_]\w*|[0-9@*#?!$-])").match(t, i)
        if m:
            w.parts.append(("var", m.group(1), quoted))
            return m.end()
        w.lit("$", quoted)
        return i + 1

    def sub(self, code, w, quoted):
        p = self.child(code)
        p.parse()
        self.cmds.extend(p.cmds)
        self.note_sub(p.cmds, code, w, quoted)

    def note_sub(self, cmds, code, w, quoted):
        cat = None
        if len(cmds) == 1 and len(cmds[0].words) == 2 and re.match(r"\s*cat\s", code) and not cmds[0].docs \
                and not re.search(r"[<>*?\[]", code):
            f = cmds[0].words[1]
            if all(p[0] == "lit" for p in f.parts): cat = "".join(p[1] for p in f.parts)
        w.parts.append(("sub", "cat" if cat else code.strip(), quoted))
        if cat: w.cats.append(cat)

    def run(self, i, closer):
        """Reads commands until the closing parenthesis (closer) or the end; returns its index."""
        t, n = self.t, len(self.t)
        state = {"cmd": Cmd("", self.depth), "w": Word(), "redir": None, "begin": i}
        state["cmd"].sub, state["cmd"].path = self.issub, self.path

        def end_word():
            w, cmd = state["w"], state["cmd"]
            if w.start or w.parts:
                r, state["redir"] = state["redir"], None
                if r == "<<<": cmd.here.append(w)
                elif r is None: cmd.words.append(w)
                elif r == "<<":
                    self.waiting.append((cmd, "".join(p[1] for p in w.parts), any(p[2] for p in w.parts)))
                elif r != "<": cmd.outs.append(w)
            state["w"] = Word()

        def end_cmd(op, at):
            end_word()
            c = state["cmd"]
            c.raw, c.next_op = t[state["begin"]:at], op
            if c.words or c.docs or c.here or op != "\n" or c.op != "|":
                self.cmds.append(c)
                state["cmd"] = Cmd(op, self.depth)
                state["cmd"].sub = self.issub
            if op == "(": self.enter()
            elif op == ")" and len(self.path) > self.base: self.path = self.path[:-1]
            state["cmd"].path = self.path
            state["begin"] = at + max(1, len(op))

        while i < n:
            c, w = t[i], state["w"]
            if c == "\\":
                if i + 1 < n and t[i + 1] != "\n": w.lit(t[i + 1], True)
                i += 2; continue
            if c == "'":
                j = t.find("'", i + 1)
                if j < 0: raise Unreadable("quote")
                w.lit(t[i + 1:j], True); i = j + 1; continue
            if t.startswith("$'", i):
                j = i + 2
                while j < n and t[j] != "'": j += 2 if t[j] == "\\" else 1
                if j >= n: raise Unreadable("quote")
                w.lit(ansi(t[i + 2:j]), True); i = j + 1; continue
            if c == '"' or t.startswith('$"', i):
                i += 1 if c == '"' else 2
                w.start = True
                while i < n and t[i] != '"':
                    if t[i] == "\\" and i + 1 < n:
                        if t[i + 1] in '$`"\\': w.lit(t[i + 1], True)
                        elif t[i + 1] != "\n": w.lit(t[i:i + 2], True)
                        i += 2; continue
                    if t[i] in "$`": i = self.expansion(i, w, True); continue
                    m = re.compile(r'[^"\\$`]+').match(t, i)
                    w.lit(m.group(0), True); i = m.end()
                if i >= n: raise Unreadable("quote")
                i += 1; continue
            if c in "$`": i = self.expansion(i, w, False); continue
            if c in " \t\r": end_word(); i += 1; continue
            if c == "#" and not w.start:
                j = t.find("\n", i)
                i = n if j < 0 else j; continue
            if c == "\n":
                end_cmd("\n", i); i += 1
                if self.waiting: i = self.heredocs(i); state["begin"] = i
                continue
            if t[i:i + 2] in ("<(", ">("):
                p = self.child(t)
                j = p.run(i + 2, ")")
                self.cmds.extend(p.cmds)
                w.parts.append(("sub", "<(", False)); w.start = True
                i = j + 1; continue
            if c in "<>" or t.startswith("&>", i):
                text = "".join(p[1] for p in w.parts)
                if w.start and re.match(r"^\d+$|^\{\w+\}$", text): state["w"] = Word()
                else: end_word()
                m = re.compile(r"<<<|<<-?|&>>?|>>|>\||<>|>&|<&|<|>").match(t, i)
                state["redir"] = "<<" if m.group(0) in ("<<", "<<-") else m.group(0)
                i = m.end(); continue
            if c == ")" and closer == ")":
                end_cmd(")", i)
                return i
            m = re.compile(r"&&|\|\||\|&|;;&?|;&|[;|&()]").match(t, i)
            if m:
                op = "|" if m.group(0) == "|&" else m.group(0)
                end_cmd(op, i); state["begin"] = i = m.end(); continue
            m = re.compile(r"[^ \t\r\n\\'\"$`<>;|&()]+").match(t, i)
            w.lit(m.group(0)); i = m.end()
        if closer: raise Unreadable("parenthesis")
        end_cmd("\n", n)
        if self.waiting: self.heredocs(n)
        return n


def ansi(s):
    def one(m):
        e = m.group(1)
        if e[0] in "xuU": return chr(int(e[1:], 16))
        if e[0] in "01234567": return chr(int(e, 8) & 255)
        return {"n": "\n", "t": "\t", "r": "\r", "a": "\a", "b": "\b", "e": "\x1b", "E": "\x1b"}.get(e, e)
    return re.sub(r"\\(x[0-9a-fA-F]{1,2}|u[0-9a-fA-F]{1,4}|U[0-9a-fA-F]{1,6}|[0-7]{1,3}|.)", one, s, flags=re.S)


def base(v):
    return v.lstrip("=").rsplit("/", 1)[-1].lower()     # macOS file names ignore case; zsh expands =gh to its path


class Checker:
    def __init__(self, text, cwd):
        self.text, self.cwd, self.found, self.posted, self.vars = text, cwd, [], [], {}
        self.env_config, self.seen = False, 0
        # What earlier parts of this command changed: the branch per checkout, git aliases, tags, git settings, the folder.
        self.heads, self.aliases, self.newtags, self.cache = {}, {}, set(), {}
        self.gitconf = self.git_dir = self.viax = self.cdpath = False
        # others: (folder, chain) that may still be the current one, because a cd may not have run. A cd after && counts
        # as done while the && chain it stands in goes on (chains: their number per subshell).
        self.others, self.chains, self.unsure = [], {}, False
        self.writes, self.targets = False, []       # may a part of this command change a body file?

    def add(self, kind, msg=""):
        line = kind + ("\t" + " ".join(msg.split()) if msg else "")
        if line not in self.found: self.found.append(line)

    def block(self, msg): self.add("BLOCK", msg)

    # --- variables
    def learn(self, cmds):
        for c in cmds:
            names = ["".join(p[1] for p in w.parts if p[0] == "lit") for w in c.words]
            for k, w in enumerate(c.words):
                m = w.parts and w.parts[0][0] == "lit" and not w.parts[0][2] and re.match(r"([A-Za-z_]\w*)(\+?)=", w.parts[0][1])
                if not m: continue
                v = Word(); v.cats = w.cats
                rest = w.parts[0][1][m.end():]
                v.parts = ([("lit", rest, False)] if rest else []) + w.parts[1:]
                known = self.vars.get(m.group(1), v)
                same = known is not None and known.parts == v.parts
                self.vars[m.group(1)] = v if same and not m.group(2) else None
            if names and names[0] in ("for", "read", "select", "mapfile", "readarray", "printf", "getopts"):
                for x in names[1:]:
                    if re.match(r"^[A-Za-z_]\w*$", x) and x != "in": self.vars[x] = None

    def expand(self, w, seen=()):
        """The Vals of one Word (an unquoted variable with spaces gives several)."""
        cur, out = Val("", cats=w.cats), []
        braces = []
        for kind, s, quoted in w.parts:
            if kind == "lit":
                if not quoted and re.search(r"[*?\[]", s): cur.glob = True
                if not quoted and re.search(r"[{},]", s): braces.append(s)
                cur.val += s if quoted is False else s.replace("{", "\x01").replace(",", "\x02").replace("}", "\x03")
                continue
            if kind == "var" and s == "HOME" and "HOME" not in self.vars:
                cur.val += os.environ.get("HOME", ""); continue
            cur.exp = True
            z = kind == "var" and re.match(r"^((?:\([^()]*\)|[=~^])+)([A-Za-z_]\w*)$", s)     # zsh: ${=x}, ${(z)x}
            if z:
                s = z.group(2)
                if re.search(r"[=zsf0]", z.group(1)): quoted = False
            known = self.vars.get(s) if kind == "var" and s not in seen else None
            if known is not None:
                vals = self.expand(known, seen + (s,)) or [Val("")]
                joined = " ".join(v.val for v in vals)
                if any(v.dyn for v in vals):
                    cur.dyn = True
                    if not quoted: cur.q = False
                if any(v.badsub for v in vals): cur.badsub = True
                for v in vals: cur.cats += v.cats
                pieces = [joined] if quoted else joined.split()
                if not quoted and len(pieces) > 1:
                    cur.val += pieces[0]
                    out.append(cur)
                    for p in pieces[1:-1]: out.append(Val(p, exp=True))
                    cur = Val(pieces[-1], exp=True)
                else: cur.val += pieces[0] if pieces else ""
                continue
            cur.dyn = True
            if not quoted: cur.q = False
            if kind == "sub" and s != "cat": cur.badsub = True
            if kind == "sub":
                current = re.match(r"git\s+(-C\s+\S+\s+)?(branch\s+--show-current|rev-parse\s+--abbrev-ref\s+HEAD|symbolic-ref\s+(-q\s+)?--short\s+(-q\s+)?HEAD)$", s)
                cur.val += "HEAD" if current else "$(" + s + ")"
                if current and not cur.val.replace("HEAD", ""): cur.dyn = False
            else: cur.val += "${" + s + "}" if s else "$((0))"
        out.append(cur)
        res = []
        for v in out:
            if braces and "{" in v.val and "," in v.val: res.extend(v.cut(x) for x in brace(v.val))
            else: res.append(v)
        for v in res: v.val = v.val.replace("\x01", "{").replace("\x02", ",").replace("\x03", "}")
        return [v for v in res if v.val or w.start]

    # --- walking the command
    def shell(self): return self.cwd, list(self.others), self.git_dir, self.cdpath

    def back(self, s): self.cwd, self.others, self.git_dir, self.cdpath = s[0], list(s[1]), s[2], s[3]

    def alts(self): return [o for o, k in self.others if k is None or self.chains.get(k[0]) != k[1]]

    def code(self, text, depth, same=False):
        """same: the text runs in the current shell (eval), so its folder changes stay."""
        s, u = self.shell(), self.unsure
        self.walk(text, depth)
        self.unsure = u
        if depth and not same: self.back(s)

    def walk(self, text, depth):
        if depth > 8:
            self.block("This command is nested too deeply to read. Run the inner command directly.")
            return
        cmds = Parser(text, depth).parse()
        self.learn(cmds)
        fed = any(self.is_shell(c) and (c.op in ("|", "(") or len(c.path) > 1 and len(c.words) == 1 or re.search(r"<\(", c.raw) or c.sub and ">(" in text) for c in cmds)
        firsts = ["".join(p[1] for p in c.words[0].parts) for c in cmds if c.words]
        flow = any(x in FLOW or x.startswith("{") for x in firsts) or any(c.next_op == "&" for c in cmds)
        saved = []
        for c in cmds:
            while saved and saved[-1][0] != c.path[:len(saved[-1][0])]: self.back(saved.pop()[1])
            for k in range(len(saved[-1][0]) if saved else 1, len(c.path)): saved.append((c.path[:k + 1], self.shell()))
            if c.op != "&&": self.chains[c.path] = self.chains.get(c.path, 0) + 1
            self.unsure = flow or c.op in ("||", "|")
            before = self.shell() if c.next_op == "|" else None
            words = [v for w in c.words for v in self.expand(w)]
            self.handle(words, c, depth)
            self.redirects(c)
            if before: self.back(before)
            if fed:
                if words and base(words[0].val) in ("echo", "printf", "print"):
                    self.code("\n".join(ansi(v.val) for v in words[1:] if not v.val.startswith("-")), depth + 1)
                    self.code(" ".join(v.val for v in words[1:] if not v.val.startswith("-")), depth + 1)
                for d in c.docs + [v.val for w in c.here for v in self.expand(w)]: self.code(d, depth + 1)

    def is_shell(self, c):
        words = self.strip([v for w in c.words for v in self.expand(w)])
        return bool(words) and (base(words[0].val) in SHELLS or words[0].val in ("source", "."))

    def strip(self, ws):
        """Drops assignments, keywords and wrappers such as env, time, timeout and sudo from the front."""
        ws = list(ws)
        while ws:
            v = ws[0].val
            m = re.match(r"([A-Za-z_]\w*)\+?=", v)
            if m:
                self.assigned(m.group(1), v[m.end():])
                ws.pop(0); continue
            if v in KEYWORDS: ws.pop(0); continue
            b = base(v)
            if b not in WRAPPERS: return ws
            ws.pop(0)
            if b == "command" and ws and re.match(r"^-\w*[vV]", ws[0].val): return []
            while ws and (ws[0].val.startswith("-") or (b == "env" and re.match(r"\w+=", ws[0].val))):
                o = ws.pop(0).val
                if b == "env" and re.match(r"\w+=", o): self.assigned(*o.split("=", 1))
                if b == "env" and re.match(r"^(-\w*S|--split-string)", o):
                    text = re.sub(r"^(--split-string=?|-\w*?S)", "", o) + " " + " ".join(x.val for x in ws)
                    self.code(text, 1)
                if ws and ((b == "env" and o in ("-u", "-C", "-P", "--unset", "--chdir")) or (b in ("nice", "ionice") and o in ("-n", "-c"))
                           or (b in ("sudo", "doas") and re.match(r"^-[ugpChrtUD]$", o)) or (b == "exec" and o == "-a")
                           or (b.endswith("timeout") and o in ("-s", "-k")) or (b == "caffeinate" and o in ("-t", "-w"))
                           or (b == "stdbuf" and re.match(r"^-[ioe]$", o))):
                    ws.pop(0)
            if b.endswith("timeout") and ws: ws.pop(0)
        return ws

    def assigned(self, name, value):
        """A variable that changes where gh or git read their settings, or that holds a command they start."""
        if name in ("GH_CONFIG_DIR", "XDG_CONFIG_HOME", "HOME"): self.env_config = True
        if name in ("GIT_DIR", "GIT_COMMON_DIR"): self.git_dir = True
        if name in ("CDPATH", "cdpath"): self.cdpath = True
        if name.startswith("GIT_CONFIG"): self.gitconf = True
        if RUNS_VAR.search(name): self.starts(value)

    def starts(self, value):
        """The value of a setting that git or gh runs as a command (an editor, a pager)."""
        if re.search(r"\s", value): self.code(value.lstrip("!"), 1)

    def redirects(self, c):
        for w in c.outs:
            for v in self.expand(w):
                if re.match(r"^(\d+|-|/dev/(null|stdout|stderr|tty|fd/\d+))$", v.val): continue
                if v.dyn or v.glob or self.cwd is None: self.writes = True
                else: self.targets.append(real(self.cwd, v.val))

    def quiet(self, b, ws):
        """Does this command leave files as they are, so that a body file still has the text that is scanned?"""
        vals = [v.val for v in ws[1:]]
        if b in ("gh", "gh.exe"): return not {"download", "clone", "checkout", "co"} & set(vals)
        if b == "git": return next((x for x in vals if re.match(r"^[a-z]", x)), "") in QUIET_GIT
        if b in SHELLS or b in (".", "source"):
            if any(re.match(r"^-[a-zA-Z]*c", x) for x in vals): return True      # its code is walked on its own
            return bool(vals) and base(vals[0]) in SCANNERS
        return b in QUIET or b in SCANNERS

    def handle(self, words, c, depth, xargs=False):
        self.seen += 1
        for k in range(1, len(words)):
            if words[k].val == "always" and words[k - 1].val == "}": self.handle(words[k + 1:], c, depth, xargs)
        ws = self.strip(words)
        if not ws:
            self.plain(words, c); return
        head, b = ws[0], base(ws[0].val)
        if re.match(r"^git-[a-z]", b):
            ws = [Val("git"), Val(b[4:])] + ws[1:]; head, b = ws[0], "git"
        elif head.dyn and {"push", "send-pack"} & {v.val for v in ws[1:8]}: b = "git"
        if head.dyn:
            m = re.search(r"\$\{[^{}]*?[-+=](.*)\}", head.val, re.S)      # ${x:-gh pr merge 1}
            if m and re.search(r"\s", m.group(1)): self.code(m.group(1) + " " + " ".join(v.val for v in ws[1:]), depth + 1)
            m = re.match(r"\$\(\s*(?:echo|printf|print)\s+(.*)\)$", head.val, re.S)     # $(printf 'gh pr merge 1')
            if m: self.code(re.sub(r"[\"']", "", m.group(1)) + " " + " ".join(v.val for v in ws[1:]), depth + 1)
        if b == "[[" and "]]" in [v.val for v in ws]:                     # zsh: if [[ ... ]] command
            k = [v.val for v in ws].index("]]")
            if ws[k + 1:]: self.handle(ws[k + 1:], c, depth, xargs)
        self.viax = xargs
        if not self.quiet(b, ws): self.writes = True
        if b == "gh" or b == "gh.exe":
            self.gh(ws[1:], xargs); self.docs(c); return
        if b == "git":
            self.git(ws[1:], c, depth, words); self.plain(words, c); return
        if (head.dyn or head.glob) and len(ws) > 2 and self.known_gh(ws[1].val, ws[2].val):
            self.gh(ws[1:], xargs); self.docs(c); return
        self.plain(words, c)
        if b in ("cd", "chdir", "pushd", "popd"):
            self.cd(b, ws[1:], c, depth); return
        if b in ("export", "declare", "typeset", "local", "readonly"):
            for v in ws[1:]:
                m = re.match(r"([A-Za-z_]\w*)\+?=", v.val)
                if m: self.assigned(m.group(1), v.val[m.end():])
            return
        if b == "trap":
            args = [v for v in ws[1:] if v.val != "--"]
            if args: self.code(args[0].val, depth + 1)
            return
        if b in ("alias", "hash"):
            for v in ws[1:]:
                x = v.val.partition("=")[2] if b == "alias" else v.val
                m = b == "alias" and re.match(r"(\S*/)?gh\s+([a-z]+)\s+([a-z-]+)(\s|$)", x)
                if m and m.group(2) != "api": self.code(x, depth + 1); continue
                if base(x) in ("gh", "git") or b == "alias" and re.match(r"(\S*/)?(gh\s|git\s(.*\s)?push\b)", x):
                    self.block(f"{b} gives gh or git another name, so the guard cannot follow it. Use the plain command name."); return
                if b == "alias" and re.search(r"\s", x): self.code(x, depth + 1)
            return
        if b in (".", "source"):
            for d in c.docs: self.code(d, depth + 1)
            for w in c.here:
                for v in self.expand(w): self.code(v.val, depth + 1)
            return
        if b in SHELLS:
            rest = ws[1:]
            if any(re.match(r"^-[a-zA-Z]*c", v.val) for v in rest):
                args = [v for v in rest if not re.match(r"^[-+]", v.val)]
                for v in args: self.code(v.val, depth + 1)
                if len(args) > 1: self.later(args[1:], c, depth, xargs)
            else:
                for d in c.docs: self.code(d, depth + 1)
                for w in c.here:
                    for v in self.expand(w): self.code(v.val, depth + 1)
            return
        if b == "glab" and "mr" in [v.val for v in ws] and "checkout" in [v.val for v in ws]: self.set_head(self.cwd, None)
        if b == "eval":
            self.code(" ".join(v.val for v in ws[1:]), depth + 1, True); return
        if INTERP.match(b):
            for s in [v.val for v in ws[1:] if re.search(r"\s|\(", v.val)] + c.docs: self.program(s)
            return
        if b in LAUNCH:
            at = self.shell()
            if b in ("tmux", "screen", "ssh", "su"): self.cwd = None       # they start in a folder of their own
            for v in ws[1:]:
                if re.search(r"\s", v.val): self.code(v.val, depth + 1)
            self.later(ws[1:], c, depth, b in ("xargs", "parallel"))
            self.back(at); return
        if b not in DATA: self.later(ws[1:], c, depth, xargs)

    def later(self, ws, c, depth, xargs):
        """A gh, git, shell or eval further on in a command that may start other programs."""
        for k, v in enumerate(ws):
            b = base(v.val)
            if b in SHELLS or b in ("gh", "gh.exe", "git", "eval"):
                self.handle(ws[k:], c, depth + 1, xargs)
                return

    def program(self, s):
        at = self.shell()
        if re.search(r"chdir|cwd|\bcd\b", s): self.cwd = None       # the program may start git in another folder
        for m in RUNS_GIT.finditer(s):
            tail = re.split(r"[)\n;]", s[m.end() - 1:m.end() + 300])[0]
            self.viax = False
            self.git([Val(x) for x in re.sub(r"[\"'`,()\[\]{}]+", " ", re.split(r"cwd\s*[=:]", tail)[0]).split()], Cmd("", 1), 1, [])
        self.back(at)
        for m in RUNS_GH.finditer(s):
            tail = s[m.end() - 1:m.end() + 300]
            ws = [Val(x) for x in re.sub(r"[\"'`,()\[\]{};]+", " ", tail).split()]
            before, posted = len(self.found), len(self.posted)
            self.gh(ws, False)
            new, self.found = self.found[before:], self.found[:before]
            del self.posted[posted:]
            if new:
                self.block("A program in this command starts gh for something other than reading. Run gh directly, so "
                           "that its arguments and text can be checked. " + next((x[6:] for x in new if x.startswith("BLOCK")), ""))

    def plain(self, words, c):
        self.posted.append(("other", " ".join(v.val for v in words)))
        self.docs(c)

    def docs(self, c):
        for d in c.docs: self.posted.append(("other", d))

    def cd(self, b, args, c, depth):
        """Follows a folder change. cwd None: not known (a variable, cd -, popd, a folder that does not exist yet)."""
        old = self.cwd
        names = [v for v in args if not re.match(r"^-[A-Za-z-]+$", v.val)]
        if b == "popd" or len(names) > 1 or (b == "pushd" and not names): self.cwd = None
        elif not names: self.cwd = os.environ.get("HOME")
        else:
            v, p = names[0], os.path.expanduser(names[0].val)
            if v.dyn or v.glob or re.match(r"^[-+]\d*$", p) or not os.path.isabs(p) and (old is None or self.cdpath and not p.startswith(".")): self.cwd = None
            else:       # the shell takes .. from the path as it is written, except with -P
                p = os.path.join(old or "/", p)
                p = os.path.realpath(p) if any(re.match(r"^-[A-Za-z]*P", a.val) for a in args) else os.path.normpath(p)
                self.cwd = p if os.path.isdir(p) else None
        if self.unsure or not re.match(r"\s*(cd|chdir|pushd|popd)\b", c.raw): self.others.append((old, None))
        elif c.op == "&&": self.others.append((old, (c.path, self.chains.get(c.path))))
        elif self.cwd and names and os.path.isabs(os.path.expanduser(names[0].val)): self.others = []

    # --- gh
    def known_gh(self, group, sub):
        sub = GH_GROUP.get(sub, sub)
        if group == "api": return bool(re.match(r"^/?(repos|graphql|orgs|user)\b", sub))
        return any(sub in t.get(group, ()) for t in (READ, ASK, TEXT)) or (group, sub) in (("pr", "merge"), ("pr", "ready"))

    def flags(self, ws, key):
        """[(flag name, Val or None)], positionals. Short flags get their long name."""
        short, names, out, pos, i = SHORT.get(key, "") + "R", dict(LONG_OF), [], [], 0
        if key == "api": names = dict(API_LONG); short = SHORT["api"]
        if key.startswith("release"): names["F"] = "notes-file"
        if key == "workflow run": names = {"f": "raw-field", "F": "field", "r": "ref", "R": "repo"}
        while i < len(ws):
            w = ws[i]; v = w.val; i += 1
            if v == "--":
                pos += ws[i:]; break
            if v.startswith("--"):
                name, eq, val = v[2:].partition("=")
                if eq: out.append((name, w.cut(val)))
                elif name in LONG and name not in BOOL_LONG.get(key, ()) and i < len(ws): out.append((name, ws[i])); i += 1
                else: out.append((name, None))
            elif v.startswith("-") and len(v) > 1:
                k = 1
                while k < len(v):
                    ch = v[k]; k += 1
                    if ch in short:
                        rest = v[k:]
                        if rest: val = w.cut(rest[1:] if rest.startswith("=") else rest)
                        elif i < len(ws): val = ws[i]; i += 1
                        else: val = None
                        out.append((names.get(ch, ch), val)); break
                    if v[k:k + 1] == "=": out.append((ch, w.cut(v[k + 1:]))); break
                    out.append((ch, None))
            else: pos.append(w)
        return out, pos

    def gh(self, ws, xargs, depth=0):
        i, found = 0, []
        rest = list(ws)
        while i < len(rest) and len(found) < 2:      # the command and subcommand, with -R or other flags between them
            v = rest[i].val
            if v in ("-R", "--repo", "--hostname"): i += 2; continue
            if v.startswith("-") and not (rest[i].dyn and v.startswith("$")):
                if found and found[0].val == "api": break
                i += 1; continue
            found.append(rest.pop(i))
            if found[0].val == "api": break
        if not found:
            if xargs: self.block("xargs gives gh its command, so the guard cannot read it. Write the gh command out in full.")
            return
        if found[0].dyn or (len(found) > 1 and found[1].dyn and found[0].val not in ("search", "browse", "status", "co", "help")):
            self.block("The gh command or subcommand comes from a variable or a substitution, so the guard cannot read it. Write it out in full (gh pr view <n>).")
            return
        group = {"ext": "extension", "extensions": "extension", "cs": "codespace", "at": "attestation"}.get(found[0].val, found[0].val)
        if group == "api": self.api(rest, xargs); return
        sub = found[1].val if len(found) > 1 else ""
        sub = GH_GROUP.get(sub, sub)
        if [v.val for v in rest] in (["--help"], ["-h"]) and not xargs: return
        if group not in GROUPS:
            self.alias(group, ([found[1]] if len(found) > 1 else []) + rest, xargs, depth); return
        self.command(group, sub, rest, xargs)

    def alias(self, name, ws, xargs, depth):
        exp = None
        if not self.env_config and depth < 3 and re.match(r"^[\w.-]+$", name):
            try:
                r = subprocess.run(["gh", "alias", "list"], capture_output=True, text=True, timeout=5)
                for line in r.stdout.splitlines():
                    k, _, v = line.partition(":")
                    if k.strip() == name: exp = v.strip().strip("'\"") if v.strip()[:1] in "'\"" else v.strip()
            except (OSError, ValueError, subprocess.SubprocessError): exp = None
        if exp is None:
            self.block(f"gh {name} is not a gh command the guard knows (an extension, or an alias it cannot read). Use the plain gh command.")
            return
        args = [v.val for v in ws]
        for n, a in enumerate(args, 1): exp = exp.replace(f"${n}", a)
        if exp.startswith("!"):
            self.code(exp[1:] + " " + " ".join(args), 1); return
        out = [v for c in Parser(exp).parse() for w in c.words for v in self.expand(w)]
        self.gh(out + list(ws), xargs, depth + 1)

    def command(self, group, sub, ws, xargs):
        key = f"{group} {sub}"
        fl, pos = self.flags(ws, key)
        names = {n for n, _ in fl}
        if key == "pr checkout" or group == "co":self.set_head(self.cwd, None)
        if key == "pr merge":
            self.block("gh pr merge is never allowed for a session, also not with --auto, --admin or --disable-auto (Gate 2: a person merges). " + HAND); return
        if key == "pr ready":
            self.block("gh pr ready is never allowed for a session: a person marks a pull request ready for review. " + HAND); return
        if group == "auth":
            if sub == "status" and not names & {"t", "show-token"} and not any(v.dyn for v in ws): return
            self.block("gh auth: a session may only run gh auth status (without --show-token). The person signs in, switches accounts and handles tokens."); return
        if group == "co": return
        if "*" in READ.get(group, ()) or sub in READ.get(group, ()): return
        if key == "issue develop" and "list" in names and not names & {"name", "n", "base", "b", "checkout", "c"}: return
        if not sub: return       # prints the help of the group
        if sub in ASK.get(group, ()):
            if xargs: self.block(f"gh {key} may not take arguments from xargs: a person must see the full command."); return
            self.texts(key, ws, fl, pos)
            what = {"release": "changes a GitHub release (a release can also make a tag)", "gist": "changes a gist, which leaves the repository",
                    "workflow": "starts a GitHub workflow", "run": "restarts or stops a GitHub workflow run"}[group]
            self.add("ASK", f"gh {key} {what}."); return
        if sub in TEXT.get(group, ()):
            self.write(group, sub, key, ws, fl, pos, xargs); return
        if group == "label":
            self.block("A skill never creates, edits or deletes a label. The person manages labels."); return
        self.block(f"gh {key} is not allowed for a session: it changes the repository, its settings, or something the guard has no rule for. "
                   "Allowed: read commands (list, view, diff, checks), and issue and pull request text. Ask the person to do it.")

    def write(self, group, sub, key, ws, fl, pos, xargs):
        names = {n for n, _ in fl}
        get = lambda *k: [v for n, v in fl if n in k]
        if xargs:
            self.block(f"gh {key} may not take arguments from xargs: the text cannot be scanned. Write the command out in full."); return
        if key == "pr review":
            if names & {"approve", "a"}:
                self.block("An approving review (gh pr review --approve) is never allowed for a session (Gate 2: a person approves). Use --comment with --body-file <file>, or report to the person."); return
            if not names & {"comment", "c", "request-changes", "r"}:
                self.block("gh pr review needs --comment or --request-changes, with --body-file <file>."); return
        if sub == "create" and group == "pr":
            drafts = [v for n, v in fl if n in ("draft", "d")]
            if not drafts or any(v is not None and v.val.lower() not in ("true", "1", "t") for v in drafts):
                self.block("gh pr create needs --draft: a session opens only Draft pull requests. Add --draft, with --title <title> and --body-file <file>."); return
        if names & {"web", "w", "editor", "e", "recover"}:
            self.block(f"gh {key} with --web, --editor or --recover posts text the guard cannot read. " + FILE_ROUTE); return
        if key == "pr close" and names & {"delete-branch", "d"}:
            self.block("gh pr close --delete-branch deletes a branch. Close without it; a person deletes branches."); return
        has_body = bool(get("body", "body-file"))
        if sub == "create" and not (has_body and get("title")):
            self.block(f"gh {key} needs --title and --body-file <file> (or --body): without them the text comes from an editor, a prompt or the commits, and cannot be scanned."); return
        if (sub == "comment" or key == "pr review") and not has_body and "delete-last" not in names:
            self.block(f"gh {key} needs --body-file <file> (or --body): without it the text comes from an editor or a prompt and cannot be scanned."); return
        for v in get("label", "add-label", "remove-label"):
            if v and "human-reviewed" in [x.strip().strip('"').lower() for x in v.val.split(",")]:
                self.block("The label human-reviewed is set or removed only by a person."); return
        if "attach" in names: self.add("ASK", f"gh {key} --attach uploads a file.")
        self.texts(key, ws, fl, pos)

    def texts(self, key, ws, fl, pos):
        """Records the text a gh command posts, and refuses what cannot be read before it is sent."""
        for v in ws:
            if v.badsub or (v.dyn and not v.cats) or (v.exp and not v.cats):
                self.block(f"gh {key} may not use a shell variable, and a command substitution only as $(cat <one file>): the text cannot be scanned. " + FILE_ROUTE); return
        paths = set()
        for n, v in fl:
            if v is None: continue
            if n in ("body-file", "notes-file"):
                paths.add(id(v)); self.body(v.val, key)
            if n == "repo": paths.add(id(v))
        for v in ws:
            for f in v.cats: self.body(f, key)
        self.post([("--" + n if v is None else v.val) for n, v in fl if v is None or id(v) not in paths] + [v.val for v in pos])

    def post(self, texts):
        self.add("POST")
        self.posted.append(("gh", "\n".join(re.sub(r"\$\(cat\)", " ", x) for x in texts)))

    def body(self, path, key):
        if path in ("-", "") or re.match(r"^(/dev/|/proc/|\$\(<\()", path):
            self.block(f"gh {key} may not read its text from stdin (a pipe or a here-document): it cannot be scanned. " + FILE_ROUTE); return
        if re.search(r"[\t\n]", path):
            self.block("A body file name with a tab or a line break is not allowed."); return
        p = os.path.expanduser(path)
        if not os.path.isabs(p):
            if self.cwd is None or any(o != self.cwd for o in self.alts()):
                self.block("The folder of the body file is not known (cd with a variable). Give the full path of the file."); return
            p = os.path.join(self.cwd, p)
        self.add("BODY", p) if " " not in p else self.found.append("BODY\t" + p)

    # --- gh api
    def api(self, ws, xargs):
        fl, pos = self.flags(ws, "api")
        for v in ws:
            if v.dyn and (not v.q or v.val.startswith("$") and not any(x is v for _, x in fl)):
                self.block('gh api: put a word that has a variable or a substitution in double quotes, and start it with literal text (gh api "repos/$REPO/pulls"). An unquoted one can add options such as --method, so the guard cannot tell a read from a write.'); return
        methods = [v for n, v in fl if n == "method"]
        fields = [(n, v) for n, v in fl if n in ("raw-field", "field") and v is not None]
        inputs = [v for n, v in fl if n == "input" and v is not None]
        if any(v is None or v.dyn for v in methods):
            self.block("gh api: write the method out in full (--method GET). The guard cannot read it from a variable."); return
        if any(n == "header" and v is not None and re.search(r"method", v.val.partition(":")[0], re.I) for n, v in fl):
            self.block("gh api with a header that changes the method is not allowed."); return
        want = {v.val.strip().upper() for v in methods} or {"POST" if fields or inputs else "GET"}
        endpoint = pos[0].val if pos else ""
        path = clean(endpoint)
        if path == "graphql":
            for _, v in fields:
                if v.exp or v.cats:
                    self.block("gh api graphql: a field may not use a shell variable or a substitution (put the query in single quotes and give GraphQL variables literal values), so the guard can see that it only reads."); return
                if v.val.partition("=")[2].startswith("@"):
                    self.block("gh api graphql: give the query in the command (-f query='query { ... }'), not from a file, so the guard can see that it only reads."); return
                if re.search(r"mutation", v.val, re.I):
                    self.block("gh api graphql with a mutation is never allowed for a session (merge, auto-merge, approve, ready for review, refs and settings are all mutations). Use gh issue or gh pr for text; a person does the rest."); return
            if inputs: self.block("gh api graphql: give the query in the command (-f query='query { ... }'), not with --input, so the guard can see that it only reads.")
            return
        if want <= {"GET", "HEAD"}:
            if xargs: self.block("gh api may not take arguments from xargs: they can turn a read into a write. Write the command out in full.")
            return
        if xargs or len(want) > 1 or (pos and pos[0].exp):
            self.block("A gh api write needs one literal method and a literal endpoint."); return
        method = want.pop()
        if re.search(r"(^|/)uploads\.", endpoint) or re.search(r"/releases(/|$)|^gists|/dispatches$|/(rerun|rerun-failed-jobs|cancel)$", "/" + path if not path.startswith("gists") else path):
            if inputs and any(v.val == "-" for v in inputs):
                self.block("gh api --input - reads from stdin, which cannot be scanned. Give a file."); return
            self.texts("api", ws, [], [Val(v.val) for _, v in fields])
            self.add("ASK", "gh api writes to a release, a gist, a workflow or an upload address."); return
        kind = next((p for m, p in API_TEXT if m == method and re.fullmatch(REPO + p, path)), None)
        if kind is None:
            self.block(f"gh api {method} to this endpoint is not allowed for a session: merges, approvals, refs, branch protection, rulesets, collaborators, secrets, labels and settings are for a person. "
                       "Allowed: GET, and the text of issues, comments and Draft pull requests (easier with gh issue and gh pr)."); return
        keys = [(v.val.partition("=")[0].strip(), v.val.partition("=")[2], n) for n, v in fields]
        if any(re.match(r"labels?\b", k) for k, _, _ in keys):
            self.block("gh api may not set labels: GitHub would create a missing one. Use gh issue edit <n> --add-label <label>, which accepts only labels that exist."); return
        strict = kind in (r"/pulls", r"/pulls/\d+/reviews", r"/pulls/\d+/reviews/\d+/events")
        if strict and inputs:
            self.block("gh api with --input is not allowed for a new pull request or a review: the guard must see draft or event. Use gh pr create --draft or gh pr review --comment, with --body-file <file>."); return
        if kind == r"/pulls" and ([(x.lower(), n) for k, x, n in keys if k == "draft"] != [("true", "field")]):
            self.block("A new pull request must be a Draft: use gh pr create --draft --title <title> --body-file <file> (or -F draft=true)."); return
        if "review" in kind and any(k.startswith("event") and x not in ("COMMENT", "REQUEST_CHANGES") for k, x, _ in keys):
            self.block("An approving review is never allowed for a session (Gate 2: a person approves). The event may be COMMENT or REQUEST_CHANGES."); return
        for v in inputs: self.body(v.val, "api --input")
        for k, x, n in keys:
            if n == "field" and x.startswith("@"): self.body(x[1:], "api")
        skip = {id(v) for v in inputs}
        for v in ws:
            if v.exp and (v.badsub or not v.cats) and id(v) not in skip:
                self.block("A gh api write may not use a shell variable, and a command substitution only as $(cat <one file>): the text cannot be scanned. Use -F body=@<file>."); return
            for f in v.cats: self.body(f, "api")
        self.post([k + "=" + ("" if n == "field" and x.startswith("@") else x) for k, x, n in keys])

    # --- git push
    def git_out(self, d, *args):
        k = (d,) + args
        if k not in self.cache:
            try: self.cache[k] = subprocess.run(["git", "-C", d, *args], capture_output=True, text=True, timeout=5).stdout.strip()
            except (OSError, ValueError, subprocess.SubprocessError): self.cache[k] = ""
        return self.cache[k]

    # --- git commands that change what a later push in the same command sends
    def top(self, d): return d and (self.git_out(d, "rev-parse", "--show-toplevel") or d)

    def head(self, d):
        """The branch after the earlier parts of this command. None: not known."""
        t = self.top(d)
        if t in self.heads: return self.heads[t]
        return self.git_out(d, "symbolic-ref", "--short", "-q", "HEAD") if d else None

    def set_head(self, d, name):
        t = self.top(d)
        if self.unsure and self.head(d) in NO_PUSH and name not in NO_PUSH: return      # the change may not have run
        if d and name and name == self.git_out(d, "symbolic-ref", "--short", "-q", "HEAD"): self.heads.pop(t, None)
        else: self.heads[t] = name

    def checkout(self, d, args):
        pos, new, track, i = [], None, False, 0
        while i < len(args):
            v = args[i]; i += 1
            m = re.match(r"^(?:-[a-zA-Z]*?[bBcC]|--orphan|--create|--force-create)=?(.*)$", v.val)
            if m:
                if m.group(1): new = v.cut(m.group(1))
                elif i < len(args): new = args[i]; i += 1
                continue
            if v.val == "--":
                if i < len(args) and not new: return        # files, not a branch
                continue
            if v.val in ("-d", "--detach"): return
            if v.val.startswith("-t") or v.val.startswith("--track"): track = True; continue
            if v.val.startswith("-") and v.val != "-": continue
            pos.append(v)
        if new: self.set_head(d, None if new.dyn else new.val); return
        if len(pos) != 1: return
        x = pos[0].val
        if pos[0].dyn or x == "-" or "@{" in x: self.set_head(d, None); return
        if track: x = x.partition("/")[2] or x
        if x in NO_PUSH or d is None or self.git_out(d, "show-ref", "--verify", "refs/heads/" + x) \
                or self.git_out(d, "for-each-ref", "refs/remotes/*/" + x): self.set_head(d, x)

    def config(self, args, depth):
        pos, i = [], 0
        while i < len(args):
            v = args[i].val; i += 1
            if re.match(r"^(--get|--list|-l$|--unset|--remove|--rename|--edit|-e$)", v): return
            if v in ("-f", "--file", "--type", "--blob", "--comment", "--value"): i += 1; continue
            if not v.startswith("-"): pos.append(v)
        if pos[:1] == ["set"]: pos.pop(0)
        if len(pos) < 2 or "." not in pos[0]: return
        k, v = pos[0].lower(), pos[1]
        if k.startswith("alias."):
            self.aliases[k[6:]] = v
            if v.startswith("!"): self.code(v[1:], depth + 1)
            elif re.search(r"\s", v): self.git([Val(x) for x in v.split()], Cmd("", 1), depth + 1, [])
        elif RUNS_KEY.search(k): self.starts(v)
        elif re.match(r"(push|remote|include|includeif)\.|branch\..*\.(remote|merge|pushremote)$", k): self.gitconf = True

    def git(self, ws, c, depth, words, hops=0):
        d, conf, i, gdir = self.cwd, [], 0, self.git_dir
        steps = []                  # the -C folders
        fromvar = []                # keys of --config-env: their values are in variables
        while i < len(ws) and ws[i].val.startswith("-"):
            v = ws[i].val
            if v == "-C" and i + 1 < len(ws):
                p = ws[i + 1]
                steps.append(p)
                d = None if p.dyn or (d is None and not os.path.isabs(p.val)) else os.path.join(d or "/", os.path.expanduser(p.val))
                i += 2
            elif v == "-c" and i + 1 < len(ws): conf.append(ws[i + 1].val); i += 2
            elif v == "--config-env" and i + 1 < len(ws): fromvar.append(ws[i + 1].val); i += 2
            elif v.startswith("--config-env="): fromvar.append(v[13:]); i += 1
            elif v in ("--git-dir", "--work-tree", "--namespace"): gdir = gdir or v == "--git-dir"; i += 2
            else: gdir = gdir or v.startswith("--git-dir="); i += 1
        if gdir: d = None
        dirs = [d]                  # every folder where this command may run
        for o in [] if gdir else self.alts():
            for p in steps:
                x = os.path.expanduser(p.val)
                o = None if p.dyn or (o is None and not os.path.isabs(x)) else os.path.join(o or "/", x)
            if o not in dirs: dirs.append(o)
        for k in fromvar:
            if not re.match(r"user\.\w+=", k, re.I):       # a list of what is safe: many settings start a program
                self.block("git --config-env takes this setting from a variable, and it can change what a push sends or start a program, so the guard cannot read it. "
                           "Leave it out, and push one named branch (git push -u origin <branch>)."); return
        for k in conf:
            if RUNS_KEY.search(k.partition("=")[0]): self.starts(k.partition("=")[2])
            m = re.match(r"alias\.[^=]+=(.*)$", k, re.S | re.I)
            if m and m.group(1).startswith("!"): self.code(m.group(1)[1:], depth + 1)
            elif m and re.search(r"push", m.group(1)): self.block("A git alias made in the command hides a push. Write git push out in full.")
        if i >= len(ws): return
        sub, args = ws[i].val, ws[i + 1:]
        if sub == "subtree" and args and args[0].val == "push" and (args[-1].dyn or args[-1].val.rsplit(":")[-1].rsplit("/")[-1] in NO_PUSH):
            self.block("git subtree push to a protected branch is never allowed (Gate 2: a person merges). Push a work branch."); return
        if ws[i].dyn and (re.search(r"push", sub) or any(v.dyn or re.split(r"[:/]", v.val)[-1] in NO_PUSH for v in args)):
            self.block("The git command comes from a substitution, so the guard cannot read the push. Write it out: git push -u origin <branch>."); return
        if sub == "rebase":         # git rebase <upstream> <branch> changes to <branch>
            names, skip = [], False
            for v in args:
                if skip: skip = False
                elif v.val in ("--onto", "-s", "-X", "-x", "--exec", "--strategy", "--strategy-option", "-C"): skip = True
                elif not v.val.startswith("-"): names.append(v)
            if len(names) > 1 or names and any(v.val == "--root" for v in args):
                self.set_head(d, None if names[-1].dyn else names[-1].val)
        elif sub == "stash" and len(args) > 1 and args[0].val == "branch": self.set_head(d, None if args[1].dyn else args[1].val)
        if sub in ("rebase", "bisect", "submodule", "for-each-repo", "filter-branch"):
            s = self.shell()
            if sub in ("submodule", "for-each-repo"): self.cwd = None       # its commands run in other folders
            for v in args:
                if re.search(r"\s", v.val): self.code(re.sub(r"^--exec=", "", v.val), depth + 1)
            self.later(args, c, depth, False)
            self.back(s); return
        if sub == "send-pack":
            self.block("git send-pack pushes past the push rules. Use git push -u origin <branch>."); return
        named = [v.val for v in args if not v.val.startswith("-")]
        if sub in ("checkout", "switch"): self.checkout(d, args)
        elif sub == "branch" and named and any(re.match(r"^(-[a-zA-Z]*[mM]|--move)", v.val) for v in args):
            if len(named) == 1 or named[0] == self.head(d): self.set_head(d, named[-1])
        elif sub == "symbolic-ref" and named[:1] == ["HEAD"] and len(named) > 1:
            self.set_head(d, re.sub(r"^refs/heads/", "", named[1]))
        elif sub == "config": self.config(args, depth)
        elif sub == "remote" and any("mirror" in v.val for v in args): self.gitconf = True
        elif sub in ("tag", "update-ref"):
            self.newtags |= {re.sub(r"^refs/tags/", "", x) for x in named if sub == "tag" or x.startswith("refs/tags/")}
        if sub != "push":
            if hops < 3 and re.match(r"^[a-zA-Z][\w-]*$", sub) and sub not in GIT_KNOWN:
                exp = self.aliases.get(sub.lower()) or (self.git_out(d, "config", "--get", "alias." + sub) if d else "")
                if exp.startswith("!"): self.code(exp[1:] + " " + " ".join(v.val for v in args), depth + 1)
                elif exp:       # the alias runs in the same folder: give it the same -C
                    at = [v for p in steps for v in (Val("-C"), p)] + ([Val("--git-dir"), Val("?")] if gdir else [])
                    self.git(at + [Val(x) for x in exp.split()] + args, c, depth + 1, words, hops + 1)
                elif self.gitconf: self.block(f"This command changes git settings, and git {sub} may be an alias from them, so the guard cannot read it. Use the plain git command.")
            return
        self.push(args, d, dirs, conf, c, depth + hops)

    def push(self, args, d, dirs, conf, c, depth):
        """d: the folder of the push. dirs: every folder it may start in (None: not known)."""
        route = "Push one named branch (git push -u origin <branch>)."
        notag = "A session never pushes a tag (--tags, --follow-tags, refs/tags/..., tag <name>): the person who makes the release tags it. " + route
        if self.viax: self.block("xargs gives git push its branch, so the guard cannot read it. " + route); return
        if self.gitconf:
            self.block("This command changes git settings that decide what a push sends, and then pushes. Run the push in its own command: git push -u origin <branch>."); return
        pos, i, nofollow, delete = [], 0, False, False
        while i < len(args):
            v = args[i].val; i += 1
            o = v.split("=")[0]
            if v == "--": pos += args[i:]; break
            if o in ("-o", "--push-option", "--repo", "--receive-pack", "--exec"):
                if "=" not in v: i += 1
                continue
            if re.match(r"^--no-", v): nofollow = nofollow or v == "--no-follow-tags"; continue
            if re.match(r"^--(ta|fol)[a-z-]*$", o): self.block(notag); return
            if re.match(r"^--(forc|force-.*|m[a-z]*|al+|br[a-z]*|pru[a-z]*)$", o) or o == "--force" or re.match(r"^-[a-zA-Z]*f", v):
                self.block("git push with --force, --force-with-lease, --all, --branches, --mirror or --prune is never allowed. " + route); return
            if v.startswith("--"): delete = delete or v.startswith("--d") and o != "--dry-run"; continue
            if v.startswith("-"): delete = delete or "d" in v; continue
            pos.append(args[i - 1])
        for k in conf:
            if re.match(r"(push\.|remote\..*\.(push|mirror)|include)", k, re.I):
                self.block("git push with -c push.*, remote.*.push or remote.*.mirror changes what is pushed. " + route); return
        refs = pos[1:]
        if not refs and any(v.dyn and (not v.q or "@" in v.val) for v in pos):
            self.block("git push takes its words from a variable, so the guard cannot read the branch. " + route); return
        remote = pos[0].val if pos else "origin"
        if d:
            if not nofollow and self.git_out(d, "config", "--type=bool", "--get", "push.followTags") == "true":
                self.block("This checkout has push.followTags on, so a push also sends tags. Add --no-follow-tags to the command."); return
            if self.git_out(d, "config", "--type=bool", "--get", f"remote.{remote}.mirror") == "true":
                self.block("The remote is set up as a mirror, so a push sends every branch and tag. A person changes that setting first."); return
            if not refs and (self.git_out(d, "config", "--get-all", f"remote.{remote}.push") or self.git_out(d, "config", "--get", "push.default") == "matching"):
                self.block("This checkout's settings make a plain git push send other branches too. Name the branch: git push -u origin <branch>."); return
            if not refs and self.git_out(d, "config", "--get", "push.default") in ("upstream", "tracking"):
                cur = self.head(d)
                goal = self.git_out(d, "config", "--get", f"branch.{cur}.merge").replace("refs/heads/", "", 1)
                if goal and goal != cur and (goal in NO_PUSH or "*" in NO_PUSH):
                    self.block(f"This branch is set to push to {goal} (push.default is upstream). Name the branch: git push -u origin HEAD."); return
        dests, current = [], not refs
        for k, r in enumerate(refs):
            v = r.val
            if v.startswith("+"): self.block("git push with a +refspec is a force push and never allowed. " + route); return
            if r.dyn: self.block("git push: the guard cannot read the branch name from this variable or substitution, so it may be main, develop or a tag. Write the branch name out, or use HEAD."); return
            src, colon, dst = v.partition(":")
            dst = dst if colon else src
            if v == "tag" or re.match(r"^(refs/)?tags/", src) or re.match(r"^(refs/)?tags/", dst): self.block(notag); return
            if src in self.newtags and not (d and self.git_out(d, "show-ref", "--verify", "refs/heads/" + src)): self.block(notag); return
            if "*" in v or v == ":": self.block("git push with a wildcard or matching refspec can push main, develop or tags and is never allowed. " + route); return
            if d and not colon and v not in ("HEAD", "@") or delete:
                name = v.rsplit("heads/", 1)[-1]
                branch = d and self.git_out(d, "show-ref", "--verify", "refs/heads/" + name)
                tag = d and self.git_out(d, "show-ref", "--verify", "refs/tags/" + name)
                if not branch and (tag or re.match(r"^v?\d+\.\d+", name)): self.block(notag); return
            if dst in ("HEAD", "@"): current = True
            dests.append(re.sub(r"^(refs/)?heads/", "", dst))
        # A plain "git push" to main may have the PB_KIT_REPO exception: pb-guard.sh gets a KIT line per folder and
        # decides. A form its older rule cannot read (inside bash -c or $( ), another path to git, a variable, a line
        # break) has no exception.
        raw = re.sub(r"\d*[<>]&\d|&>>?", " ", c.raw).replace("${HOME}", "~").replace("$HOME", "~")
        plain = depth == 0 and not c.sub and re.search(r"(^|\s)git\s+(.*\s)?push(\s|$)", raw) and not re.search(r"[\n\\$;&|`{]", raw)
        for at in dirs:
            go = [x for x in dests if x not in ("HEAD", "@")]
            if current:
                head = self.head(at)
                if not head:
                    self.block("git push of the current branch, but the guard cannot tell the folder or the branch here. Name the branch: git push -u origin <branch>, or run the push in its own command."); return
                if self.top(at) in self.heads and (head in NO_PUSH or "*" in NO_PUSH):
                    self.block(f"This command changes to {head} and then pushes the current branch, and git push to {head} is never allowed (Gate 2: a person merges). Push your own branch by name. "
                               f"Where {head} may be pushed (the PB_KIT_REPO notes repository), run git push origin HEAD:{head} in its own command."); return
                go.append(head)
            for x in go:
                if x not in NO_PUSH and "*" not in NO_PUSH: continue
                if at is None:
                    self.block(f"git push to {x}, and the guard cannot tell the folder here, so it is refused (Gate 2: a person merges). Where main may be pushed (the PB_KIT_REPO notes repository): git -C <full path> push origin HEAD:main."); return
                folder = os.path.realpath(at)
                if plain and x in ("main", "master") and not re.search(r"[\t\n]", folder):
                    self.found.append(f"KIT\t{folder}\t{x}"); continue
                self.block(f"git push to {x} is never allowed (Gate 2: a person merges). Where main may be pushed (the PB_KIT_REPO notes repository), only the plain command passes: git push origin HEAD:main, "
                           "not inside bash -c or a substitution, and without variables."); return


GIT_KNOWN = set("""add am apply archive bisect blame branch bundle cat-file checkout cherry cherry-pick clean clone commit config
count-objects describe diff difftool fetch format-patch fsck gc grep hash-object help init log ls-files ls-remote ls-tree
merge merge-base mergetool mv name-rev notes pull range-diff read-tree reflog remote repack reset restore rev-list rev-parse
revert rm shortlog show show-ref sparse-checkout stash status switch symbolic-ref tag update-index update-ref version
worktree write-tree""".split())


# A command with one of these at the start of a part: a cd in it may not run, or run later.
FLOW = {"if", "elif", "else", "then", "for", "while", "until", "do", "case", "select", "repeat", "function", "{", "foreach"}
# Variables and git settings that hold a command which git or gh starts.
RUNS_VAR = re.compile(r"(EDITOR|PAGER|BROWSER|ASKPASS|SSH_COMMAND|GIT_SSH|PROMPT_COMMAND|EXTERNAL_DIFF)$")
RUNS_KEY = re.compile(r"^(pager|interactive|filter)\.|(editor|pager|browser|sshcommand|fsmonitor|askpass|textconv|helper|external|cmd|command|driver)$", re.I)
# Commands that change no file: only these may stand in one command with gh and a body file.
SCANNERS = {"publish-check.sh", "private-ref-check.sh"}
QUIET_GIT = set("add commit push status log diff show rev-parse branch fetch config remote ls-files symbolic-ref tag".split())
QUIET = set("""cd chdir pushd popd mkdir echo printf print cat head tail ls wc grep egrep fgrep rg jq cut tr test [ [[ true false : sleep date
export local declare typeset readonly set shopt unset return exit wait pwd basename dirname shasum md5 stat file diff cmp which
type for case select in esac done fi break continue eval trap alias hash less more""".split())


def real(cwd, p): return os.path.realpath(os.path.join(cwd, os.path.expanduser(p))).lower()


def brace(s):
    """The words of a brace list. A list of more than 256 words is not read."""
    todo, out = [s], []
    while todo:
        x = todo.pop(0)
        m = re.search(r"\{([^{}]*,[^{}]*)\}", x)
        if m: todo += [x[:m.start()] + y + x[m.end():] for y in m.group(1).split(",")]
        else: out.append(x)
        if len(todo) + len(out) > 256: raise Unreadable("brace list")
    return out


def clean(e):
    """The API path without host, query, empty, dot and percent-encoded parts."""
    e = re.split(r"[?#]", re.sub(r"^https?://[^/]+/", "", e.strip(), flags=re.I))[0]
    for _ in range(3): e = re.sub(r"%([0-9A-Fa-f]{2})", lambda m: chr(int(m.group(1), 16)), e)
    out = []
    for p in e.split("/"):
        if p in ("", "."): continue
        if p == "..": out = out[:-1]; continue
        out.append(p)
    p = "/".join(out).lower()
    return re.sub(r"^api/(v3/)?", "", p)


def json_strings(path):
    """The strings of a JSON file with its escapes read, so that the text scans see them."""
    try:
        with open(path, encoding="utf-8") as f: todo, out = [json.load(f)], []
    except (OSError, ValueError, RecursionError): return []
    while todo:
        x = todo.pop()
        if isinstance(x, dict): todo += [*x.keys(), *x.values()]
        elif isinstance(x, list): todo += x
        elif isinstance(x, str): out.append(x)
    return out


def too_long(*_): raise Unreadable("time")


def main():
    with open(sys.argv[1], encoding="utf-8", errors="surrogateescape") as f: text = f.read()
    c = Checker(text, sys.argv[3] or None)
    signal.signal(signal.SIGALRM, too_long)
    signal.setitimer(signal.ITIMER_REAL, 30)
    try: c.code(text, 0)
    except Exception as e:      # also a fault in this reader: a command that names gh or a push must not pass unread
        names = r"(^|[^\w.-])(gh\s+[a-z]|git\s.*push)" if isinstance(e, (Unreadable, RecursionError)) else r"\bgh\b|push"
        if not re.search(names, re.sub(r"[\\'\"]", "", text)): return
        c.found = []
        c.block("The guard cannot read this command (an unclosed quote or bracket, or a very long list?), and it names gh or git push. Write long text to a file and run the gh or git command on its own.")
    finally: signal.setitimer(signal.ITIMER_REAL, 0)
    bodies = [x[5:] for x in c.found if x.startswith("BODY\t")]
    if bodies and (c.writes or any(real("/", x) in c.targets for x in bodies)):
        c.block("This command may change the body file before gh reads it, so its text cannot be scanned. Write the file in a command of its own, "
                "then run gh (only cd, git add, commit and push, and reading commands may stand beside it).")
    for x in bodies: c.posted.append(("json", "\n".join(json_strings(x))))
    if "POST" in c.found:
        with open(sys.argv[2], "w", encoding="utf-8", errors="surrogateescape") as f:
            f.write("\n".join(t for _, t in c.posted if t.strip()) + "\n")
    print("\n".join(c.found))


if __name__ == "__main__":
    main()
