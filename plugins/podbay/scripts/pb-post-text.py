#!/usr/bin/env python3
"""pb-post-text.py <command file> <out file>: what a GitLab posting command sends, for pb-guard.

Everything in the command is scanned unless it is known to be safe to leave out (errs toward blocking). Left out:
  - in a glab posting segment only: the path of a body file (< file, $(cat file), -F key=@file, --input,
    --description-file, -F file on glab mr|issue note), the value of -R/--repo and --file (a diff position), an output
    redirect path, and a glab api endpoint that names merge requests, issues or their notes and has no query string.
The value of a text flag (-m, --title, ...) is never left out. Comments and heredoc bodies are scanned, not parsed.

Prints one line per finding on stdout, in command order:
  CD<TAB><dir>      a cd segment; later paths are relative to it
  BODY<TAB><path>   a file whose content is posted or published (the guard scans it)
  BLOCK<TAB><why>   pipe, heredoc, group (a redirect on a { }, ( ) or loop around a post), redirect (a stdin redirect
                    that is not a plain "< file"), or picture (a picture or video file used as a text body)
  FALLBACK          no posting segment was found: the guard scans the whole command
Exit 0 on success; any other exit (also an unclosed quote) means the guard blocks.
"""
import re
import sys

POST = re.compile(r"(^|\s)glab\s([^;&|]*\s)?(issue|mr)\s+(create|note|update)(\s|$)")
NOTE = re.compile(r"(^|\s)glab\s([^;&|]*\s)?(issue|mr)\s+note(?!\s+list)(\s|$)")
API = re.compile(r"(^|\s)glab\s([^;&|]*\s)?api\s")
API_WRITE = re.compile(r"(-X|--method)[\s=]*(POST|PUT|PATCH)|-XPOST|-XPUT|-XPATCH|(^|\s)(-F|-f|--field|--raw-field|--form|--input)([\s=]|[^\s-])", re.I)
ENDPOINT = re.compile(r"^/?projects/[A-Za-z0-9_.%-]+/(merge_requests|issues)(/\d+)?(/(notes|discussions)(/[A-Za-z0-9]+)*)?$")
CAT = re.compile(r"\$\(cat\s+(?:\"[^\"]+\"|'[^']+'|[^\s)\"']+)\)")
MEDIA = re.compile(r"\.(png|PNG|jpg|jpeg|gif|webp|mp4|mov)$")
TEXT_FLAGS = {"-m", "--message", "-t", "--title", "-d", "--description", "-l", "--label"}
REDIR = re.compile(r"^(\d*|&)(>>?|<)$")                     # a redirect word; its path is the next word
JOINED = re.compile(r"^(\d*|&)(>>?|<)([^<>&(].*)$", re.S)   # a redirect with its path in the same word


def split_segments(t):
    """[(operator before, code, heredoc bodies)] and the comments. Operators count outside quotes and $( ) only."""
    segs, comments, cur, docs, waiting = [], [], [], [], []
    op, i, n, q, depth, start = "", 0, len(t), None, 0, True

    while i < n:
        c = t[i]
        if q in ("'", "$'"):
            if q == "$'" and c == "\\" and i + 1 < n:
                cur.append(t[i:i + 2]); i += 2; continue
            cur.append(c); q = None if c == "'" else q; i += 1; continue
        if c == "\\" and i + 1 < n:
            if t[i + 1] != "\n": cur.append(t[i:i + 2]); start = False
            i += 2; continue
        if q is None and c == "$" and t[i + 1:i + 2] == "'":
            q = "$'"; cur.append("$'"); i += 2; start = False; continue
        if q is None and c == "'": q = "'"; cur.append(c); i += 1; start = False; continue
        if c == '"': q = None if q == '"' else '"'; cur.append(c); i += 1; start = False; continue
        if c == "$" and t[i + 1:i + 2] == "(": depth += 1; cur.append("$("); i += 2; start = True; continue
        if depth and c == "(": depth += 1
        elif depth and c == ")": depth -= 1; cur.append(c); i += 1; start = False; continue
        if q is None and depth == 0:
            if c == "#" and start:
                end = t.find("\n", i)
                end = n if end < 0 else end
                comments.append(t[i:end]); i = end; continue
            if t[i:i + 3] == "<<<":
                cur.append("<<<"); i += 3; start = True; continue
            if t[i:i + 2] == "<<":
                m = re.compile(r"<<-?[ \t]*(\\?)(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\2").match(t, i)
                if m:
                    waiting.append(m.group(3)); cur.append(m.group(0)); i = m.end(); start = False; continue
            if c == "\n" and waiting:
                i += 1
                while waiting and i < n:
                    end = t.find("\n", i)
                    end = n if end < 0 else end
                    docs.append(t[i:end])
                    if t[i:end].lstrip("\t") == waiting[0]: waiting.pop(0)
                    i = end + 1
                segs.append((op, "".join(cur), "\n".join(docs)))
                op, cur, docs, waiting, start = "\n", [], [], [], True
                continue
            two, o = t[i:i + 2], None
            if two in ("&&", "||", "|&"): o = two
            elif c in ";|\n": o = c
            elif c == "&" and t[i + 1:i + 2] != ">" and (i == 0 or t[i - 1] not in "<>"): o = c
            if o:
                if "".join(cur).strip() or op not in ("|", "|&"):   # a newline after a pipe keeps the pipe
                    segs.append((op, "".join(cur), "")); op = o
                cur, start = [], True; i += len(o); continue
        start = c in " \t\n("
        cur.append(c); i += 1
    if q: sys.exit(3)
    segs.append((op, "".join(cur), "\n".join(docs)))
    return segs, comments


def words(s):
    """[(start, end, raw word)], quotes and $( ) kept inside a word."""
    out, i, n = [], 0, len(s)
    while i < n:
        while i < n and s[i] in " \t\n": i += 1
        if i >= n: break
        st, q, depth = i, None, 0
        while i < n:
            c = s[i]
            if q in ("'", "$'"):
                if q == "$'" and c == "\\": i += 2; continue
                q = None if c == "'" else q; i += 1; continue
            if c == "\\" and i + 1 < n: i += 2; continue
            if q is None and s[i:i + 2] == "$'": q = "$'"; i += 2; continue
            if q is None and c == "'": q = "'"
            elif c == '"': q = None if q == '"' else '"'
            elif c == "$" and s[i + 1:i + 2] == "(": depth += 1; i += 2; continue
            elif c == "(" and depth: depth += 1
            elif c == ")" and depth: depth -= 1
            elif c in " \t\n" and q is None and depth == 0: break
            i += 1
        out.append((st, i, s[st:i]))
    return out


def unq(w):
    """The word without its quotes and backslash escapes."""
    return re.sub(r"\\(.)|[\"']", lambda m: m.group(1) or "", w)


def unquoted(w):
    """The characters of a word that are outside quotes, $( ) and escapes."""
    bare = re.sub(r"\\.|'[^']*'|\"(\\.|[^\"\\])*\"", "", w)
    return re.sub(r"\$\([^)]*\)", "", bare)


def drop_cat(t, found):
    """t without its executed $(cat <path>) parts; their paths are appended to found."""
    out, i, n, q = [], 0, len(t), None
    while i < n:
        c = t[i]
        if q == "'":
            if c == "'": q = None
        elif c == "\\" and i + 1 < n:
            out.append(t[i:i + 2]); i += 2; continue
        elif c == "'" and q is None: q = "'"
        elif c == '"': q = None if q == '"' else '"'
        elif c == "$":
            m = CAT.match(t, i)
            if m:
                found.append(unq(m.group(0)[5:-1].strip())); i = m.end(); continue
        out.append(c); i += 1
    return "".join(out)


def read_post(code):
    """(code without safe spans, [(path, is a text body)], block reasons) of one posting segment."""
    is_api, is_note = bool(API.search(code)), bool(NOTE.search(code))
    drop, bodies, blocks, names = [], [], [], []
    nxt, prev = None, ""
    for a, b, w in words(code):
        u = unq(w)
        before, prev = prev, u
        bare = unquoted(w)
        if nxt:
            if "<" in bare: blocks.append("redirect")
            if nxt in ("path", "body"): drop.append((a, b))
            if nxt == "body": bodies.append((u, True))
            if nxt == "attach":
                bodies.append((u, False))
                names.append(u.rsplit("/", 1)[-1])           # the file name is published, its folder is not
                drop.append((a, b))
            nxt = None; continue
        field = re.match(r"^(?:--field=|--form=|-F=?)?([A-Za-z0-9_.\[\]-]+)=@(.+)$", u)
        if field and (before in ("-F", "--field", "--form") or u.startswith(("-F", "--field=", "--form="))):
            drop.append((a, b))
            bodies.append((field.group(2), field.group(1) in ("body", "description"))); continue
        if u in TEXT_FLAGS or (is_api and u in ("-f", "--raw-field")):
            nxt = "keep"; continue
        if u in ("-R", "--repo", "--file"):
            nxt = "path"; continue
        if u in ("--description-file", "--input") or (u == "-F" and is_note):
            nxt = "body"; continue
        eq = re.match(r"^(--description-file|--input)=(.+)$", u) or (is_note and re.match(r"^(-F)=?([^=\s]+)$", u))
        if eq:
            drop.append((a, b)); bodies.append((eq.group(2), True)); continue
        if u == "--attach":
            nxt = "attach"; continue
        if u.startswith("--attach="):
            drop.append((a, b)); bodies.append((u[9:], False)); names.append(u.rsplit("/", 1)[-1]); continue
        if "<<<" in bare or "<<" in bare:
            blocks.append("heredoc"); continue
        if REDIR.match(w):
            nxt = "body" if w.endswith("<") else "path"; continue
        if re.match(r"-R[^\s=<>]+$", w):
            drop.append((a, b)); continue
        joined = JOINED.match(w)
        if joined and "<" in unquoted(joined.group(3)):
            blocks.append("redirect"); continue
        if joined:
            drop.append((a, b))
            if joined.group(2) == "<": bodies.append((unq(joined.group(3)), True))
            continue
        if "<" in bare:
            blocks.append("redirect"); continue
        if is_api and ENDPOINT.match(u):
            drop.append((a, b))
    for a, b in reversed(drop):
        code = code[:a] + code[b:]
    return " ".join([code] + names), bodies, blocks


def main():
    with open(sys.argv[1], encoding="utf-8", errors="surrogateescape") as f:
        text = f.read()
    segs, comments = split_segments(text)
    out, found, posting_found = list(comments), [], False
    piped_group, post_in_group = False, False
    for op, code, docs in segs:
        head = code.strip()
        s = head.lstrip("({ \t")
        if re.match(r"([({]|(while|for|until|if)\s)", head):
            post_in_group = False
            if op in ("|", "|&"): piped_group = True
        if re.match(r"([})]|done\b|fi\b|esac\b)", head):
            piped_group = False
            if post_in_group and "<" in unquoted(head): found.append("BLOCK\tgroup")
        if re.match(r"exec\s", s) and "<" in unquoted(s):
            found.append("BLOCK\tredirect")
        cd = re.match(r"cd\s+(\"[^\"]+\"|'[^']+'|[^\s)]+)", s)
        if cd:
            found.append("CD\t" + unq(cd.group(1)))
        posting = bool(POST.search(s)) or (bool(API.search(s)) and bool(API_WRITE.search(s)))
        if posting:
            posting_found, post_in_group = True, True
            if op in ("|", "|&") or piped_group: found.append("BLOCK\tpipe")
            kept, bodies, blocks = read_post(code)
            cats = []
            kept = drop_cat(kept, cats)
            found.extend("BLOCK\t" + why for why in blocks)
            for path, is_text in bodies + [(p, True) for p in cats]:
                if is_text and MEDIA.search(path): found.append("BLOCK\tpicture")
                found.append("BODY\t" + path)
            # Text is left out only when glab is the command that runs; "echo glab ..." keeps everything.
            out.append(kept if re.match(r"([A-Za-z_]\w*=\S*\s+)*glab\s", s) else code)
        else:
            out.append(code)    # never skipped: a segment that posts nothing can still write the body file
        out.append(docs)
    if not posting_found:
        found.append("FALLBACK")
    with open(sys.argv[2], "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write("\n".join(x for x in out if x.strip()) + "\n")
    print("\n".join(found))


if __name__ == "__main__":
    main()
