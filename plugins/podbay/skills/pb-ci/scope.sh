#!/usr/bin/env bash

pkg_name() { awk '/^\[/{p=($0=="[package]")} p&&/^name *= *"/{sub(/^name *= *"/,""); sub(/".*$/,""); print; exit}' "$1" 2>/dev/null; }

merge_base() {
  local c
  c="$(git -C "$1" rev-parse -q --verify "$2^{commit}" 2>/dev/null)" || return 0
  git -C "$1" merge-base HEAD "$c" 2>/dev/null || true
}

release_tag() { git -C "$1" describe --tags --abbrev=0 --match 'v[0-9]*' HEAD 2>/dev/null || true; }

changed_files() { git -C "$1" diff --name-only --no-renames "$2" HEAD --; }

mesh_needed() {
  local f p
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    while IFS= read -r p || [ -n "$p" ]; do
      case "$p" in ''|'#'*) continue ;; esac
      case "$f" in $p) return 0 ;; esac
    done < "$1"
  done
  return 1
}

changed_rs() { git -C "$1" diff --name-only --no-renames --diff-filter=AM "$2" HEAD -- 'crates/*.rs'; }

hunk_lines() {
  awk '/^@@ /{ s=$3; sub(/^\+/,"",s); n=split(s,a,","); st=a[1]+0; c=(n<2)?1:a[2]+0
    if (c==0) { print st; print st+1 } else for (i=st; i<st+c; i++) print i }'
}

tests_in() {
  awk 'NR==FNR { hit[$1]=1; next }
    !infn && /#\[([A-Za-z_]+::)*test[](]/ { if (!as) as=FNR }
    !infn && as && /(^|[ \t\]])fn[ \t]+[A-Za-z0-9_]+/ {
      match($0, /fn[ \t]+[A-Za-z0-9_]+/); name=substr($0, RSTART, RLENGTH); sub(/^fn[ \t]+/, "", name)
      match($0, /^[ \t]*/); ind=substr($0, 1, RLENGTH)
      h=0; for (k=as; k<=FNR; k++) if (hit[k]) h=1
      as=0; infn=1
      o=gsub(/\{/, "{"); c=gsub(/\}/, "}")
      if (o>0 && o==c) { if (h) print name; infn=0 }
      next
    }
    infn { if (hit[FNR]) h=1; t=$0; sub(/[ \t]+$/, "", t); if (t==ind "}") { if (h) print name; infn=0 } }' - "$1"
}

changed_tests() {
  local src="$1" base="$2" f d p n kind
  changed_rs "$src" "$base" | while IFS= read -r f; do
    d="${f#crates/}"; d="${d%%/*}"; p="$(pkg_name "$src/crates/$d/Cargo.toml")"
    [ -n "$p" ] || continue
    case "$f" in
      crates/"$d"/tests/*/*) continue ;;
      crates/"$d"/tests/*.rs) n="${f##*/}"; kind="itest $p ${n%.rs}" ;;
      crates/"$d"/src/*) kind="unit $p" ;;
      *) continue ;;
    esac
    git -C "$src" diff -U0 --no-color --no-renames "$base" HEAD -- "$f" | hunk_lines | tests_in "$src/$f" | sed "s|^|$kind |"
  done | sort -u
}

test_from() {
  awk -v m='^[ \t]*(pub(\\([a-z]+\\))?[ \t]+)?mod[ \t]' 'p && NF && $0 !~ /^[ \t]*(#\[|\/\/\/)/ { if ($0 ~ m) { print p; exit } p=0 } /#\[cfg\(test\)\]/ { if ($0 ~ /mod[ \t]/) { print FNR; exit } p=FNR }'
}

test_tail() {
  awk -v m='^[ \t]*(#\[cfg\(test\)\][ \t]*)?(pub(\\([a-z]+\\))?[ \t]+)?mod[ \t]+[A-Za-z0-9_]+[ \t]*\\{' '
    function code(t) { sub(/\/\/.*/, "", t); return t ~ /[^ \t]/ }
    !inmod && /#\[cfg\(test\)\]/ { tail=0; if ($0 ~ m) { cand=FNR; inmod=1; d=0; o=0 } else { p=FNR; next } }
    !inmod && p && NF && $0 !~ /^[ \t]*(#\[|\/\/\/)/ { if ($0 ~ m) { cand=p; inmod=1; d=0; o=0 } else p=0 }
    inmod { t=$0; gsub(/"([^"\\]|\\.)*"/, "", t); n=split(t, ch, ""); for (i=1; i<=n; i++) { if (ch[i]=="{") { d++; o=1 } else if (ch[i]=="}") d-- }
      if (o && d==0) { inmod=0; tail=cand; p=0 }; next }
    tail && code($0) { tail=0 }
    END { if (tail) print tail }'
}

poll_lines() {
  awk '{
    t=$0; gsub(/"([^"\\]|\\.)*"/, "\"\"", t); sub(/\/\/.*/, "", t)
    if (t ~ /(^|[^A-Za-z0-9_])(while|loop)([^A-Za-z0-9_]|$)/) pending=1
    in_poll=(pd>0)
    for (i=1; i<=length(t); i++) {
      c=substr(t, i, 1)
      if (c=="{") { sp++; kind[sp]=pending; if (pending) pd++; pending=0; if (pd>0) in_poll=1 }
      else if (c=="}" && sp>0) { if (kind[sp]) pd--; sp-- }
    }
    if (in_poll) print FNR
  }'
}

mesh_change() {
  local src="$1" base="$2" paths="$3" f hit=0 from ofrom
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    printf '%s\n' "$f" | mesh_needed "$paths" || continue
    hit=1
    case "$f" in */tests/*|*/tests.rs) echo run; return ;; *.rs) ;; *) echo run; return ;; esac
    [ -f "$src/$f" ] || { echo run; return; }
    from="$(test_tail < "$src/$f")"; ofrom="$(git -C "$src" show "$base:$f" 2>/dev/null | test_tail)"
    if git -C "$src" diff -U0 --no-color --no-renames "$base" HEAD -- "$f" | awk -v n="${from:-999999999}" -v o="${ofrom:-999999999}" '
      /^@@ / { split(substr($2, 2), a, ","); split(substr($3, 2), b, ","); oc=(2 in a)?a[2]+0:1; nc=(2 in b)?b[2]+0:1
        if ((oc>0 && a[1]+0<o) || (nc>0 && b[1]+0<n)) bad=1 }
      END { exit !bad }'; then echo run; return; fi
  done
  [ "$hit" = 1 ] && echo tests-only || echo none
}

added_waits() {
  local src="$1" base="$2" f from
  changed_rs "$src" "$base" | while IFS= read -r f; do
    case "$f" in
      */tests/*|*/tests.rs) from=1 ;;
      *) from="$(test_from < "$src/$f")"; [ -n "$from" ] || continue ;;
    esac
    git -C "$src" diff -U0 --no-color --no-renames "$base" HEAD -- "$f" | awk -v f="$f" -v from="$from" '
      function flag(l, k, t) { sub(/^[ \t]+/, "", t); if (k != "frame-loop" && (l in poll)) k="polling"; printf "%s:%d: %s: %s\n", f, l, k, t }
      NR==FNR { poll[$1]=1; next }
      /^\+\+\+ / { next }
      /^@@ / { s=$3; sub(/^\+/,"",s); split(s,a,","); ln=a[1]+0; pl=0; next }
      /^\+/ {
        t=substr($0, 2)
        if (pl && ln==pl+1 && t ~ /step|frame|tick|run\(/) flag(pl, "frame-loop", pt)
        pl=0
        if (ln>=from) {
          if (t ~ /(thread|time)::sleep[ (]/ || t ~ /(^|[^A-Za-z0-9_:.])sleep(_ms)?\(/) flag(ln, "sleep", t)
          else if (t ~ /assert[a-z_]*!.*(\.elapsed\(\)|Instant::now\(\))/) flag(ln, "wall-clock", t)
          else if (t ~ /for _ in 0\.\.=?[0-9_]+/) { if (t ~ /step|frame|tick|run\(/) flag(ln, "frame-loop", t); else { pl=ln; pt=t } }
        }
        ln++
      }' <(echo 0; poll_lines < "$src/$f") -
  done
}

affected() {
  python3 -c '
import json, os, sys
meta = json.load(open(sys.argv[1])); root = meta["workspace_root"]; members = set(meta["workspace_members"])
pk = {p["name"]: p for p in meta["packages"] if p["id"] in members}
dirs = {os.path.relpath(os.path.dirname(p["manifest_path"]), root): n for n, p in pk.items()}
rev = {n: set() for n in pk}
for n, p in pk.items():
    for d in p["dependencies"]:
        if d["name"] in pk and d.get("path"): rev[d["name"]].add(n)
hit = set()
for f in sys.stdin.read().split("\n"):
    if not f: continue
    owner = [n for d, n in dirs.items() if f.startswith(d + "/")]
    if not owner: print("full:outside-crates"); sys.exit(0)
    hit.update(owner)
todo = list(hit)
while todo:
    for r in rev[todo.pop()]:
        if r not in hit: hit.add(r); todo.append(r)
print("\n".join(sorted(hit)))
' "$1"
}

fn_at() {
  awk -v l="$2" 'FNR>l { exit } match($0, /(^|[^A-Za-z0-9_])fn[ \t]+[A-Za-z0-9_]+/) { s=substr($0, RSTART, RLENGTH); sub(/^.*fn[ \t]+/, "", s); n=s } END { print n }' "$1"
}
