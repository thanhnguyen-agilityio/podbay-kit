#!/bin/bash
# Feeds sample hook payloads to pb-guard.sh and asserts allow (exit 0) or block (exit 2).
# Usage: test-pb-guard.sh [scratch-dir]   (default: a fresh mktemp dir, removed afterwards)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
GUARD="$HERE/pb-guard.sh"
if [ -n "${1:-}" ]; then D="$1"; mkdir -p "$D"; else D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT; fi
# A throwaway repo stands in for the one repo allowed to push to main (env PB_KIT_REPO).
mkdir -p "$D/kitrepo/sub" && KITREPO="$(cd "$D/kitrepo" && pwd -P)"
export PB_KIT_REPO="$KITREPO"
UNSET_KIT=0

printf '## What\nFix the copy label.\n' > "$D/clean.md"
printf 'token: "%s"\n' "glpat-""abcdefghijklmnopqrstuv" > "$D/secret.md"

# A fake glab first on PATH answers `glab mr view <n> --output json` with a fixed target branch.
mkdir -p "$D/bin"
cat > "$D/bin/glab" <<'FAKE'
#!/bin/bash
if [ "$1 $2" = "label list" ]; then
  case "$*" in *other/fail*) exit 1 ;; esac
  echo '[{"name":"bug"},{"name":"P3"},{"name":"area:network"},{"name":"agent-ready"},{"name":"pb::needs-advisor"},{"name":"Do Not Merge"},{"name":"human-reviewed"},{"name":"In Process"},{"name":"In Review"},{"name":"On Dev"},{"name":"source::support"},{"name":"Needs Info"},{"name":"reporter-notified"},{"name":"Feature request"}]'; exit 0
fi
[ "$1 $2" = "mr view" ] || exit 1
case "${3#!}" in
  4) t=main ;; 5) t=release/2026.11.13 ;; 6) t=feat/switch-account ;; 8) t=master ;; 10) t=develop ;; 11) t=fix/other-worker ;; 12) t=feature/x ;; 15) t=int/ui-polish ;; 16) t=int/issue-7-x ;; 13) t=feat/issue-41-slice-1 ;; 14) t=feature/issue-7-x ;;
  9) echo '{"iid":9}'; exit 0 ;; *) echo "not found" >&2; exit 1 ;;
esac
printf '{"iid":%s,"target_branch":"%s"}\n' "${3#!}" "$t"
FAKE
chmod +x "$D/bin/glab"
export PATH="$D/bin:$PATH"

pass=0; fail=0
# Free disk seen by the guard; per-case overrides below. Keeps the suite independent of this machine's disk.
export PB_GUARD_TEST=1 PB_FREE_GB_OVERRIDE=100
MSG_RE=""   # when set, a block must print a message matching this regex
# check <allow|block> <label> <command> [tool]
check() {
  local want="$1" label="$2" cmd="$3" tool="${4:-Bash}" payload rc err
  payload="$(CMD="$cmd" TOOL="$tool" python3 -c '
import json, os
ti = {"command": os.environ["CMD"]} if os.environ["TOOL"] == "Bash" else {"file_path": "/etc/hosts", "paths": ["/etc/hosts"]}
d = {"tool_name": os.environ["TOOL"], "tool_input": ti, "cwd": os.environ.get("CWDX") or "/tmp"}
if os.environ.get("PERM"): d["permission_mode"] = os.environ["PERM"]
print(json.dumps(d))')"
  if [ "$UNSET_KIT" = 1 ]; then err="$(printf '%s' "$payload" | env -u PB_KIT_REPO "$GUARD" 2>&1 >"$D/stdout")"; rc=$?
  else err="$(printf '%s' "$payload" | "$GUARD" 2>&1 >"$D/stdout")"; rc=$?; fi
  local got=allow; [ $rc -eq 2 ] && got=block
  [ $rc -eq 0 ] && [ -s "$D/stdout" ] && got=allow-with-stdout
  [ $rc -eq 0 ] && grep -q '"permissionDecision": *"ask"' "$D/stdout" && python3 -m json.tool "$D/stdout" >/dev/null 2>&1 && got=ask
  [ $rc -ne 0 ] && [ $rc -ne 2 ] && got="exit$rc"
  if [ "$got" = block ] && [ -n "$MSG_RE" ] && ! printf '%s' "$err" | grep -Eq -- "$MSG_RE"; then got="block-without-/$MSG_RE/"; fi
  if [ "$got" = "$want" ]; then pass=$((pass+1)); printf 'ok    %-5s %s\n' "$want" "$label"
  else fail=$((fail+1)); printf 'FAIL  want %s got %s: %s\n' "$want" "$got" "$label"; fi
  if [ "$got" = block ] && [ -n "$err" ]; then printf '        -> %s\n' "$(printf '%s' "$err" | head -c 160 | head -1)"; fi
}

# Case 1 (0.19.1): the upload that waited 10.5 hours in auto mode for a prompt nobody saw. Skill text named an older
# cache version and a ~/ path; the hook ran from a newer version. A fake cache in a fake home; a made-up user's checkout.
FH="$(cd "$D" && pwd -P)/home"; FC="$FH/.claude/plugins/cache/podbay-kit/podbay"
mkdir -p "$FC/0.19.0" "$FC/0.18.0" "$FC/0.14.0/scripts" "$FC/0.13.0/scripts" "$FC/dev/scripts"
cp -R "$HERE" "$FC/0.19.0/scripts"; cp -R "$HERE" "$FC/0.18.0/scripts"
cp "$HERE/pb-upload.sh" "$FC/0.14.0/scripts/pb-upload.sh"; printf '# an older script\n' >> "$FC/0.14.0/scripts/pb-upload.sh"
ln -s "$FC/0.19.0/scripts/pb-upload.sh" "$FC/0.13.0/scripts/pb-upload.sh"; cp "$HERE/pb-upload.sh" "$FC/dev/scripts/pb-upload.sh"
PR="$FH/myprojects/src-06/podbay"; mkdir -p "$PR/.podbay/shots/383"; git -C "$PR" init -q 2>/dev/null
printf '\211PNG\r\n\032\n0000\000\000\000\000IEND\256B`\202' > "$PR/.podbay/shots/383/repo-account-menu-dark.png"
G19="$FC/0.19.0/scripts/pb-guard.sh"; U19="$FC/0.19.0/scripts/pb-upload.sh"
CASE1="bash ~/.claude/plugins/cache/podbay-kit/podbay/0.18.0/scripts/pb-upload.sh $PR/.podbay/shots/383/repo-account-menu-dark.png"
PERM=auto GUARD="$G19" HOME="$FH" CWDX="$PR" check allow "case 1: last night's command (~/ path, older version folder, absolute picture) passes quietly" "$CASE1"
GUARD="$G19" HOME="$FH" CWDX="$PR" check allow "upload: ~/ path to this version's script" "bash ~/.claude/plugins/cache/podbay-kit/podbay/0.19.0/scripts/pb-upload.sh .podbay/shots/383/repo-account-menu-dark.png"
GUARD="$G19" HOME="$FH" CWDX="$PR" check allow "upload: absolute path to another version folder with the same script" "bash $FC/0.18.0/scripts/pb-upload.sh .podbay/shots/383/repo-account-menu-dark.png group/project"
MSG_RE="not this plugin's pb-upload\.sh.*Run exactly this, alone: bash $U19 "
GUARD="$G19" HOME="$FH" CWDX="$PR" check block "upload: a version folder whose script differs is blocked with this version's command" "bash $FC/0.14.0/scripts/pb-upload.sh .podbay/shots/383/repo-account-menu-dark.png"
GUARD="$G19" HOME="$FH" CWDX="$PR" check block "upload: a version folder whose script is a link is blocked" "bash $FC/0.13.0/scripts/pb-upload.sh .podbay/shots/383/repo-account-menu-dark.png"
GUARD="$G19" HOME="$FH" CWDX="$PR" check block "upload: a folder that is not a version is blocked" "bash $FC/dev/scripts/pb-upload.sh .podbay/shots/383/repo-account-menu-dark.png"
GUARD="$G19" HOME="$FH" CWDX="$PR" check block "upload: ~user/ is not the home folder" "bash ~nobody/.claude/plugins/cache/podbay-kit/podbay/0.19.0/scripts/pb-upload.sh .podbay/shots/383/repo-account-menu-dark.png"
MSG_RE=""

check allow "cargo test --locked" "cargo test --locked"
check block "cargo fmt" "cargo fmt"
check block "cargo fmt in a chain" "cd x && cargo fmt --all"
check block "rustfmt" "rustfmt src/main.rs"
check allow "cargo clippy" "cargo clippy --all-targets -- -D warnings"
check allow "push feature branch" "git push -u origin fix/issue-3-copy-label"
check block "push origin main" "git push origin main"
check block "push HEAD:main" "git push origin HEAD:main"
check block "push -u origin main" "git push -u origin main"
check block "push master" "git push origin master"
check block "push --force" "git push --force origin fix/x"
check block "push -f" "git push -f origin fix/x"
check block "push --force-with-lease" "git push --force-with-lease origin fix/x"
check block "push +refspec" "git push origin +fix/x"
check block "compound push to main" "git status && git push origin main"
check block "kit -C then real push to main" "git -C $KITREPO push origin HEAD:main && git push origin HEAD:main"
check allow "kit repo push via -C" "git -C $KITREPO push origin HEAD:main"
check allow "kit repo push via -C sub/.." "git -C $KITREPO/sub/.. push origin HEAD:main"
check allow "kit repo push via cd" "cd $KITREPO && git push origin HEAD:main"
check block "kit -C but force" "git -C $KITREPO push --force origin HEAD:main"
UNSET_KIT=1
check block "PB_KIT_REPO unset: -C repo push to main" "git -C $KITREPO push origin HEAD:main"
check block "PB_KIT_REPO unset: cd then push to main" "cd $KITREPO && git push origin HEAD:main"
UNSET_KIT=0
# Opt-in by origin URL: a checkout whose origin URL equals the origin URL of the repo at PB_KIT_REPO may push main.
mkrepo() { mkdir -p "$D/$1" && git -C "$D/$1" init -q -b main && { [ -z "${2:-}" ] || git -C "$D/$1" remote add origin "$2"; }; cd "$D/$1" && pwd -P; }
NOTES_URL="git@example.com:team/notes.git"
git -C "$KITREPO" init -q -b main && git -C "$KITREPO" remote add origin "$NOTES_URL"
WS2="$(mkrepo ws2 "$NOTES_URL")"
WS2B="$(mkrepo ws2b "git@example.com:team/notes")"
WS3="$(mkrepo ws3 "git@example.com:team/other.git")"
WS4="$(mkrepo ws4)"
WS5="$(mkrepo ws5 "git@evil.example.net:team/notes.git")"
WS6="$(mkrepo ws6 "git@example.com:team/podbay-notes.git")"
check allow "same origin URL: -C push to main" "git -C $WS2 push origin HEAD:main"
check allow "same origin URL: cd then push main" "cd $WS2 && git push origin main"
check allow "same origin URL: bare push on main" "cd $WS2 && git push"
check allow "same origin URL without .git" "git -C $WS2B push origin HEAD:main"
check block "same origin URL but force" "git -C $WS2 push --force origin HEAD:main"
check block "same origin URL but develop" "git -C $WS2 push origin HEAD:develop"
check block "different origin URL (path)" "git -C $WS3 push origin HEAD:main"
check block "different origin URL (host)" "git -C $WS5 push origin HEAD:main"
check block "no origin" "git -C $WS4 push origin HEAD:main"
check block "same-URL checkout, other repo pushed in same chain" "git -C $WS2 push origin HEAD:main && git -C $WS3 push origin HEAD:main"
MSG_RE='PB_KIT_REPO.*settings(\.local)?\.json'
check block "block message says how to set PB_KIT_REPO" "git -C $WS3 push origin HEAD:main"
MSG_RE=""
WS7="$(mkrepo ws7 "$NOTES_URL")"; git -C "$WS7" remote add up "git@example.com:team/podbay.git"
WS8="$(mkrepo ws8 "$NOTES_URL")"; git -C "$WS8" config remote.origin.pushurl "git@example.com:team/podbay.git"
WS9="$(mkrepo ws9 "git@example.com:team/notes.git///")"
WS10="$(mkrepo ws10 "git@example.com:team/notes.GIT/")"
WS11="$(mkrepo ws11 "$NOTES_URL")"; git -C "$WS11" config remote.pushDefault up; git -C "$WS11" remote add up "git@example.com:team/podbay.git"
mkdir -p "$WS2/deep/er"
check allow "same origin URL, trailing slashes" "git -C $WS9 push origin HEAD:main"
check allow "same origin URL, .GIT and slash" "git -C $WS10 push origin HEAD:main"
check allow "same origin URL, from a subfolder" "git -C $WS2/deep/er push origin HEAD:main"
check block "URL as the remote" "git -C $WS2 push git@example.com:team/podbay.git HEAD:main"
check block "--repo URL" "git -C $WS2 push --repo=git@example.com:team/podbay.git HEAD:main"
check block "other remote pointing at podbay" "git -C $WS7 push up HEAD:main"
check block "pushurl names podbay" "git -C $WS8 push origin HEAD:main"
check block "-c remote.origin.pushurl" "git -c remote.origin.pushurl=git@example.com:team/podbay.git -C $WS2 push origin HEAD:main"
check block "git config chained before push" "git -C $WS2 config remote.origin.pushurl git@example.com:team/podbay.git && git -C $WS2 push origin HEAD:main"
check block "git remote set-url chained before push" "git -C $WS2 remote set-url origin git@example.com:team/podbay.git && git -C $WS2 push origin HEAD:main"
check block "--git-dir" "cd $WS2 && git --git-dir=$WS3/.git push origin HEAD:main"
check block "GIT_DIR env" "cd $WS2 && GIT_DIR=$WS3/.git git push origin HEAD:main"
check block "two -C" "git -C $WS2 -C $WS3 push origin HEAD:main"
check block "bare push with remote.pushDefault" "cd $WS11 && git push"
check allow "explicit origin beats remote.pushDefault" "cd $WS11 && git push origin HEAD"
check allow "same origin URL, push origin HEAD" "cd $WS2 && git push origin HEAD"
WS12="$(mkrepo ws12 "$NOTES_URL")"; git -C "$WS12" config --add remote.origin.url "git@example.com:team/podbay.git"
WS13="$(mkrepo ws13 "$NOTES_URL")"; git -C "$WS13" config --add remote.origin.pushurl "$NOTES_URL"; git -C "$WS13" config --add remote.origin.pushurl "git@example.com:team/podbay.git"
PURL="git@example.com:team/podbay.git"
check block "second URL on origin (earlier config)" "git -C $WS12 push origin HEAD:main"
check block "second pushurl on origin (earlier config)" "git -C $WS13 push origin HEAD:main"
check block "-uo bundle hides the remote" "git -C $WS2 push -uo origin $PURL HEAD:main"
check block "--push-opt prefix hides the remote" "git -C $WS2 push --push-opt origin $PURL HEAD:main"
check block "-o push option" "git -C $WS2 push -o ci.skip origin HEAD:main"
check block "quoted git config chained" "git 'config' remote.origin.pushurl $PURL && git -C $WS2 push origin HEAD:main"
check block "quoted git remote set-url chained" "\"git\" remote set-url --push origin $PURL && git -C $WS2 push origin HEAD:main"
check block "quoted export GIT_CONFIG_PARAMETERS" "export \"GIT_CONFIG_PARAMETERS\"=\"'remote.origin.pushurl'='$PURL'\"; git -C $WS2 push origin HEAD:main"
check block "--config-env" "V=$PURL git --config-env=remote.origin.pushurl=V -C $WS2 push origin HEAD:main"
check block "HOME= with its own gitconfig" "HOME=/tmp/h git -C $WS2 push origin HEAD:main"
check block "XDG_CONFIG_HOME=" "XDG_CONFIG_HOME=/tmp/h git -C $WS2 push origin HEAD:main"
check block "write .git/config then push" "printf '[remote \"origin\"]\\n\\tpushurl = $PURL\\n' >> $WS2/.git/config && git -C $WS2 push origin HEAD:main"
UNSET_KIT=1
check block "PB_KIT_REPO unset: same origin URL" "git -C $WS2 push origin HEAD:main"
UNSET_KIT=0
# podbay and the kit stay denied even when PB_KIT_REPO names them.
SAVE_KIT="$PB_KIT_REPO"
PODBAY="$(mkrepo pb1 "git@example.com:team/podbay.git")"; PODBAY2="$(mkrepo pb2 "git@example.com:team/podbay.git")"
KITCO="$(mkrepo kit1 "https://example.com/team/podbay-kit.git")"; KITCO2="$(mkrepo kit2 "https://example.com/team/podbay-kit.git")"
export PB_KIT_REPO="$PODBAY"
check block "podbay: PB_KIT_REPO itself" "git -C $PODBAY push origin HEAD:main"
check block "podbay: same origin URL" "git -C $PODBAY2 push origin HEAD:main"
export PB_KIT_REPO="$KITCO"
check block "kit: PB_KIT_REPO itself" "git -C $KITCO push origin HEAD:main"
check block "kit: same origin URL" "git -C $KITCO2 push origin HEAD:main"
WS6B="$(mkrepo ws6b "git@example.com:team/podbay-notes.git")"
export PB_KIT_REPO="$WS6"
check allow "a repo named podbay-notes is not podbay" "git -C $WS6B push origin HEAD:main"
export PB_KIT_REPO="$SAVE_KIT"
check block "-C other repo main" "git -C /tmp push origin HEAD:main"
check block "glab mr merge" "glab mr merge 4 -R group/project"
check block "glab mr approve" "glab mr approve 4"
check allow "merge into an epic branch (feat/*), pinned with --sha" "glab mr merge 6 -R group/project --sha abc1234"
check allow "merge into a feature integration branch (feature/*), --sha=" "glab mr merge 12 -R group/project --sha=abc1234"
check block "merge into an epic branch without --sha" "glab mr merge 6 -R group/project"
MSG_RE="pb-merge-check"
check block "the no --sha message points to pb-merge-check" "glab mr merge 6 -R group/project"
MSG_RE=""
check block "merge into another worker's fix/ branch" "glab mr merge 11 -R group/project --sha abc1234"
check allow "merge into a task-group integration branch (int/*), pinned with --sha" "glab mr merge 15 -R group/project --sha abc1234"
check block "merge into int/* without --sha" "glab mr merge 15 -R group/project"
check block "merge into a ticket branch int/issue-*" "glab mr merge 16 -R group/project --sha abc1234"
check block "merge into a branch that is no epic (5)" "glab mr merge 5 -R group/project --sha abc1234"
check block "merge into a feature ticket branch feat/issue-*" "glab mr merge 13 -R group/project --sha abc1234"
check block "merge into a ticket branch feature/issue-*" "glab mr merge 14 -R group/project --sha abc1234"
MSG_RE="feat/"
check block "the non-epic message names the allowed targets" "glab mr merge 11 -R group/project --sha abc1234"
MSG_RE=""
check block "merge into master" "glab mr merge 8"
check allow "merge into an epic branch" "glab mr merge 6 -R group/project --squash --sha abc1234"
check allow "merge !6 into an epic branch" "glab mr merge !6 --yes --sha abc1234"
check block "merge, target lookup fails" "glab mr merge 7"
check block "merge, no target in answer" "glab mr merge 9"
check block "merge without an MR number" "glab mr merge -R group/project"
check block "approve stays blocked on epic MR" "glab mr approve 6"
check block "allowed merge chained with a main merge" "glab mr merge 6 --sha abc1234 && glab mr merge 4 --sha abc1234"
check block "glab api PUT merge" "glab api -X PUT projects/123/merge_requests/4/merge"
check block "glab api POST approve" "glab api -X POST projects/123/merge_requests/4/approve"
check allow "glab api GET" "glab api projects/123/merge_requests/4"
check allow "mr create, clean file" "glab mr create --title 'Fix label' --description-file $D/clean.md --remove-source-branch --squash-before-merge"
check block "mr create, secret file" "glab mr create --title 'Fix label' --description-file $D/secret.md"
check block "mr create, secret file (=)" "glab mr create --description-file=$D/secret.md"
check block "mr create, missing file" "glab mr create --title x --description-file $D/nope.md"
check block "mr create, variable path" "glab mr create --title x --description-file \$F"
check block "api -F @secret file" "glab api -X POST projects/1/uploads -F file=@$D/secret.md"
check ask   "api -F @clean file (an upload: the person decides)" "glab api -X POST projects/1/uploads -F file=@$D/clean.md"
check block "inline secret in -m" "glab issue note 3 -m 'password=hunter2hunter2'"
check allow "issue note -m fixed" "glab issue note 3 -m \"fixed\""
check allow "issue view" "glab issue view 3 -R group/project --comments"
check allow "Read tool payload" "ignored" Read

printf '\211PNG\r\n\032\n\000\000' > "$D/shot.png"
git init -q -b main "$D/onmain" && git init -q -b fix/x "$D/onbranch"
check ask   "upload png screenshot (the person decides)" "glab api -X POST projects/1/uploads -F file=@$D/shot.png"
check block "bare push while on main" "git -C $D/onmain push"
check block "push origin HEAD while on main" "cd $D/onmain && git push origin HEAD"
check allow "bare push on a branch" "git -C $D/onbranch push"
check allow "push -u origin HEAD on a branch" "git -C $D/onbranch push -u origin HEAD"

# develop and main are the person's for merges (T30, 2026-11-30); nobody pushes to them directly. No release/* branches any more.
git init -q -b develop "$D/ondevelop"
check block "merge into develop (the person merges)" "glab mr merge 10"
MSG_RE="a person merges"
check block "the develop merge block says a person merges" "glab mr merge 10"
MSG_RE=""
check block "push origin develop" "git push origin develop"
check block "push HEAD:develop" "git push origin HEAD:develop"
check block "push HEAD:refs/heads/develop" "git push origin HEAD:refs/heads/develop"
check block "bare push while on develop" "git -C $D/ondevelop push"
check block "kit repo does not unlock develop" "git -C $KITREPO push origin HEAD:develop"
check allow "push a branch named develop-notes" "git push origin develop-notes"
T="$HERE/pb-targets.sh"
if [ -f "$T" ] && ( . "$T"; pb_in_list develop "$PB_NO_PUSH" && pb_in_list develop "$PB_PERSON_MERGES" && pb_in_list main "$PB_PERSON_MERGES" && ! pb_in_list feat/45-x "$PB_PERSON_MERGES" && ! grep -q 'release' "$T" ); then
  pass=$((pass + 1)); echo "ok    pb-targets.sh: develop and main are push-blocked and person-merge, epic branches are not, no release/*"
else fail=$((fail + 1)); echo "FAIL  pb-targets.sh: develop and main are push-blocked and person-merge, epic branches are not, no release/*"; fi
check block "wildcard refspec pushes every branch" "git push origin 'refs/heads/*:refs/heads/*'"
check block "wildcard source refspec" "git push origin 'refs/heads/*'"
check block "matching refspec (:)" "git push origin :"
check allow "delete a feature branch with :name" "git push origin :fix/old"
check block "push option value is not the refspec, on develop" "git -C $D/ondevelop push -o ci.skip origin"
check block "@ pushes the current branch, on develop" "cd $D/ondevelop && git push origin @"
check block "a later HEAD refspec pushes the current branch, on develop" "cd $D/ondevelop && git push origin fix/y HEAD"
check block "a later @ refspec pushes the current branch, on develop" "cd $D/ondevelop && git push origin fix/y @"
check allow "two named feature branches" "cd $D/ondevelop && git push origin fix/y fix/z"
check block "bare push at the end of a subshell, on develop" "(cd $D/ondevelop; git push)"
check block "bare push with an unresolvable -C path" "git -C \$WT push"
check block "heads/develop is develop" "git push origin heads/develop"
check allow "named feature push with an unresolvable -C path" "git -C \$WT push origin fix/y"
check allow "push option on a feature branch" "git -C $D/onbranch push -o ci.skip origin"
# Without pb-targets.sh the guard blocks every push and merge.
mkdir -p "$D/nolist" && cp "$HERE"/pb-guard.sh "$HERE"/publish-check.sh "$HERE"/private-ref-check.sh "$D/nolist/"
G0="$GUARD"; GUARD="$D/nolist/pb-guard.sh"
check block "no pb-targets.sh: a feature push is blocked" "git push origin fix/x"
check block "no pb-targets.sh: a merge into an epic branch is blocked" "glab mr merge 6 --sha abc1234"
GUARD="$G0"

# private references
printf 'Show zero in the tile.\n<!-- pb:worklog -->\n```rust\nlet x: f32 = 1.0;\n```\n' > "$D/f13-issue.md"
printf 'Review artifact finding #15\n' > "$D/pr1.md"
printf 'fn f13_uncommitted_lines_tile_shows_zero() {\n' > "$D/pr2.md"
printf -- '- f13.Q1 Value for zero → "0" (Sam)\n' > "$D/pr3.md"
check allow "issue create, f13 in path only" "glab issue create --title x --description-file $D/f13-issue.md"
check block "review artifact finding #" "glab issue create --title x --description-file $D/pr1.md"
check block "f13_ test name" "glab issue create --title x --description-file $D/pr2.md"
check block "f13.Q1 bullet" "glab issue create --title x --description-file $D/pr3.md"
check block "verify:: label in command" "glab issue update 3 -R group/project --label 'verify::L1'"
check allow "existing labels" "glab issue update 3 -R group/project --label 'P3,bug'"
# Labels (0.10.1): a skill never creates a label; GitLab creates a missing one silently when it is added.
check block "labels that do not exist on the repo" "glab issue update 3 -R group/project --label 'priority::low,type::bug'"
check block "-l with a missing label" "glab issue create -R group/project -t x -l feature --description-file $D/clean.md"
check allow "existing label with a space" "glab mr update 6 -R group/project --label 'Do Not Merge'"
check allow "--label=existing" "glab issue update 3 -R group/project --label=agent-ready"
check block "two --label flags, one missing" "glab issue update 3 -R group/project --label bug --label size:XL"
check allow "unlabel is not a new label" "glab issue update 3 -R group/project --unlabel type::story"
check block "a session never adds the merge-gate label" "glab mr update 6 -R group/project --label human-reviewed"
check block "-l joined to a missing label" "glab issue update 3 -R group/project -lfeature"
check block "-l= with a missing label" "glab issue update 3 -R group/project -l=feature"
check block "api --field=labels= missing" "glab api -X PUT projects/1/issues/3 --field=labels=type::story"
check block "api -flabels= missing" "glab api -X PUT projects/1/issues/3 -flabels=type::story"
check block "api add_labels in the query string" "glab api -X PUT 'projects/1/issues/3?add_labels=type::story'"
check block "label list unreadable" "glab issue update 3 -R other/fail --label bug"
check block "glab label create" "glab label create -R group/project --name foo --color '#ffffff'"
check block "glab label delete" "glab label delete foo -R group/project"
check block "glab label edit" "glab label edit foo -R group/project --name bar"
check block "api POST to labels" "glab api -X POST projects/1/labels -f name=foo -f color=#ffffff"
check allow "api GET labels" "glab api projects/1/labels"
check block "api add_labels with a missing label" "glab api -X PUT projects/1/issues/3 -f add_labels=type::story"
check allow "api add_labels with an existing label" "glab api -X PUT projects/1/issues/3 -R group/project -f add_labels=bug"
# Ticket status (0.10.2): moving an issue between the existing status labels and assigning it must pass.
check allow "status: In Process and assignee" "glab issue update 12 -R group/project --unlabel 'In Review,On Dev' --label 'In Process' --assignee '+someone'"
check allow "status: In Process -> In Review" "glab issue update 12 -R group/project --unlabel 'In Process' --label 'In Review'"
check allow "status: In Review -> On Dev" "glab issue update 12 -R group/project --unlabel 'In Review' --label 'On Dev'"
check block "status: a misspelt status label" "glab issue update 12 -R group/project --label 'In Progress'"
check allow "status: the On Dev command as written" "glab issue update 12 -R group/project --unlabel 'In Process,In Review' --label 'On Dev'"
check allow "status: list On Dev issues" "glab issue list -R group/project --label 'On Dev' --per-page 100"
# Outside reports (0.10.3)
check allow "outside: new report with source and type" "glab issue update 12 -R group/project --label 'source::support,Feature request'"
check allow "outside: Needs Info" "glab issue update 12 -R group/project --label 'Needs Info'"
check allow "outside: reporter-notified" "glab issue update 12 -R group/project --label reporter-notified"
check block "outside: source label that does not exist yet" "glab issue update 12 -R group/project --label 'source::client'"
check allow "outside: resolution comment from a file" "glab issue note 12 -R group/project -m \"\$(cat $D/clean.md)\""
printf 'Thanks, this is fixed.\nSee gate 1 in .podbay/triage/x.md\n' > "$D/private-note.md"
check block "note text from \$(cat file) is scanned for secrets" "glab issue note 12 -R group/project -m \"\$(cat $D/secret.md)\""
check block "note text from \$(cat file) is scanned for private references" "glab issue note 12 -R group/project -m \"\$(cat '$D/private-note.md')\""
check block "note text from \$(cat two files)" "glab issue note 12 -R group/project -m \"\$(cat $D/clean.md $D/secret.md)\""
check block "note text from \$(< file)" "glab issue note 12 -R group/project -m \"\$(< $D/secret.md)\""
check block "note text from \$(head file)" "glab issue note 12 -R group/project -m \"\$(head $D/secret.md)\""
check block "note text from backticks" "glab issue note 12 -R group/project -m \"\`cat $D/secret.md\`\""
check allow "\$( outside a publishing command is not touched" "echo \"\$(cat $D/secret.md)\" > /dev/null"
check block "note text from a variable set earlier" "X=\"\$(cat $D/secret.md)\"; glab issue note 12 -R group/project -m \"\$X\""
check block "description from a variable" "glab issue update 12 -R group/project --description \"\${BODY}\""
check block "title from a variable" "glab mr create -R group/project --title \"\$T\" --description-file $D/clean.md"
# Uploads (0.10.4): an upload to GitLab always goes to the person's permission prompt ("ask"), never auto-allowed.
printf 'PNG' > "$D/shot.png"; printf 'PRIVATE-TOKEN: x' > "$D/hdr"
check ask   "upload: glab api POST to uploads" "glab api -X POST projects/1/uploads -F file=@$D/shot.png"
check ask   "upload: curl fallback to uploads" "curl -sf -H @$D/hdr -F file=@$D/shot.png https://gitlab.example.com/api/v4/projects/1/uploads"
check ask   "upload: note with --attach" "glab mr note 6 -R group/project -m \"\$(cat $D/clean.md)\" --attach $D/shot.png"
check ask   "upload: issue update with --attach" "glab issue update 12 -R group/project --attach $D/shot.png"
check block "upload with a secret in the text is still blocked" "glab mr note 6 -R group/project -m \"\$(cat $D/secret.md)\" --attach $D/shot.png"
check allow "not an upload: reading a file named uploads" "cat uploads/readme.txt"
check ask   "upload: curl over several lines" "curl -sf -H @$D/hdr \\
  -F file=@$D/shot.png \\
  https://gitlab.example.com/api/v4/projects/1/uploads"
check ask   "upload: & in the URL" "curl -sf -F file=@$D/shot.png 'https://gitlab.example.com/api/v4/projects/1/uploads?a=1&b=2'"
check ask   "upload: curl by full path" "/usr/bin/curl -sf -F file=@$D/shot.png https://gitlab.example.com/api/v4/projects/1/uploads"
check ask   "upload: trailing slash" "curl -sf -F file=@$D/shot.png https://gitlab.example.com/api/v4/projects/1/uploads/"
check ask   "upload: output redirected" "curl -sf -F file=@$D/shot.png https://gitlab.example.com/api/v4/projects/1/uploads>$D/out.json"
check ask   "upload: release asset" "glab release upload v1.2.3 $D/shot.png -R group/project"
check ask   "upload: release create with files" "glab release create v1.2.3 $D/shot.png -R group/project"
check ask   "upload: wiki attachment" "glab api projects/1/wikis/attachments --form file=@$D/shot.png"
check block "upload with a secret file is blocked, not asked" "glab api -X POST projects/1/uploads -F file=@$D/secret.md"
check ask   "any call to uploads asks, whatever the flags (a GET too)" "glab api projects/1/uploads"
check allow "not an upload: curl download" "curl -sf -o $D/x.png https://gitlab.example.com/uploads/abc/x.png"
check allow "not an upload: text that names /uploads" "glab mr note 6 -R group/project -m 'see the uploads page'"
check ask   "upload: Chrome file upload tool" "x" mcp__claude-in-chrome__file_upload
PERM=bypassPermissions check block "upload in bypass mode is blocked (no prompt there)" "glab api -X POST projects/1/uploads -F file=@$D/shot.png"
PERM=bypassPermissions check block "Chrome upload in bypass mode is blocked" "x" mcp__claude-in-chrome__file_upload
check ask   "upload: curl with combined short flags" "curl -sF file=@$D/shot.png https://gitlab.example.com/api/v4/projects/1/uploads"
check ask   "upload: command ends in a backslash" "curl -F file=@$D/shot.png https://gitlab.example.com/api/v4/projects/1/uploads \\"
check ask   "upload: glab by full path" "/opt/homebrew/bin/glab api projects/1/uploads -F file=@$D/shot.png"
check ask   "upload: endpoint hidden in a variable" "X=uploads; curl -F file=@$D/shot.png https://gitlab.example.com/api/v4/projects/1/\$X"
check allow "not an upload: curl -f GET of an API page" "curl -f https://gitlab.example.com/api/v4/projects/1/issues"
check ask   "upload: Chrome upload_image tool" "x" mcp__claude-in-chrome__upload_image
check allow "another non-Bash tool stays silent" "x" Write
PERM=dontAsk check block "upload in dontAsk mode is blocked" "glab api -X POST projects/1/uploads -F file=@$D/shot.png"
PERM=madeUpMode check block "upload in an unknown mode is blocked" "glab api -X POST projects/1/uploads -F file=@$D/shot.png"
PERM=acceptEdits check ask   "upload in acceptEdits mode asks" "glab api -X POST projects/1/uploads -F file=@$D/shot.png"
check ask   "upload: Chrome tool under another server prefix" "x" mcp__Claude_in_Chrome__file_upload
check ask   "upload: built-in browser upload tool" "x" mcp__Claude_Browser__file_upload
check ask   "accepted false ask: release create without files" "glab release create v1.2.3 --notes x -R group/project"
PERM=auto check ask   "upload in auto mode asks (the docs: the classifier does not decide a hook's ask)" "glab api -X POST projects/1/uploads -F file=@$D/shot.png"
PERM=plan check ask   "upload in plan mode asks" "glab api -X POST projects/1/uploads -F file=@$D/shot.png"
PERM=default check ask   "upload in default mode asks" "glab api -X POST projects/1/uploads -F file=@$D/shot.png"
check allow "release closes a leftover issue" "glab issue close 12 -R group/project"

# pb-upload.sh (0.14.0): the plugin's own script, in its exact form, is the one quiet upload route. Any other command that
# names the script asks (blocks where no prompt can show); any command that names the token file is blocked.
UPS="$HERE/pb-upload.sh"
UR="$D/up"; mkdir -p "$UR/.podbay" "$UR/sub"; git -C "$UR" init -q 2>/dev/null
printf '\211PNG\r\n\032\n0000\000\000\000\000IEND\256B`\202' > "$UR/.podbay/shot.png"; cp "$UR/.podbay/shot.png" "$UR/outside.png"
printf 'text' > "$UR/.podbay/note.txt"; ln -s ../outside.png "$UR/.podbay/link.png"
cp "$UPS" "$D/pb-upload.sh" 2>/dev/null
export CWDX="$UR"
check allow "pb-upload: exact form, one picture" "bash $UPS .podbay/shot.png"
check allow "pb-upload: exact form, absolute picture path" "bash $UPS $UR/.podbay/shot.png"
check allow "pb-upload: exact form with a numeric project" "bash $UPS .podbay/shot.png 42"
check allow "pb-upload: exact form with a project path" "bash $UPS .podbay/shot.png group/sub-name.x"
PERM=bypassPermissions check allow "pb-upload: exact form needs no prompt in bypass mode" "bash $UPS .podbay/shot.png"
PERM=dontAsk check allow "pb-upload: exact form in dontAsk mode" "bash $UPS .podbay/shot.png"
check block "pb-upload: picture outside .podbay/" "bash $UPS outside.png"
check block "pb-upload: symlink picture" "bash $UPS .podbay/link.png"
check block "pb-upload: not a picture type" "bash $UPS .podbay/note.txt"
check block "pb-upload: file does not exist" "bash $UPS .podbay/none.png"
check block "pb-upload: dot-dot path" "bash $UPS .podbay/../outside.png"
check block "pb-upload: leading-dash file" "bash $UPS --check"
check block "pb-upload: --check as the first word after the script" "bash $UPS --check .podbay/shot.png"
check block "pb-upload: leading-dash project" "bash $UPS .podbay/shot.png -x"
check block "pb-upload: project with dot-dot" "bash $UPS .podbay/shot.png ../x/y"
check block "pb-upload: no file" "bash $UPS"
check block "pb-upload: two files and a project" "bash $UPS .podbay/shot.png 42 7"
check block "pb-upload: copy of the script" "bash $D/pb-upload.sh .podbay/shot.png"
check block "pb-upload: relative script path" "bash scripts/pb-upload.sh .podbay/shot.png"
check block "pb-upload: quoted script path" "bash \"$UPS\" .podbay/shot.png"
check block "pb-upload: quoted picture" "bash $UPS '.podbay/shot.png'"
check block "pb-upload: double space" "bash $UPS  .podbay/shot.png"
check block "pb-upload: tab separator" "bash $UPS	.podbay/shot.png"
check block "pb-upload: bash option" "bash -x $UPS .podbay/shot.png"
check block "pb-upload: sh instead of bash" "sh $UPS .podbay/shot.png"
check block "pb-upload: executed directly" "$UPS .podbay/shot.png"
check block "pb-upload: env prefix" "HOME=/tmp bash $UPS .podbay/shot.png"
check block "pb-upload: PATH prefix" "PATH=/tmp:\$PATH bash $UPS .podbay/shot.png"
check block "pb-upload: cd first" "cd sub && bash $UPS ../.podbay/shot.png"
check block "pb-upload: second command after ;" "bash $UPS .podbay/shot.png; echo done"
check block "pb-upload: second command after &&" "bash $UPS .podbay/shot.png && echo done"
check block "pb-upload: piped" "bash $UPS .podbay/shot.png | cat"
check block "pb-upload: redirected" "bash $UPS .podbay/shot.png > $D/out"
check block "pb-upload: background" "bash $UPS .podbay/shot.png &"
check block "pb-upload: second command on a new line" "bash $UPS .podbay/shot.png
echo done"
check block "pb-upload: command substitution in the file" "bash $UPS \$(echo .podbay/shot.png)"
check block "pb-upload: variable in the file" "F=.podbay/shot.png; bash $UPS \$F"
check block "pb-upload: sh -c wrapper" "sh -c 'bash $UPS .podbay/shot.png'"
check block "pb-upload: bash -c wrapper" "bash -c \"bash $UPS .podbay/shot.png\""
check block "pb-upload: xargs" "echo .podbay/shot.png | xargs bash $UPS"
check block "pb-upload: eval" "eval \"bash $UPS .podbay/shot.png\""
check block "pb-upload: script path built from a variable" "S=$UPS; bash \$S .podbay/shot.png"
check allow "pb-upload: script name in another command" "cat $UPS"
check block "pb-upload: glob in the picture name" "bash $UPS .podbay/*.png"
PERM=bypassPermissions check block "pb-upload: a copy in bypass mode is blocked" "bash $D/pb-upload.sh .podbay/shot.png"
PERM=bypassPermissions check block "pb-upload: a bad file in bypass mode is blocked" "bash $UPS outside.png"
URP="$(cd "$UR" && pwd -P)"; OTP="$(cd "$D" && pwd -P)/other"
# 0.19.1: a command that runs pb-upload.sh outside the one quiet form is blocked, never asked (auto mode has nobody at
# the prompt), and the message says which condition failed and gives the exact command, with a copy step when needed.
MSG_RE="Run exactly this, alone: bash $UPS "
PERM=auto check block "pb-upload: a near miss in auto mode is blocked, not asked" "bash $UPS  .podbay/shot.png"
MSG_RE="outside <repo>/\.podbay/.*mkdir -p $URP/\.podbay/shots.*cp $URP/outside\.png $URP/\.podbay/shots/outside\.png.*Run exactly this, alone: bash $UPS $URP/\.podbay/shots/outside\.png"
PERM=auto check block "pb-upload: picture outside .podbay/: copy step, then the exact command" "bash $UPS outside.png"
OT="$D/other"; mkdir -p "$OT/.podbay"; git -C "$OT" init -q 2>/dev/null; cp "$UR/.podbay/shot.png" "$OT/.podbay/from-notes.png"
MSG_RE="outside <repo>/\.podbay/.*cp $OTP/\.podbay/from-notes\.png $URP/\.podbay/shots/from-notes\.png"
check block "pb-upload: picture in another checkout's .podbay/" "bash $UPS $OT/.podbay/from-notes.png"
cp "$UR/.podbay/shot.png" "$UR/.podbay/Screenshot 2026-12-15 at 10.15.png"
MSG_RE="quotes.*cp '$URP/\.podbay/Screenshot 2026-12-15 at 10\.15\.png' $URP/\.podbay/shots/Screenshot-2026-12-15-at-10\.15\.png.*Run exactly this, alone: bash $UPS $URP/\.podbay/shots/Screenshot-2026-12-15-at-10\.15\.png"
check block "pb-upload: a file name with spaces gets a copy to a plain name" "bash $UPS \".podbay/Screenshot 2026-12-15 at 10.15.png\""
MSG_RE="a comment.*Run exactly this, alone: bash $UPS \.podbay/shot\.png group/project"
check block "pb-upload: trailing comment" "bash $UPS .podbay/shot.png group/project # the menu"
MSG_RE="a redirect.*Run exactly this, alone: bash $UPS \.podbay/shot\.png"
check block "pb-upload: trailing redirect" "bash $UPS .podbay/shot.png > $D/out.md"
printf '\211PNG\r\n\032\n0000\000\000\000\000IEND\256B`\202secret text' > "$UR/.podbay/poly.png"
MSG_RE="not a picture.*sips -s format png $URP/\.podbay/poly\.png --out $URP/\.podbay/shots/poly\.png.*Run exactly this, alone: bash $UPS $URP/\.podbay/shots/poly\.png"
check block "pb-upload: data after the PNG end: re-save step, then the exact command" "bash $UPS .podbay/poly.png"
MSG_RE="inside another command.*Run exactly this, alone: bash $UPS \.podbay/shot\.png"
check block "pb-upload: sh -c wrapper names the reason" "sh -c 'bash $UPS .podbay/shot.png'"
MSG_RE="starts with sh.*Run exactly this, alone: bash $UPS \.podbay/shot\.png"
check block "pb-upload: sh instead of bash names the reason" "sh $UPS .podbay/shot.png"
MSG_RE="Run exactly this, alone: bash $UPS <picture"
check block "pb-upload: no picture: the command shows where it goes" "bash $UPS"
MSG_RE=""
check allow "pb-upload: reading the script" "grep -n check $UPS"
check block "pb-upload: writing over the script is not a read" "cat $D/x > $UPS"
MSG_RE="it is chained or piped.*Run pb-upload\.sh alone"
check block "pb-upload: the chain block names the reason" "bash $UPS .podbay/shot.png; echo done"
MSG_RE="a \\\$ variable or command substitution.*Run pb-upload\.sh alone"
check block "pb-upload: the \$ block names the reason" "bash $UPS \$F"
MSG_RE=""
check block "token file: cat" "cat ~/.config/pb-upload-token"
check block "token file: absolute path" "cat $HOME/.config/pb-upload-token"
check block "token file: curl header from it" "curl -H @\$HOME/.config/pb-upload-token https://gitlab.example.com/api/v4/projects/1"
check block "token file: copy" "cp ~/.config/pb-upload-token $D/t"
check block "token file: listing" "ls -l ~/.config/pb-upload-token"
check block "token file: inside a script text" "bash -c 'T=\$(cat ~/.config/pb-upload-token); echo \$T'"
check block "token file: exact upload form plus the token" "bash $UPS .podbay/shot.png ~/.config/pb-upload-token"
check block "host file: rewrite (the token would go to that host)" "printf 'evil.example\n' > ~/.config/pb-upload-host"
check block "host file: absolute path" "echo x > $HOME/.config/pb-upload-host"
check block "host file: listing" "ls -l ~/.config/pb-upload-host"
printf '\211PNG\r\n\032\n0000\000\000\000\000IEND\256B`\202secret text' > "$UR/.podbay/poly.png"
check block "pb-upload: picture with data appended after the trailer" "bash $UPS .podbay/poly.png"
# 0.14.6: pb-upload.sh in a loop, chain, pipe or with a $ is blocked (not asked), with the one form to copy.
mkdir -p "$UR/.podbay/shots"; cp "$UR/.podbay/shot.png" "$UR/.podbay/shots/a.png"
check allow "pb-upload: exact form, picture in .podbay/shots/ with a project" "bash $UPS .podbay/shots/a.png group/project"
MSG_RE="Run pb-upload\.sh alone, one file per command, literal path: bash $UPS \.podbay/shots/"
check block "pb-upload: for loop" "for f in .podbay/shots/a.png .podbay/shot.png; do bash $UPS \$f; done"
check block "pb-upload: for loop over lines, no ;" "for f in .podbay/shots/a.png
do bash $UPS .podbay/shots/a.png
done"
check block "pb-upload: while loop" "while read f
do bash $UPS .podbay/shots/a.png
done"
check block "pb-upload: ; chain" "bash $UPS .podbay/shots/a.png; bash $UPS .podbay/shot.png"
check block "pb-upload: && chain" "bash $UPS .podbay/shots/a.png && bash $UPS .podbay/shot.png"
check block "pb-upload: || chain" "bash $UPS .podbay/shots/a.png || echo failed"
check block "pb-upload: pipe" "ls .podbay/shots/a.png | bash $UPS .podbay/shots/a.png"
check block "pb-upload: \$S/ variable script path" "bash \$S/pb-upload.sh .podbay/shots/a.png"
check block "pb-upload: \$(...) substitution" "bash $UPS \$(ls .podbay/shots/a.png)"
check block "pb-upload: backtick substitution" "bash $UPS \`ls .podbay/shots/a.png\`"
check block "pb-upload: \${VAR} in the project" "bash $UPS .podbay/shots/a.png \${PROJ}"
PERM=bypassPermissions check block "pb-upload: chain in bypass mode is blocked with the copy form" "bash $UPS .podbay/shots/a.png; echo done"
# 0.15.2: a command that names the script is never asked about when it has a second line or a cd first; it is blocked
# with the one form to copy, and with the way to write text that only names the script.
MSG_RE="Run pb-upload\.sh alone, one file per command, literal path: bash $UPS \.podbay/shots/"
check block "pb-upload: newline between the script and the picture" "bash $UPS
.podbay/shot.png"
check block "pb-upload: newline before the project" "bash $UPS .podbay/shot.png
42"
check block "pb-upload: a second command after a newline" "bash $UPS .podbay/shot.png
rm -rf $D/nothing"
check block "pb-upload: a second command that looks like a project after a newline" "bash $UPS .podbay/shot.png
group/project"
check block "pb-upload: cd to the checkout first, absolute picture" "cd $UR && bash $UPS $UR/.podbay/shot.png"
check block "pb-upload: cd first, relative script name" "cd $UR && bash pb-upload.sh $UR/.podbay/shot.png"
check block "pb-upload: leading blank line" "
bash $UPS .podbay/shot.png
echo done"
check block "pb-upload: script name split by a line continuation" "bash ${UPS%pb-upload.sh}pb-up\\
load.sh .podbay/shots/a.png"
check block "pb-upload: line continuation between the script and the picture" "bash $UPS \\
.podbay/shot.png"
check block "pb-upload: carriage return as the separator" "bash $UPS$(printf '\r').podbay/shot.png"
check block "pb-upload: carriage return before a second command" "bash $UPS .podbay/shot.png$(printf '\r')echo hi"
check block "pb-upload: form feed as the separator" "bash $UPS$(printf '\f').podbay/shot.png"
check block "pb-upload: vertical tab as the separator" "bash $UPS$(printf '\v').podbay/shot.png"
check allow "pb-upload: two trailing newlines still pass" "bash $UPS .podbay/shot.png

"
MSG_RE="Edit or Write tool"
check block "pb-upload: python heredoc that only writes the script name" "python3 - <<'EOF'
open('tasks.md','a').write('run pb-upload.sh on the picture')
EOF"
check block "pb-upload: python heredoc that runs the script" "python3 - <<'EOF'
import subprocess
subprocess.run(['bash','$UPS','.podbay/shot.png'])
EOF"
check block "pb-upload: bash heredoc that runs the script" "bash <<'EOF'
bash $UPS .podbay/shot.png
EOF"
check block "pb-upload: python -c that runs the script" "python3 -c \"import subprocess; subprocess.run(['bash','$UPS','.podbay/shot.png'])\""
check block "pb-upload: sh -c with a chain" "sh -c 'bash $UPS .podbay/shot.png; echo done'"
check block "pb-upload: eval with a substitution" "eval \"\$(echo bash $UPS .podbay/shot.png)\""
check block "pb-upload: xargs from a pipe" "echo .podbay/shot.png | xargs bash $UPS"
check block "pb-upload: command substitution runs the script" "echo \$(bash $UPS .podbay/shot.png)"
MSG_RE=""
check allow "pb-upload: the exact form with one trailing newline still passes" "bash $UPS .podbay/shot.png
"
MSG_RE="pb-upload-token"
check block "pb-upload: the token block still comes first in a loop" "for f in a; do cat ~/.config/pb-upload-token; bash $UPS \$f; done"
MSG_RE=""
check allow "pb-upload: the kit's own test runner in a pipe is not the upload script" "bash $HERE/test-pb-upload.sh | tail -3"
unset CWDX
check ask   "upload: glab api route still asks beside pb-upload" "glab api -X POST projects/1/uploads -F file=@$D/shot.png"
check ask   "upload: curl route still asks beside pb-upload" "curl -sf -F file=@$D/shot.png https://gitlab.example.com/api/v4/projects/1/uploads"

# disk floor (default 10 GB, env PB_DISK_FLOOR_GB; PB_FREE_GB_OVERRIDE is read only with PB_GUARD_TEST=1)
MSG_RE="10 GB"
PB_FREE_GB_OVERRIDE=3 check block "low disk: cargo test" "cargo test --locked"
PB_FREE_GB_OVERRIDE=3 check block "low disk: cargo build in a chain" "cd /tmp && CARGO_TARGET_DIR=/tmp/t cargo build --locked"
PB_FREE_GB_OVERRIDE=3 check block "low disk: cargo clippy" "cargo clippy --all-targets --locked -- -D warnings"
PB_FREE_GB_OVERRIDE=3 check block "low disk: cargo run" "cargo run --locked"
PB_FREE_GB_OVERRIDE=3 check block "low disk: pb-ci" "bash /x/skills/pb-ci/pb-ci.sh /y/podbay"
MSG_RE="2 GB"
PB_FREE_GB_OVERRIDE=1 PB_DISK_FLOOR_GB=2 check block "low disk: custom floor named" "cargo test --locked"
MSG_RE=""
PB_FREE_GB_OVERRIDE=3 PB_DISK_FLOOR_GB=2 check allow "custom floor under free space" "cargo test --locked"
PB_FREE_GB_OVERRIDE=40 check allow "40 GB free: cargo test" "cargo test --locked"
PB_FREE_GB_OVERRIDE=3 check allow "low disk: cargo --version" "cargo --version"
PB_FREE_GB_OVERRIDE=3 check allow "low disk: git status" "git status"
PB_GUARD_TEST= PB_FREE_GB_OVERRIDE=100 PB_DISK_FLOOR_GB=100000 check block "override ignored outside tests" "cargo test --locked"
PB_FREE_GB_OVERRIDE=3 check allow "low disk: grep for cargo test" "grep -n 'cargo test' README.md"
PB_FREE_GB_OVERRIDE= PB_DISK_FLOOR_GB=100000 check block "real df reading under a huge floor" "cargo test --locked"
PB_FREE_GB_OVERRIDE=3 check block "low disk: env prefix" "env RUST_LOG=debug cargo test --locked"
PB_FREE_GB_OVERRIDE=3 check block "low disk: time prefix" "time cargo build --locked"
PB_FREE_GB_OVERRIDE=3 check block "low disk: cargo check" "cargo check --locked"
PB_FREE_GB_OVERRIDE=3 check allow "low disk: commit message mentions cargo build" "git commit -m \"Make cargo build faster\""
PB_FREE_GB_OVERRIDE=3 check allow "low disk: echo mentions cargo test" "echo please run cargo test"
# Bad values never switch the other rules off.
PB_DISK_FLOOR_GB=7.5 check block "floor 7.5 does not disable the main-push rule" "cargo build; git push origin main"
PB_DISK_FLOOR_GB=10GB check block "floor 10GB does not disable the force-push rule" "cargo build; git push --force origin feat"
PB_FREE_GB_OVERRIDE=abc check block "bad override does not disable the main-push rule" "cargo build; git push origin main"
PB_FREE_GB_OVERRIDE=3 PB_DISK_FLOOR_GB=ten check block "bad floor falls back to 10 GB" "cargo test --locked"
PB_FREE_GB_OVERRIDE=40 PB_DISK_FLOOR_GB=7.5 check allow "bad floor, 40 GB free" "cargo test --locked"
PB_DISK_FLOOR_GB=08 check block "floor 08 (octal trap) keeps the main-push rule" "cargo build; git push origin main"
PB_DISK_FLOOR_GB=09 check block "floor 09 keeps the main-push rule" "cargo build; git push origin main"
PB_FREE_GB_OVERRIDE=08 check block "override 08 keeps the main-push rule" "cargo build; git push origin main"
PB_DISK_FLOOR_GB=99999999999999999999 check block "huge floor keeps the main-push rule" "cargo build; git push origin main"
PB_FREE_GB_OVERRIDE=9 PB_DISK_FLOOR_GB=010 check block "floor 010 means 10, not 8" "cargo test --locked"
PB_FREE_GB_OVERRIDE=3 check block "low disk: quoted prefix value" "RUSTFLAGS=\"-D warnings\" cargo build --locked"
PB_FREE_GB_OVERRIDE=3 check block "low disk: flag before subcommand" "cargo -q build"
PB_FREE_GB_OVERRIDE=3 check block "low disk: --locked before subcommand" "cargo --locked test"
PB_FREE_GB_OVERRIDE=3 check block "low disk: path to cargo" "~/.cargo/bin/cargo test"
PB_FREE_GB_OVERRIDE=3 check block "low disk: nice -n 10" "nice -n 10 cargo test"

PRC="$HERE/private-ref-check.sh"
# direct <want-rc> <label> <file>
direct() {
  "$PRC" "$3" >/dev/null 2>&1; local rc=$?
  if [ "$rc" = "$1" ]; then pass=$((pass+1)); printf 'ok    rc %s %s\n' "$1" "$2"
  else fail=$((fail+1)); printf 'FAIL  want rc %s got %s: %s\n' "$1" "$rc" "$2"; fi
}
direct 0 "private-ref-check clean file" "$D/clean.md"
direct 1 "private-ref-check matching file" "$D/pr3.md"
direct 2 "private-ref-check missing file" "$D/nope.md"
printf -- '- t2.Q1 Keep the card order (Sam)\n' > "$D/pr4.md"
printf 'Covers F-SES-04.\n' > "$D/pr5.md"
printf 'Uses a 2x2 grid, size 12.\n' > "$D/clean2.md"
direct 1 "private-ref-check ticket id" "$D/pr4.md"
direct 1 "private-ref-check feature id" "$D/pr5.md"
direct 0 "private-ref-check no false hit" "$D/clean2.md"
# claude.ai: only a published artifact page (claude.ai/artifact/<id>) may be linked
printf 'Prototype: https://claude.ai/artifact/FPDYThoAadx1Pr2ZTTX3LS\nAlso (https://claude.ai/artifact/abc_DEF-123).\n' > "$D/art-ok.md"
printf 'See https://claude.ai/code/session_0136LpkzZ9e3oQw3ug6bzmxx\n' > "$D/art-session.md"
printf 'See https://claude.ai/chat/1234-abcd\n' > "$D/art-chat.md"
printf 'See https://claude.ai/project/0199\n' > "$D/art-project.md"
printf 'See https://claude.ai/code/artifact/1b2c3d4e\n' > "$D/art-code.md"
printf 'See https://claude.ai/artifact/abc/../../code/session_x\n' > "$D/art-trick.md"
printf 'Ok https://claude.ai/artifact/abc then https://claude.ai/chat/9\n' > "$D/art-mixed.md"
direct 0 "claude.ai/artifact/<id> link is allowed" "$D/art-ok.md"
direct 1 "claude.ai/code/session link blocks" "$D/art-session.md"
direct 1 "claude.ai/chat link blocks" "$D/art-chat.md"
direct 1 "claude.ai/project link blocks" "$D/art-project.md"
direct 1 "claude.ai/code/artifact link blocks" "$D/art-code.md"
direct 1 "artifact link with a path after the id blocks" "$D/art-trick.md"
direct 1 "artifact link next to a chat link blocks" "$D/art-mixed.md"
if "$PRC" "$D/art-session.md" 2>&1 | grep -q 'claude.ai/artifact/<id>'; then pass=$((pass+1)); echo "ok    block message names the allowed kind"; else fail=$((fail+1)); echo "FAIL  block message names the allowed kind"; fi
check allow "issue note with an artifact link" "glab issue note 3 -m 'Prototype: https://claude.ai/artifact/FPDYThoAadx1Pr2ZTTX3LS'"
check block "issue note with a session link" "glab issue note 3 -m 'See https://claude.ai/code/session_0136abc'"

echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
