#!/bin/bash
# pb-guard.sh: Claude Code PreToolUse hook (Bash tool only) that makes the podbay plugin's "never" rules deterministic.
# Source of the rules: reference/contract.md (Merge requests, Writing and publishing, Gates), reference/preflight.md (Notes).
# Sibling scripts (publish-check.sh, private-ref-check.sh) are resolved from this script's own directory.
# Exit 0 = allow. Exit 2 = block, with the reason and the allowed route on stderr.
# Blocks:
#   0. Claude credentials and keychain secrets: any command that reaches the real credentials file under a home .claude
#      folder, a security command naming the Claude keychain item, a keychain dump or export, or a keychain secret printed
#      with -w or -g (rule 0c). A search, diff or log in a repo that only names the file passes.
#   1. cargo fmt / rustfmt anywhere in the command (the code is not rustfmt-formatted).
#   2. git push with --force, -f, --force-with-lease, +refspec, --all or --mirror.
#   3. git push to a branch in PB_NO_PUSH (pb-targets.sh: main, master, develop). A push to main or master is allowed only when env PB_KIT_REPO is set to an existing repo path and the push targets a checkout inside it or one whose origin URL equals its origin URL (git -C <path>, or cd into it first). A repo named podbay, podbay-kit or podbay-claude-kit is never allowed. Unset: never allowed.
#   4. glab mr merge, glab mr approve, glab api calls to /merge or /approve endpoints. Merge is allowed only into a target in PB_MERGE_OK (pb-targets.sh: feat/*, feature/*, int/*), never into PB_PERSON_MERGES (main, master, develop), and only with --sha <head>, read from glab mr view; unsure -> block (Gate 2).
#   5. Publishing to GitLab without a secret scan (also the file in -m "$(cat <file>)"): glab issue|mr create|note|update and glab api with a non-GET method or
#      field flags. Runs scripts/publish-check.sh on each --description-file / -F key=@file / --input file, and on the whole
#      command text (inline -m / --description). Match, missing file, unresolvable path or scanner error -> block.
#   6. Private references in that same text (finding ids, triage file names, review artifact, gate or grilling words, internal
#      labels): scripts/private-ref-check.sh on the same files and on the command text without body file paths and api
#      endpoints (pb-post-text.py). Body files also come from < file, -F file (mr|issue note) and
#      --attach, and must be in the working tree or a session scratchpad. A post fed by a pipe or heredoc is blocked.
#   7. cargo build|test|clippy|run|check (and pb-ci.sh) in command position when free disk is under PB_DISK_FLOOR_GB
#      (whole GB, default 10). Tests fake free space with PB_FREE_GB_OVERRIDE, read only when PB_GUARD_TEST=1.
#   8. New labels: glab label create|edit|delete, glab api writes to /labels, and a label added by glab issue|mr
#      create|update (--label, -l) or a glab api write (labels=, add_labels=) that the repo does not have
#      (glab label list; unreadable -> block). GitLab creates a missing label silently when one is added.
#   9. Uploads (any glab api or curl call to /uploads or /wikis/attachments, glab ... --attach, glab release
#      upload|create, a curl form to an API URL built from a variable, and the Chrome or browser upload tools): answered
#      with "ask", so the person's permission prompt decides; checked after every block. In a mode with no prompt for
#      the person (bypassPermissions, dontAsk, unknown) they are blocked. Accepted false asks: a GET of an upload
#      endpoint, `glab release create` without files, a curl POST to an API URL built from a variable.
#      Exception (9b): the exact command `bash <script> <file> [project]` passes quietly when <script> is this plugin's
#      pb-upload.sh (or a `~/` path to it, or a real, byte-identical pb-upload.sh in another version folder of the same
#      cache root) and the script's own --check accepts the file. Any other command that runs pb-upload.sh is blocked,
#      never asked, with the failed condition and the exact command to run (pb-upload-hint.py); a read of the script
#      (cat, grep, ... with no >) passes. Any command naming the upload token file or host file is blocked. (9c) A
#      command naming pb-upload.sh with ; && || |, a for, while or until loop, or a $ or backtick is blocked, and the
#      message names the reason and prints the one form to copy.
# Compound commands are split on && || ; | & and newlines; each piece is checked. Parsing is loose and errs toward blocking.
# The simple rule (pb-gh-check.py): a push passes only when it names its remote and its work branch in plain text. A bare
# `git push`, HEAD alone, a variable or an option that is not on the list is blocked, whatever the older checks here say.
#  10. GitHub (pb-gh-check.py), for every repository. Blocked: gh pr merge, ready and an approving review, auto-merge,
#      repo, secret, variable, ruleset, label and settings writes, any gh subcommand not on the reader's lists, the same
#      through gh api (REST and GraphQL), gh pr create without --draft, and text from stdin or an editor. Titles, bodies
#      and body files of gh pr, gh issue and gh api pass publish-check and private-ref-check. A person is asked before gh
#      release, gist, workflow run and uploads. The same reader blocks pushes on every host that carry tags, and the
#      protected-branch and force pushes that rules 2 and 3 cannot read (inside bash -c, $( ), eval, another path to git).
# Not enforced: script files (bash script.sh), text another program sends to a shell (base64 -d | bash), programs that call the API themselves (python, node, curl other than
# uploads), a copy of gh under another name, and for the GitLab rules (4 to 9) also eval and bash -c.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# The "may push to main" exception exists only when PB_KIT_REPO names an existing directory.
KIT_REPO=""
if [ -n "${PB_KIT_REPO:-}" ] && [ -d "$PB_KIT_REPO" ]; then KIT_REPO="$(cd "$PB_KIT_REPO" && pwd -P)"; fi
PC="$HERE/publish-check.sh"
# Protected branch lists. If the file is missing, every push and merge is blocked (errs toward blocking).
# shellcheck source=pb-targets.sh
. "$HERE/pb-targets.sh" 2>/dev/null || { PB_PERSON_MERGES="*"; PB_NO_PUSH="*"; PB_MERGE_OK=""; pb_in_list() { return 0; }; pb_merge_ok() { return 1; }; }
PR="$HERE/private-ref-check.sh"

# A guard that cannot start blocks the call: exit 0 here would let every command through.
no_start() {
  printf 'pb-guard: BLOCKED. The guard could not start: %s. Nothing is wrong with the command, but until this is repaired no command can be checked, so every command is blocked. Stop and tell the person. What the person can do: %s\n' "$1" "${2:-start Claude Code again; when it stays, reinstall the podbay plugin.}" >&2
  exit 2
}
NO_ROOM="free space on the disk (or fix the TMPDIR folder), in a terminal outside this session."
TMP="$(mktemp -d "${TMPDIR:-/tmp}/pb-guard.XXXXXX" 2>&1)" || no_start "it cannot make its scratch folder (${TMP:-mktemp is missing})" "$NO_ROOM"
[ -d "$TMP" ] || no_start "it cannot make its scratch folder ($TMP)" "$NO_ROOM"
command -v python3 >/dev/null 2>&1 || no_start "python3 is not on PATH" "install python3, or start Claude Code from a shell whose PATH has it."
trap 'rm -rf "$TMP"' EXIT
CMDF="$TMP/command.txt"

# -X utf8: a folder name with accents is read the same under every language setting.
meta="$(python3 -I -X utf8 -c '
import json, sys
try:
    d = json.load(sys.stdin)
    ti = d.get("tool_input") or {}
    command = ti.get("command") or ""
    if not isinstance(command, str): raise ValueError
except Exception:
    print("the hook input is not a tool call it can read"); sys.exit(1)
try:
    with open(sys.argv[1], "w", encoding="utf-8", errors="replace") as f: f.write(command)
except OSError as e:
    print("it cannot write its scratch file (%s)" % (e.strerror or e)); sys.exit(3)
print(d.get("tool_name") or "")
print(d.get("cwd") or "")
print(d.get("permission_mode") or "")
' "$CMDF" 2>/dev/null)"
case $? in
  0) ;;
  3) no_start "$meta" "$NO_ROOM" ;;
  *) no_start "${meta:-python3 failed}" ;;
esac
TOOL="$(printf '%s\n' "$meta" | sed -n 1p)"
[ -n "$TOOL" ] || no_start "the call names no tool"
CWD="$(printf '%s\n' "$meta" | sed -n 2p)"
PMODE="$(printf '%s\n' "$meta" | sed -n 3p)"

# ask_upload: an upload goes to the person's permission prompt. Only modes where the docs promise that prompt get
# "ask" (auto too: there a hook's "ask" goes to the prompt and the classifier does not decide it; an empty mode is a
# client that sends no mode, which prompts as default); any other mode (bypassPermissions, dontAsk, unknown) blocks.
ask_upload() {
  case "$PMODE" in
    ""|default|acceptEdits|plan|auto) ;;
    *) block "This uploads a file, and in permission mode '$PMODE' no prompt reaches the person, so nobody can say yes. Uploads of screenshots or files need the person's yes in the session's own window, even for invented data. Leave the file out and report it, or run in a mode with prompts." ;;
  esac
  printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"pb-guard: this uploads a file. Uploads need the person'"'"'s yes in this window, even for invented data. Approve only if you want this file uploaded."}}'
  exit 0
}
# ask_person <why>: the same for a step on GitHub that a person decides on (rule 10).
ask_person() {
  case "$PMODE" in
    ""|default|acceptEdits|plan|auto) ;;
    *) block "$1 A person decides on this, and in permission mode '$PMODE' no prompt reaches them. Leave it to the person and report it, or run in a mode with prompts." ;;
  esac
  python3 -I -c '
import json, sys
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "ask",
    "permissionDecisionReason": "pb-guard: " + sys.argv[1] + " Approve only if you want this done."}}))' "$1" ||
    block "$1 A person decides on this, and the prompt could not be made. Leave it to the person and report it."
  exit 0
}
[ -n "$CWD" ] || CWD="$PWD"

PRIV_HINT="GitLab readers can't see the triage notes: rewrite in plain terms (no finding ids, triage file names, review artifact, gate or grilling words, internal labels)."

block() {
  printf 'pb-guard: BLOCKED. %s\n' "$1" >&2
  exit 2
}

# Only Bash and the Chrome upload tool reach here (hooks.json matcher).
case "$TOOL" in mcp__*[Cc]hrome*__file_upload|mcp__*[Cc]hrome*__upload_image|mcp__*[Bb]rowser*__file_upload|mcp__*[Bb]rowser*__upload_image) ask_upload ;; esac
[ "$TOOL" = "Bash" ] || exit 0
CMD="$(cat "$CMDF")" || no_start "it cannot read its scratch file, or cat is not on PATH" "$NO_ROOM"
# The rules below read lists through here-strings, which bash keeps in files of its own.
[ "$(cat <<< "$CMD")" = "$CMD" ] 2>/dev/null || no_start "it cannot write a scratch file" "$NO_ROOM"
[ -n "$CMD" ] || exit 0

# 0c. Claude credentials and keychain secrets are never read, copied or stored (scripts/pb-cred-check.py). Blocked: a
#    command that could reach the real credentials file under a home .claude folder (any home spelling, quotes, case, extra
#    path segments, globs or variables in the path, a cd or pushd into it, or a reading or recursive command run inside
#    that folder), a security command that names the Claude keychain item, a keychain dump or export, or a keychain secret
#    printed with -w or -g. A search, diff or log in a repo that only names the file passes. Fails closed.
if ! CMD="$CMD" CWD="$CWD" python3 -I "$HERE/pb-cred-check.py" >/dev/null 2>&1; then
  block "Claude credentials and keychain secrets are never read, copied or stored. When a step needs a password, a code or a sign-in, the person does it, and the session waits. A search in a repo that only names the file is fine; run it from the repo, not from a home .claude folder, with a plain path."
fi

# resolve <path> <base>: print the absolute physical path, or fail if it has variables or does not exist.
resolve() {
  local p="$1" base="$2"
  p="${p%\"}"; p="${p#\"}"; p="${p%\'}"; p="${p#\'}"
  case "$p" in "~") p="$HOME" ;; "~/"*) p="$HOME/${p#\~/}" ;; esac
  p="${p//\$HOME/$HOME}"; p="${p//\$\{HOME\}/$HOME}"
  case "$p" in *'$'*|*'`'*) return 1 ;; esac
  case "$p" in /*) ;; *) p="$base/$p" ;; esac
  if [ -d "$p" ]; then (cd "$p" && pwd -P)
  elif [ -e "$p" ]; then
    local d; d="$(cd "$(dirname "$p")" 2>/dev/null && pwd -P)" || return 1
    printf '%s/%s\n' "$d" "$(basename "$p")"
  else return 1; fi
}

# gb_num <text>: a whole number of GB, read in base 10 ("08" is 8), 1 to 6 digits; anything else prints nothing.
gb_num() { case "$1" in ''|*[!0-9]*) return 0 ;; esac; [ "${#1}" -le 6 ] || return 0; echo $(( 10#$1 )); }
# Command position: after plain or quoted VAR=value prefixes, env, time, nice [-n N], command, exec.
CMDPOS='^(([A-Za-z_][A-Za-z0-9_]*=("[^"]*"|'"'"'[^'"'"']*'"'"'|[^[:space:]]*)|env|time|nice([[:space:]]+-n[[:space:]]*-?[0-9]+)?|command|exec)[[:space:]]+)*'
CARGO_RE="${CMDPOS}([^[:space:]]*/)?cargo([[:space:]]+[-+][^[:space:]]*)*[[:space:]]+(build|test|clippy|run|check|nextest|b|t|r|c)([[:space:]]|\$)"
PBCI_RE="${CMDPOS}((bash|sh|zsh)[[:space:]]+)?[^[:space:]]*pb-ci\.sh([[:space:]]|\$)"

# origin_url <dir> [--push]: origin URL (fetch, or push with --push) of the checkout, without trailing / or .git (any
# case); empty when there is none.
origin_url() {
  # --all: every URL of the remote, one per line (git pushes to all of them); the lines are joined with a newline.
  local all l out=""; all="$(git -C "$1" remote get-url --all ${2:-} origin 2>/dev/null)" || return 0
  while IFS= read -r l; do
    while [ "${l%/}" != "$l" ]; do l="${l%/}"; done
    case "$l" in *.[gG][iI][tT]) l="${l%????}" ;; esac
    while [ "${l%/}" != "$l" ]; do l="${l%/}"; done
    out="$out$l"$'\n'
  done <<< "$all"
  printf '%s' "$out"
}
# any_denied <urls>: is any line of the URL list denied?
any_denied() { local l; while IFS= read -r l; do [ -n "$l" ] && url_denied "$l" && return 0; done <<< "$1"; return 1; }
# url_denied <url>: podbay and the kit are never pushable to main, whatever PB_KIT_REPO says (hard-coded, by repo name).
# An empty repo name is denied too.
url_denied() {
  local b; b="$(printf '%s' "${1##*[/:]}" | tr '[:upper:]' '[:lower:]')"
  case "$b" in ""|podbay|podbay-kit|podbay-claude-kit) return 0 ;; esac
  return 1
}
# in_kit <dir>: may <dir> push to main? Yes when it is inside the PB_KIT_REPO checkout, or its origin URLs (fetch and
# push) equal that checkout's. No when any of those URLs names podbay or the kit.
in_kit() {
  [ -n "$KIT_REPO" ] || return 1
  local kf kp uf up x
  kf="$(origin_url "$KIT_REPO")"; kp="$(origin_url "$KIT_REPO" --push)"
  uf="$(origin_url "$1")"; up="$(origin_url "$1" --push)"
  for x in "$kf" "$kp" "$uf" "$up"; do
    if any_denied "$x"; then return 1; fi
  done
  case "$1" in "$KIT_REPO"|"$KIT_REPO"/*) return 0 ;; esac
  [ -n "$kf" ] && [ -n "$kp" ] && [ "$uf" = "$kf" ] && [ "$up" = "$kp" ]
}
# push_dest_ok <dir> <segment> <remote word or empty>: is the push really going where in_kit looked? Blocks (returns 1)
# anything that can change the destination: another remote or a URL, --repo, -c, --git-dir, --work-tree, GIT_*= env,
# two -C, git config or git remote in the same command, remote.pushDefault and branch pushRemote on a bare push.
push_dest_ok() {
  local t="$1" s="$2" r="$3" b q rest
  # Quotes and backslashes are dropped before the pattern checks: "git" 'config' and export "GIT_DIR"= must not slip by.
  q="${CMD//\"/}"; q="${q//\'/}"; q="${q//\\/}"
  rest="${s#* push}"
  [[ "$s" =~ (^|[[:space:]])(-c|--git-dir|--work-tree|--repo|--config-env)([[:space:]=]|$) ]] && return 1
  # Push options (-o, also inside a bundle like -uo, and --push-o...) take the next word, which is easily taken for the remote.
  [[ "$rest" =~ (^|[[:space:]])(-[A-Za-z]*o[A-Za-z]*|--p[a-z-]*)([[:space:]=]|$) ]] && return 1
  [[ "$s" =~ -C.*[[:space:]]-C ]] && return 1
  [[ "$q" =~ (^|[^[:alnum:]_])(GIT_[A-Z_]+|HOME|XDG_CONFIG_HOME)= ]] && return 1
  printf '%s' "$q" | grep -Eq '\.git/config|gitconfig|\.config/git' && return 1
  printf '%s' "$q" | grep -Eq '(^|[^[:alnum:]_-])git[[:space:]]+([^;&|]*[[:space:]])?(config|remote)([[:space:]]|$)' && return 1
  if [ -n "$r" ]; then [ "$r" = origin ]; return; fi
  b="$(git -C "$t" symbolic-ref --short -q HEAD 2>/dev/null)"
  [ -z "$(git -C "$t" config --get remote.pushDefault 2>/dev/null)" ] || return 1
  [ -z "$(git -C "$t" config --get "branch.$b.pushRemote" 2>/dev/null)" ] || return 1
  r="$(git -C "$t" config --get "branch.$b.remote" 2>/dev/null)"
  [ -z "$r" ] || [ "$r" = origin ]
}

# 1. rustfmt
if printf '%s' "$CMD" | grep -Eq '(^|[^[:alnum:]_-])(cargo[[:space:]]+(\+[^[:space:]]+[[:space:]]+)?fmt|rustfmt)([^[:alnum:]_-]|$)'; then
  block "cargo fmt / rustfmt is never run here: the code is not rustfmt-formatted and reformatting creates churn. Match the surrounding style by hand; check with clippy and cargo test --locked."
fi

SEGS="$(printf '%s' "$CMD" | sed -E 's/(&&|\|\||;|\||&)/\
/g')"

PUBLISH=0
FILES=""
CUR="$CWD"

while IFS= read -r seg; do
  seg="${seg#"${seg%%[![:space:]]*}"}"; seg="${seg#\(}"
  [ -n "$seg" ] || continue

  # 7. disk floor for cargo builds and pb-ci
  if [[ "$seg" =~ $CARGO_RE ]] || [[ "$seg" =~ $PBCI_RE ]]; then
    floor="$(gb_num "${PB_DISK_FLOOR_GB:-}")"; [ -n "$floor" ] || floor=10
    where="${CARGO_TARGET_DIR:-$CUR}"
    if [[ "$seg" =~ CARGO_TARGET_DIR=(\"[^\"]+\"|\'[^\']+\'|[^[:space:]]+) ]]; then
      w="${BASH_REMATCH[1]}"; w="${w//\"/}"; w="${w//\'/}"
      case "$w" in "~"|"~/"*) w="$HOME${w#\~}" ;; esac
      w="${w//\$\{HOME\}/$HOME}"; w="${w//\$HOME/$HOME}"
      case "$w" in *'$'*|*'`'*) ;; *) where="$w" ;; esac
    fi
    case "$where" in /*) ;; *) where="$CUR/$where" ;; esac
    while [ ! -e "$where" ] && [ "$where" != / ]; do where="$(dirname "$where")"; done
    ov=""; [ "${PB_GUARD_TEST:-}" = 1 ] && ov="$(gb_num "${PB_FREE_GB_OVERRIDE:-}")"
    if [ -n "$ov" ]; then free_kb=$(( ov * 1048576 ))
    else free_kb="$(df -Pk "$where" 2>/dev/null | awk 'NR == 2 { print $4 }')"; fi
    case "$free_kb" in ''|*[!0-9]*) free_kb="" ;; esac
    [ "${#free_kb}" -le 15 ] || free_kb=""
    if [ -n "$free_kb" ] && [ "$free_kb" -lt $(( floor * 1048576 )) ]; then
      free_gb="$(awk -v k="$free_kb" 'BEGIN { printf "%.1f", k / 1048576 }')"
      block "Only $free_gb GB free on the disk that holds $where; cargo builds and pb-ci need at least $floor GB (env PB_DISK_FLOOR_GB). A full disk fails the build halfway. Free space first, then rerun: old worktrees (git worktree list, then git worktree remove <path>), stale target folders (du -sh ~/.cache/cargo-target/* */target, then remove the ones no checkout uses), and idle Docker data (docker system df; docker volume rm pb-ci-target when no pb-ci runs). Ask the user before deleting anything that is not yours."
    fi
  fi

  # track cd for the PB_KIT_REPO exception
  if [[ "$seg" =~ ^cd[[:space:]]+(\"[^\"]+\"|\'[^\']+\'|[^[:space:]]+) ]]; then
    n="$(resolve "${BASH_REMATCH[1]}" "$CUR")" && CUR="$n"
    continue
  fi

  # 2 and 3. git push
  if [[ "$seg" =~ (^|[[:space:]])git[[:space:]]+(.*[[:space:]])?push([[:space:]]|\)|$) ]]; then
    rest="${seg#* push}"; rest="${rest//\"/}"; rest="${rest//\'/}"; rest="${rest//)/}"
    if printf '%s' "$rest" | grep -Eq '(^|[[:space:]])(--force[a-z-]*|--all|--mirror|-[a-zA-Z]*f[a-zA-Z]*|\+[^[:space:]]+)([[:space:]=]|$)'; then
      block "git push with --force, -f, --force-with-lease, +refspec, --all or --mirror is never allowed. Push the branch normally (git push -u origin <branch>) and let a person handle history."
    fi
    target="$CUR"; cbad=0
    if [[ "$seg" =~ (^|[[:space:]])-C[[:space:]]*(\"[^\"]+\"|\'[^\']+\'|[^[:space:]]+) ]]; then
      target="$(resolve "${BASH_REMATCH[2]}" "$CUR")" || { target=""; cbad=1; }
    fi
    # Words after "push", without options; the value of -o/--push-option/--repo/--receive-pack/--exec is
    # skipped too. Globbing stays off so a * in a refspec is not expanded.
    set -f
    args=""; skip=0
    for w in $rest; do
      if [ "$skip" = 1 ]; then skip=0; continue; fi
      case "$w" in
        -o|--push-option|--repo|--receive-pack|--exec) skip=1 ;;
        -*) ;;
        *) args="$args $w" ;;
      esac
    done
    # Destination of each refspec after the remote (the part after ":", without refs/heads/). A wildcard
    # or an empty destination (":", the matching refspec) can reach any branch: block it. A bare push,
    # or a HEAD or @ refspec, pushes the current branch.
    dests=""; n=0; cur=0; remote_w=""
    for w in $args; do
      n=$((n + 1))
      if [ "$n" = 1 ]; then remote_w="$w"; continue; fi
      case "$w" in HEAD|@) cur=1 ;; esac
      d="${w##*:}"; d="${d#refs/heads/}"; d="${d#heads/}"
      case "$d" in
        *'*'*|"") block "git push with a wildcard or matching refspec ($w) can push main or develop and is never allowed. Push one named branch (git push -u origin <branch>)." ;;
      esac
      dests="$dests $d"
    done
    if [ "$n" -lt 2 ] || [ "$cur" = 1 ]; then
      [ "$cbad" = 1 ] && block "git push of the current branch with a -C path the guard cannot resolve (a variable or a missing folder) is blocked: it cannot tell whether that checkout is on main or develop. Name the branch (git -C <path> push origin <branch>) or use a literal path."
      dests="$dests $(git -C "${target:-$CUR}" symbolic-ref --short -q HEAD 2>/dev/null)"
    fi
    for d in $dests; do
      case "$d" in HEAD|@) continue ;; esac
      pb_in_list "$d" "$PB_NO_PUSH" || continue
      case "$d" in
        main|master)
          if [ -n "$target" ] && in_kit "$target"; then
            if push_dest_ok "$target" "$seg" "$remote_w"; then continue; fi
            block "This checkout may push $d, but only in the plain form: git push origin HEAD:$d (also with -u, -q or -v, with git -C <path>, or after cd <path>). Refused here because they can change where the push goes, or look like options that can: --progress, --porcelain, -o and other --p... options, --repo, -c, another remote or a URL, git config or git remote in the same command, and GIT_* settings. Run the plain form."
          fi
          block "git push to $d is never allowed (Gate 2: a person merges). Push a branch (git push -u origin fix/issue-<n>-<slug>) and open an MR. Main is pushable only in a checkout whose origin URL equals the origin URL of the repo at env PB_KIT_REPO. To allow it, set PB_KIT_REPO to the path of one checkout of that repo (env in ~/.claude/settings.json or the checkout's .claude/settings.local.json). The push must go to origin, with nothing that changes the destination. podbay and the kit are never allowed." ;;
        *) block "git push to $d is never allowed: it changes only by MR (contract, Gate 2). Push your own branch (git push -u origin fix/issue-<n>-<slug>) and open a Draft MR into $d." ;;
      esac
    done
    set +f
  fi

  # 4. glab merge / approve
  if printf '%s' "$seg" | grep -Eq '(^|[[:space:]])glab[[:space:]]([^;&|]*[[:space:]])?mr[[:space:]]+approve([[:space:]]|$)'; then
    block "glab mr approve is never allowed (Gate 2: a person approves every MR). Leave the MR open and report its URL."
  fi
  # Merge is allowed only into a branch in PB_MERGE_OK (feat/*, feature/*, int/*), never one in PB_PERSON_MERGES (main, master,
  # develop), and only pinned with --sha <head> from pb-merge-check.sh. The target comes from `glab mr view <n> --output json`; unsure -> block.
  if printf '%s' "$seg" | grep -Eq '(^|[[:space:]])glab[[:space:]]([^;&|]*[[:space:]])?mr[[:space:]]+merge([[:space:]]|$)'; then
    margs="${seg#*mr merge}"; margs="${margs//\"/}"; margs="${margs//\'/}"
    mrid="$(set -f; printf '%s\n' $margs | grep -E '^!?[0-9]+$' | head -1)"; mrid="${mrid#!}"
    mrepo=""
    if [[ "$seg" =~ (^|[[:space:]])(-R|--repo)[[:space:]=]+([^[:space:]]+) ]]; then mrepo="${BASH_REMATCH[3]}"; fi
    [ -n "$mrid" ] || block "glab mr merge needs an explicit MR number, so the guard can check its target branch (Gate 2: a person merges into main and develop)."
    mtarget="$(cd "$CUR" 2>/dev/null && glab mr view "$mrid" ${mrepo:+-R "$mrepo"} --output json 2>/dev/null |
      python3 -c 'import json,sys
try: print(json.load(sys.stdin).get("target_branch") or "")
except Exception: print("")' 2>/dev/null)"
    case "$mtarget" in
      "") block "glab mr merge: could not read the target branch of MR !$mrid, so it is blocked (Gate 2: a person merges into main and develop)." ;;
    esac
    if pb_in_list "$mtarget" "$PB_PERSON_MERGES"; then
      block "glab mr merge into $mtarget is never allowed (Gate 2: a person merges into $PB_PERSON_MERGES). Leave the MR open and report its URL."
    fi
    if ! pb_merge_ok "$mtarget"; then
      block "glab mr merge into $mtarget is never allowed: a skill merges only into an epic or feature integration branch ($PB_MERGE_OK, not a ticket branch $PB_MERGE_DENY), after a clean isolated review and passing checks (contract, Gate 2). Leave the MR open and report its URL."
    fi
    if ! [[ "$seg" =~ (^|[[:space:]])--sha([[:space:]]+|=)[0-9a-fA-F]{7,40}([[:space:]]|$) ]]; then
      block "glab mr merge into $mtarget needs --sha <head>: run pb-merge-check.sh <iid> -R <repo> first and use the merge command it prints (contract, Gate 2)."
    fi
  fi
  if printf '%s' "$seg" | grep -Eq '(^|[[:space:]])glab[[:space:]]([^;&|]*[[:space:]])?api[[:space:]]' &&
     printf '%s' "$seg" | grep -Eq '/(merge|approve|unapprove)([^[:alnum:]_-]|$)'; then
    block "glab api calls to /merge or /approve endpoints are never allowed (Gate 2: a person merges and approves every MR)."
  fi

  # 8. labels: a skill never creates a label (contract, Labels); only existing labels may be added.
  if printf '%s' "$seg" | grep -Eq '(^|[[:space:]])glab[[:space:]]([^;&|]*[[:space:]])?label[[:space:]]+(create|edit|delete|update)([[:space:]]|$)'; then
    block "glab label create, edit or delete is never run by a skill: only a person creates or changes labels (contract, Labels). Use an existing label (glab label list -R <repo>), or stop and report that the label is missing."
  fi
  lmode=""
  if printf '%s' "$seg" | grep -Eq '(^|[[:space:]])glab[[:space:]]([^;&|]*[[:space:]])?(issue|mr)[[:space:]]+(create|update)([[:space:]]|$)'; then lmode=flag; fi
  if printf '%s' "$seg" | grep -Eq '(^|[[:space:]])glab[[:space:]]([^;&|]*[[:space:]])?api[[:space:]]' &&
     printf '%s' "$seg" | grep -Eiq '(-X|--method)[[:space:]=]*(POST|PUT|PATCH|DELETE)|-XPOST|-XPUT|-XPATCH|-XDELETE|(^|[[:space:]])(-F|-f|--field|--raw-field|--input)([[:space:]=]|[^[:space:]-])'; then
    if printf '%s' "$seg" | grep -Eq '/labels([/?[:space:]]|$)'; then
      block "glab api writes to /labels are never run by a skill: only a person creates or changes labels (contract, Labels)."
    fi
    lmode=field
  fi
  if [ -n "$lmode" ]; then
    labs="$(SEG="$seg" LMODE="$lmode" python3 -c '
import os, re, shlex
s = os.environ["SEG"]; mode = os.environ["LMODE"]
try:
    w = shlex.split(s)
except ValueError:
    w = s.split()
out = []
i = 0
while i < len(w):
    t = w[i]
    if mode == "flag" and t in ("--label", "-l") and i + 1 < len(w):
        out += w[i + 1].split(","); i += 2; continue
    if mode == "flag" and t.startswith("--label="):
        out += t[len("--label="):].split(",")
    elif mode == "flag" and t.startswith("-l") and not t.startswith("--") and len(t) > 2:
        out += t[2:].lstrip("=").split(",")
    if mode == "field":
        f = re.sub(r"^(--field=|--raw-field=|-f|-F)", "", t)
        m = re.match(r"^(add_)?labels(\[\])?=(.*)$", f)
        if m:
            out += m.group(3).split(",")
        for q in re.findall(r"[?&](?:add_)?labels(?:\[\]|%5B%5D)?=([^&]*)", t):
            out += q.split(",")
    i += 1
for x in out:
    x = x.strip()
    if x:
        print(x)
' 2>/dev/null)"
    if [ -n "$labs" ]; then
      lrepo=""
      if [[ "$seg" =~ (^|[[:space:]])(-R|--repo)[[:space:]=]+([^[:space:]]+) ]]; then lrepo="${BASH_REMATCH[3]}"; lrepo="${lrepo//\"/}"; lrepo="${lrepo//\'/}"; fi
      have="$(cd "$CUR" 2>/dev/null && glab label list ${lrepo:+-R "$lrepo"} --per-page 100 --output json 2>/dev/null |
        python3 -c 'import json,sys
try:
    for x in json.load(sys.stdin): print(x.get("name") or "")
except Exception: pass' 2>/dev/null)"
      [ -n "$have" ] || block "Could not read the repo's labels (glab label list), so adding labels is blocked: GitLab would create a missing label silently. Check glab auth and the -R repo, then retry."
      while IFS= read -r lab; do
        [ "$lab" = human-reviewed ] && block "Only the person who reviewed adds the merge-gate label human-reviewed; a skill or session never adds it (contract, Gate 2). Leave the MR open and report that it needs a person's review."
        printf '%s\n' "$have" | grep -Fxq -- "$lab" ||
          block "Label '$lab' does not exist on the repo, and a skill never creates a label (contract, Labels). Use an existing one (glab label list -R <repo>), or stop and report that '$lab' is missing so a person can decide."
      done <<< "$labs"
    fi
  fi

  # 5. publishing
  is_pub=0
  if printf '%s' "$seg" | grep -Eq '(^|[[:space:]])glab[[:space:]]([^;&|]*[[:space:]])?(issue|mr)[[:space:]]+(create|note|update)([[:space:]]|$)'; then is_pub=1; fi
  if printf '%s' "$seg" | grep -Eq '(^|[[:space:]])glab[[:space:]]([^;&|]*[[:space:]])?api[[:space:]]'; then
    if printf '%s' "$seg" | grep -Eiq '(-X|--method)[[:space:]=]*(POST|PUT|PATCH)|-XPOST|-XPUT|-XPATCH|(^|[[:space:]])(-F|-f|--field|--raw-field|--input)([[:space:]=]|[^[:space:]-])'; then is_pub=1; fi
  fi
  if [ "$is_pub" = 1 ]; then
    PUBLISH=1
    # Text from a command substitution is scanned only in the form $(cat <one path>); any other $( or backtick
    # (two files, $(< f), $(head f), `cat f`) or a shell variable (set earlier from anything) would reach GitLab unscanned.
    rest="$(printf '%s' "$seg" | sed -E 's/\$\(cat[[:space:]]+("[^"]+"|'"'"'[^'"'"']+'"'"'|[^[:space:])"'"'"']+)\)//g')"
    case "$rest" in
      *'$('*|*'`'*) block "Text for GitLab may come from a command substitution only as \$(cat <one file>), so the file can be scanned first. Write the text to one scratchpad file and use -m \"\$(cat <file>)\" or --description-file <file>." ;;
    esac
    if printf '%s' "$rest" | grep -Eq '\$([A-Za-z_{]|[0-9@*#?!-])'; then
      block "A GitLab command may not use a shell variable: its value cannot be scanned. Write the literal value in the command, or the text to one scratchpad file and use -m \"\$(cat <file>)\" or --description-file <file>."
    fi
    cands="$(printf '%s' "$seg" | grep -oE -e '--description-file[= ]+("[^"]+"|'"'"'[^'"'"']+'"'"'|[^[:space:]]+)' -e '(-F|--field)[ =]*[^[:space:]=]+=@("[^"]+"|'"'"'[^'"'"']+'"'"'|[^[:space:]]+)' -e '--input[= ]+("[^"]+"|'"'"'[^'"'"']+'"'"'|[^[:space:]]+)' -e '\$\(cat[[:space:]]+("[^"]+"|'"'"'[^'"'"']+'"'"'|[^[:space:])"'"'"']+)' || true)"
    while IFS= read -r c; do
      [ -n "$c" ] || continue
      case "$c" in
        *@*) f="${c#*@}" ;;
        --description-file*) f="${c#--description-file}"; f="${f#[= ]}"; f="${f#"${f%%[![:space:]]*}"}"; f="${f#=}" ;;
        --input*) f="${c#--input}"; f="${f#[= ]}"; f="${f#"${f%%[![:space:]]*}"}" ;;
        '$(cat'*) f="${c#\$(cat}"; f="${f#"${f%%[![:space:]]*}"}"; f="${f#\"}"; f="${f%\"}"; f="${f#\'}"; f="${f%\'}" ;;
        *) f="" ;;
      esac
      [ -n "$f" ] || continue
      rf="$(resolve "$f" "$CUR")" || block "Cannot resolve '$f' to an existing file (missing, or it uses a variable or '-'). Write the text to a scratchpad file first, pass a literal path, then run $PC <file>."
      FILES="$FILES
$rf"
    done <<< "$cands"
  fi
done <<< "$SEGS"

# loc_ok <file>: a body file is in the working tree of the hook's cwd (a cd does not widen it) or in a session scratchpad.
loc_ok() {
  local f="$1" d top t
  if top="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null)" && top="$(cd "$top" 2>/dev/null && pwd -P)"; then
    case "$f" in "$top"/*) return 0 ;; esac
  fi
  t=/tmp
  if [ "${PB_GUARD_TEST:-}" = 1 ]; then
    if [ -n "${PB_SCRATCH_TEST:-}" ] && d="$(cd "$PB_SCRATCH_TEST" 2>/dev/null && pwd -P)"; then
      case "$f" in "$d"/*) return 0 ;; esac
    fi
    t="${PB_TMP_BASE_TEST:-/tmp}"
  fi
  t="$(cd "$t" 2>/dev/null && pwd -P)" || return 1
  case "$f" in "$t/claude-$(id -u)/"*/scratchpad/*) return 0 ;; esac
  return 1
}

if [ "$PUBLISH" = 1 ]; then
  # Quote-aware pass: the posted command text, every body file, and the forms that cannot be scanned.
  posted="$(python3 -I "$HERE/pb-post-text.py" "$CMDF" "$TMP/posted.txt" 2>/dev/null)" ||
    block "The GitLab command could not be read (an unclosed quote?). Write the text to one scratchpad file and post it with: glab mr note create <iid> -R <repo> < <file>."
  FALLBACK=0; BASE="$CWD"
  while IFS=$'\t' read -r kind val; do
    case "$kind" in
      FALLBACK) FALLBACK=1 ;;
      CD) n="$(resolve "$val" "$BASE")" && BASE="$n" ;;
      BLOCK) block "A GitLab post may not take its text from a pipe, a heredoc, a redirected group or a picture file ($val): the text cannot be scanned. Write the text to a file first, then: glab mr note create <iid> -R <repo> < <file>." ;;
      BODY) rf="$(resolve "$val" "$BASE")" || block "Cannot resolve '$val' to an existing file (missing, or it uses a variable or '-'). Write the text to a scratchpad file first, pass a literal path, then run $PC <file>."
        FILES="$FILES
$rf" ;;
    esac
  done <<< "$posted"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in *.png|*.PNG|*.jpg|*.jpeg|*.gif|*.webp|*.mp4|*.mov) continue ;; esac
    loc_ok "$f" || block "The body file $f is outside the working tree and the session scratchpad. Write the text to a file in one of them and post that."
  done <<< "$FILES"
  [ -x "$PC" ] || block "publish-check.sh not found at $PC, so the text cannot be scanned. Reinstall the podbay plugin."
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    # Screenshot and video uploads are binary; publish-check can't scan them and the command text is still scanned.
    case "$f" in *.png|*.PNG|*.jpg|*.jpeg|*.gif|*.webp|*.mp4|*.mov) continue ;; esac
    out="$("$PC" "$f" 2>&1)"; rc=$?
    case $rc in
      0) ;;
      1) block "publish-check found a possible secret in $f, so nothing goes to GitLab. Remove it and rerun. Report only file:line. $out" ;;
      *) block "publish-check could not scan $f (exit $rc): $out. Fix the file, then retry." ;;
    esac
  done <<< "$FILES"
  out="$("$PC" "$CMDF" 2>&1)"; rc=$?
  out="${out//$CMDF/<command text>}"
  case $rc in
    0) ;;
    1) block "publish-check found a possible secret in the command text itself (inline -m / --description). Write the text to a scratchpad file, scan it, and pass --description-file. $out" ;;
    *) block "publish-check could not scan the command text (exit $rc): $out" ;;
  esac

  # 6. private references
  [ -x "$PR" ] || block "private-ref-check.sh not found at $PR, so the text cannot be scanned. Reinstall the podbay plugin."
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in *.png|*.PNG|*.jpg|*.jpeg|*.gif|*.webp|*.mp4|*.mov) continue ;; esac
    out="$("$PR" "$f" 2>&1)"; rc=$?
    case $rc in
      0) ;;
      1) block "Private reference in $(printf '%s\n' "$out" | grep -m1 ':[0-9]*: ' | sed -E 's/^(.*:[0-9]+): (.*)$/\1 (\2)/'). $PRIV_HINT" ;;
      *) block "private-ref-check could not scan $f (exit $rc): $out. Fix the file, then retry." ;;
    esac
  done <<< "$FILES"
  # Scan the command without what is known not to be posted (pb-post-text.py). The body files' content is scanned above.
  # With no posting segment found, the whole command is scanned.
  if [ "$FALLBACK" = 1 ]; then cp "$CMDF" "$TMP/stripped.txt"; else cp "$TMP/posted.txt" "$TMP/stripped.txt"; fi
  out="$("$PR" "$TMP/stripped.txt" 2>&1)"; rc=$?
  out="${out//$TMP\/stripped.txt/<command text>}"
  case $rc in
    0) ;;
    1) block "Private reference in $(printf '%s\n' "$out" | grep -m1 ':[0-9]*: ' | sed -E 's/^(.*:[0-9]+): (.*)$/\1 (\2)/'). $PRIV_HINT" ;;
    *) block "private-ref-check could not scan the command text (exit $rc): $out" ;;
  esac
fi

# 10. GitHub, and pushes the rules above cannot read (pb-gh-check.py).
# gh_scan <file> <name for messages>: the secret scan, then the private-reference scan.
gh_scan() {
  local out rc
  [ -x "$PC" ] || block "publish-check.sh not found at $PC, so the text cannot be scanned. Reinstall the podbay plugin."
  [ -x "$PR" ] || block "private-ref-check.sh not found at $PR, so the text cannot be scanned. Reinstall the podbay plugin."
  out="$("$PC" "$1" 2>&1)"; rc=$?
  out="${out//"$1"/$2}"
  case $rc in
    0) ;;
    1) block "publish-check found a possible secret in $2, so nothing goes to GitHub. Remove it and rerun. Report only file:line. $out" ;;
    *) block "publish-check could not scan $2 (exit $rc): $out. Fix the text, then retry." ;;
  esac
  out="$("$PR" "$1" 2>&1)"; rc=$?
  out="${out//"$1"/$2}"
  case $rc in
    0) ;;
    1) block "Private reference in $(printf '%s\n' "$out" | grep -m1 ':[0-9]*: ' | sed -E 's/^(.*:[0-9]+): (.*)$/\1 (\2)/'). ${PRIV_HINT/GitLab readers/GitHub readers}" ;;
    *) block "private-ref-check could not scan $2 (exit $rc): $out. Fix the text, then retry." ;;
  esac
}
GH_ASK=""; GH_POST=0; GH_FILES=""
if ghout="$(PB_NO_PUSH="$PB_NO_PUSH" python3 -I -X utf8 "$HERE/pb-gh-check.py" "$CMDF" "$TMP/ghtext.txt" "$CWD" 2>/dev/null)"; then
  while IFS=$'\t' read -r kind val; do
    case "$kind" in
      BLOCK) block "$val" ;;
      ASK) [ -n "$GH_ASK" ] || GH_ASK="$val" ;;
      POST) GH_POST=1 ;;
      # A push to a protected branch from a folder that the reader followed: only the PB_KIT_REPO exception passes.
      KIT) in_kit "${val%$'\t'*}" || block "git push to ${val##*$'\t'} is never allowed (Gate 2: a person merges), and in this command the push starts in ${val%$'\t'*} or may do so. Push a work branch by name: git push -u origin <branch>." ;;
      BODY) GH_FILES="$GH_FILES
$val" ;;
    esac
  done <<< "$ghout"
elif printf '%s' "$CMD" | tr -d "\\\\'\"" | LC_ALL=C grep -Eq '(^|[^[:alnum:]_.-])gh([^[:alnum:]_.-]|$)|push'; then
  block "The guard's GitHub check (pb-gh-check.py) did not run, so a command that names gh or push cannot be checked. Reinstall the podbay plugin, and report this."
fi
if [ "$GH_POST" = 1 ]; then
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    rf="$(resolve "$f" "$CWD")" && [ -f "$rf" ] || block "The body file $f does not exist, so its text cannot be scanned. Write the text to a file first, in a command of its own, then pass that path."
    loc_ok "$rf" || block "The body file $rf is outside the working tree and the session scratchpad. Write the text to a file in one of them and post that."
    gh_scan "$rf" "$rf"
  done <<< "$GH_FILES"
  gh_scan "$TMP/ghtext.txt" "<command text>"
  out="$("$PC" "$CMDF" 2>&1)" || block "publish-check found a possible secret in the command itself, or could not scan it. Remove it and rerun. ${out//$CMDF/<command text>}"
fi

# 9. uploads: a file sent to GitLab always goes to the person's permission prompt (ask_upload). Checked last, on the
#    whole command with line continuations joined (an upload split over lines or with & in its URL is still seen),
#    so every block above still wins; never auto-allowed. Any glab api or curl call to /uploads or
#    /wikis/attachments asks, whatever its flags (a rare GET gets a needless prompt; a missed upload costs more).
BSNL=$'\\\n'
J="${CMD//"$BSNL"/}"
J="${J%\\}"
UC="${CMD%"${CMD##*[!$'\n']}"}"
# 9b. pb-upload.sh, the plugin's own script, is the one quiet upload route. Only the exact command
#    `bash <script> <file> [project]` passes: single spaces, unquoted plain characters, <script> this plugin's own file
#    (not a copy), a `~/` path to it, or a real byte-identical pb-upload.sh in another version folder of the same cache
#    root; no prefix, no second command, and the file accepted by the script's own `--check`. A plain read of the
#    script (cat, head, tail, wc or shasum with plain options and plain paths only) passes on to the rules below. Any
#    other command that names pb-upload is blocked, never asked (auto mode may have nobody at the prompt), with the
#    failed condition and the exact command from pb-upload-hint.py. The token file is read only by the script: any
#    command that names it, or the host file (a rewritten host would receive the token), is blocked. Not caught: a path
#    built with quotes or globs (`pb-up""load-token`), or a session's own script; the real limits are the per-machine
#    token and its file mode.
case "$J" in *pb-upload-token*|*pb-upload-host*) block "The upload token and host files (pb-upload-token, pb-upload-host) are read only by pb-upload.sh, and only the person changes them. Do not read, copy, list or write them; run bash <plugin>/scripts/pb-upload.sh <picture in .podbay/> to upload." ;; esac
# 9c. pb-upload.sh (as its own file name) in a compound command is blocked, not asked: ; && || |, a for, while or until
#    loop, a new line or any other control character (tab, carriage return) inside the command (trailing newlines are fine; checked on the raw text, so a line continuation counts too), or any $ or backtick (variable or command
#    substitution). The exact form has none of these, so it still passes. A command that runs the script from a heredoc,
#    python -c, sh -c, eval, xargs or $( ) has one of these too, so it stays blocked; the message says to use the Edit or
#    Write tool for text that only names the script.
UPW='(^|[^A-Za-z0-9_-])pb-upload\.sh'
UPLOOP='(^|[[:space:];&|(`])(for[[:space:]]+([A-Za-z_][A-Za-z0-9_]*[[:space:]]+in([[:space:]]|$)|\(\()|(while|until)[[:space:]].*[[:space:];]do([[:space:]]|$))'
if [[ "$J" =~ $UPW ]]; then
  case "$J" in *';'*|*'&'*|*'|'*|*'$'*|*'`'*) UPBAD=1 ;; *) UPBAD=0 ;; esac
  [[ "$J" =~ $UPLOOP ]] && UPBAD=1
  case "$UC" in *[[:cntrl:]]*) UPBAD=1 ;; esac
  UPWHY="it has a new line or another control character"
  case "$J" in *'$'*|*'`'*) UPWHY="it has a \$ variable or command substitution" ;; esac
  [[ "$J" =~ $UPLOOP ]] && UPWHY="it is in a loop"
  case "$J" in *';'*|*'&'*|*'|'*) UPWHY="it is chained or piped (; & && || |)" ;; esac
  case "$J" in *'>&'*|*'&>'*) UPWHY="it has a redirect with & (2>&1 or &>); run the command with nothing after it" ;; esac
  [ "$UPBAD" = 1 ] && block "pb-upload.sh must run as its own command: $UPWHY. Run pb-upload.sh alone, one file per command, literal path: bash $HERE/pb-upload.sh .podbay/shots/<file>.png <group>/<project> (the project is optional), on one line, from the checkout root, with no cd first. No loop, chain (; && ||), pipe, new line, \$ variable or command substitution. To write text that only names the script (a note, a task list), use the Edit or Write tool, not a shell command or heredoc."
fi
# up_script_ok <path>: this plugin's pb-upload.sh, or a real (not linked) pb-upload.sh in a version folder (digits and
#    dots) of the same cache root whose bytes equal this one, so the quiet route always runs this version's code.
up_script_ok() {
  local s="$1" d v
  { [ "$s" = "$UPS" ] || [ "$s" = "$LDIR/pb-upload.sh" ]; } && return 0
  case "$s" in */../*|*/./*) return 1 ;; /*/pb-upload.sh) ;; *) return 1 ;; esac
  [ -f "$s" ] && [ ! -L "$s" ] || return 1
  d="$(cd "${s%/*}" 2>/dev/null && pwd -P)" || return 1
  [ "${d##*/}" = scripts ] || return 1
  v="$(dirname "$d")"; v="${v##*/}"
  [[ "$v" =~ ^[0-9]+(\.[0-9]+)+$ ]] || return 1
  [ "$(dirname "$(dirname "$d")")" = "$(dirname "$(dirname "$HERE")")" ] || return 1
  cmp -s "$s" "$UPS"
}
if [[ "$J" =~ $UPW ]]; then
  UPS="$HERE/pb-upload.sh"; LDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  UPREAD='^(cat|head|tail|wc|shasum)( -[A-Za-eg-z0-9]+)*( [A-Za-z0-9._/][A-Za-z0-9._/-]*)+$'
  if [[ "$UC" =~ $UPREAD ]]; then
    :
  else
    UPRE='^bash (~?[A-Za-z0-9._/-]+) ([A-Za-z0-9._/-]+)( ([A-Za-z0-9._/-]+))?$'
    UPPROJ='^([0-9]+|[A-Za-z0-9_][A-Za-z0-9._-]*(/[A-Za-z0-9_][A-Za-z0-9._-]*)+)$'
    if [ -f "$UPS" ] && [ ! -L "$UPS" ] && [[ "$UC" =~ $UPRE ]]; then
      us="${BASH_REMATCH[1]}"; uf="${BASH_REMATCH[2]}"; up="${BASH_REMATCH[4]}"
      case "$us" in "~/"*) us="$HOME/${us#"~/"}" ;; "~"*) us="" ;; esac
      if [ -n "$us" ] && up_script_ok "$us" &&
         [[ "$uf" != -* ]] && [[ "/$uf/" != */../* ]] && [[ "/$uf/" != */./* ]] &&
         { [ -z "$up" ] || [[ "$up" =~ $UPPROJ ]]; } &&
         ( cd "$CWD" 2>/dev/null && bash "$UPS" --check "$uf" ) >/dev/null 2>&1; then
        exit 0
      fi
    fi
    UPHINT="$(UC="$UC" UPS="$UPS" CWD="$CWD" python3 -I "$HERE/pb-upload-hint.py" 2>/dev/null)"
    [ -n "$UPHINT" ] || UPHINT="pb-upload.sh did not run quietly: the command is not the one quiet form. Run exactly this, alone: bash $UPS <picture in .podbay/shots/ with a plain name> [<group>/<project>]"
    block "$UPHINT"
  fi
fi
[ -z "$GH_ASK" ] || ask_person "$GH_ASK"
CMDW='(^|[[:space:];&|(`])'
GL="${CMDW}([^[:space:]]*/)?glab[[:space:]]"
if printf '%s' "$J" | grep -Eq "$GL" && printf '%s' "$J" | grep -Eq '(^|[[:space:]])--attach([[:space:]=]|$)'; then ask_upload; fi
if printf '%s' "$J" | grep -Eq "${GL}([^;&|]*[[:space:]])?release[[:space:]]+(upload|create)([[:space:]]|$)"; then ask_upload; fi
if printf '%s' "$J" | grep -Eq "(${GL}([^;&|]*[[:space:]])?api|${CMDW}([^[:space:]]*/)?curl)[[:space:]]" &&
   printf '%s' "$J" | grep -Eq '/(uploads|wikis/attachments)/?([?[:space:]"'"'"'>&;|)]|$)'; then
  ask_upload
fi
# curl with a form or POST to a GitLab API URL whose path uses a shell variable: the endpoint cannot be read.
if printf '%s' "$J" | grep -Eq "${CMDW}([^[:space:]]*/)?curl[[:space:]]" && printf '%s' "$J" | grep -Eq '/api/v4/[^[:space:]]*\$' &&
   printf '%s' "$J" | grep -Eq '(^|[[:space:]])(-[A-Za-z]*F|--form|--data[a-z-]*|-d)([[:space:]=]|[^[:space:]-])|(-X|--request)[[:space:]=]*(POST|post)'; then
  ask_upload
fi
exit 0
