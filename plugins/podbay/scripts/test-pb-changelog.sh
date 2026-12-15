#!/bin/bash
# Tests scripts/pb-changelog-join.py: checks and joins the changelog.d/<ticket>.md fragments of a checkout.
# Usage: test-pb-changelog.sh   (prints ok/FAIL per case and a passed/failed line; exit 1 on any failure)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
J="$HERE/pb-changelog-join.py"
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); printf 'ok    %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL  %s\n' "$1"; }
fresh() { rm -rf "$D/co"; mkdir -p "$D/co/changelog.d"; printf "# Fragments\n" > "$D/co/changelog.d/README.md"; }
frag() { printf '%b' "$2" > "$D/co/changelog.d/$1"; }
run() { out="$(python3 "$J" "$D/co" "$@" 2>&1)"; rc=$?; }
want() {
  local desc="$1" wrc="$2" pat="${3:-}"
  if [ "$rc" != "$wrc" ]; then bad "$desc (rc $rc, want $wrc: $(printf '%s' "$out" | tr '\n' '|' | cut -c1-160))"; return; fi
  if [ -n "$pat" ] && ! printf '%s\n' "$out" | grep -Eq -- "$pat"; then bad "$desc (no /$pat/ in: $(printf '%s' "$out" | tr '\n' '|' | cut -c1-160))"; return; fi
  ok "$desc"
}
wantnot() { if printf '%s\n' "$out" | grep -Eq -- "$2"; then bad "$1 (has /$2/)"; else ok "$1"; fi; }

[ -f "$J" ] || bad "pb-changelog-join.py exists"

fresh; frag 41.md '### Fixed\n- The table keeps its second row.\n'; frag 40.md '### Added\n- A filter for sessions.\n\n### Fixed\n- The window remembers its size.\n'
run
want "two fragments are joined" 0
[ "$out" = "$(printf '### Added\n\n- A filter for sessions.\n\n### Fixed\n\n- The window remembers its size.\n- The table keeps its second row.')" ] \
  && ok "groups in Keep a Changelog order, lines in fragment-name order" || bad "joined text: $(printf '%s' "$out" | tr '\n' '|')"

fresh; frag 7.md '### Known issues\n- Sync can lag.\n'; frag 8.md '### Security\n- Tokens are masked.\n'; frag 9.md '### Changed\n- Faster start.\n'
run; want "a known-issues group comes after Security" 0
order="$(printf '%s\n' "$out" | grep '^###' | tr '\n' '|')"
[ "$order" = "### Changed|### Security|### Known issues|" ] && ok "group order Changed, Security, Known issues" || bad "group order: $order"

fresh; frag 41.md '### Fixed\n- The table keeps its second row.\n'; frag 40.md '### Added\n- A filter.\n'
run --trace
want "--trace lists each line with its fragment" 0 '^changelog.d/41.md: Fixed: The table keeps its second row\.$'
want "... and the other one" 0 '^changelog.d/40.md: Added: A filter\.$'

fresh; frag 41.md '### Fixed\n- One line.\n'
run --check; want "--check passes a good fragment" 0 'ok: 1 fragment'

fresh; frag 41.md '### Fixes\n- One line.\n'
run --check; want "an unknown group fails" 1 'changelog.d/41.md:1: .*group'
fresh; frag 41.md '- A line before any group.\n'
run --check; want "a line before any group fails" 1 'changelog.d/41.md:1'
fresh; frag 41.md '### Fixed\nThe table keeps its row.\n'
run --check; want "a line that is not a '- ' item fails" 1 'changelog.d/41.md:2'
fresh; frag 41.md '### Fixed\n'
run --check; want "a fragment with no line fails" 1 'changelog.d/41.md: no line'
fresh; frag 41.md '## [Unreleased]\n### Fixed\n- x\n'
run --check; want "a version heading in a fragment fails" 1 'changelog.d/41.md:1'
fresh; frag 41.md '### Fixed\n- Fixed in !12.\n'
run --check; want "an MR reference fails" 1 'changelog.d/41.md:2: .*MR'
fresh; frag 41.md '### Fixed\n- Reverts 3f2a9c1d.\n'
run --check; want "a commit sha fails" 1 'changelog.d/41.md:2: .*commit'
fresh; frag 41.md '### Added\n- Sessions show their git branch and handle 1000000 rows.\n'
run --check; want "a user-facing 'branch' and a plain number pass" 0 'ok: 1 fragment'
fresh; frag 41.txt '### Fixed\n- x\n'
run --check; want "a fragment that is not .md fails" 1 'changelog.d/41.txt'

fresh; frag README.md '# Fragments\nOne file per MR.\n'; frag 41.md '### Fixed\n- One line.\n'
run; want "README.md in changelog.d is not a fragment" 0 '^- One line\.$'; wantnot "... and its text is not joined" 'One file per MR'

fresh
run; want "no fragments: empty output, rc 0" 0; [ -z "$out" ] && ok "... and nothing printed" || bad "printed: $out"
run --check; want "--check with no fragments passes" 0 'ok: 0 fragments'

fresh; frag 41.md '### Fixed\n- See https://git.example/g/p/-/merge_requests/12 for it.\n'
run --check; want "a merge_requests link fails" 1 'changelog.d/41.md:2: .*MR'
fresh; frag 41.md '### Fixed\n- Fixed as MR 12 says.\n'
run --check; want "'MR 12' fails" 1 'changelog.d/41.md:2: .*MR'
fresh; printf '\xef\xbb\xbf### Fixed\n- One line.\n' > "$D/co/changelog.d/41.md"
run --check; want "a fragment with a BOM passes" 0 'ok: 1 fragment'
fresh; printf '### Fixed\n- caf\xe9\n' > "$D/co/changelog.d/41.md"
run --check; want "a fragment that is not UTF-8 is a bad fragment, not a crash" 1 'changelog.d/41.md: .*UTF-8'
wantnot "... with no Python traceback" 'Traceback'
fresh; frag 41.md '### Fixed\n- A long line\n  that wraps.\n'
run --check; want "a wrapped item says one item is one line" 1 'changelog.d/41.md:3: .*one line'
fresh; frag 58.md '### Fixed\n- First.\n'; frag 58-2.md '### Fixed\n- Second.\n'; frag 6.md '### Fixed\n- Sixth.\n'
run; [ "$(printf '%s\n' "$out" | grep '^- ' | tr '\n' '|')" = "- Sixth.|- First.|- Second.|" ] && ok "58-2.md sorts after 58.md and after 6.md" || bad "order: $(printf '%s' "$out" | tr '\n' '|')"
fresh; rm "$D/co/changelog.d/README.md"; frag 41.md '### Fixed\n- One line.\n'
run --check; want "--check fails without changelog.d/README.md (the folder must survive the release)" 1 'README\.md'
run; want "... but joining still works" 0 '^- One line\.$'
fresh; frag 41.md '### Added\n- The merge request list shows drafts.\n'
run --check; want "a user-facing 'merge request' passes" 0 'ok: 1 fragment'
fresh; touch "$D/co/changelog.d/.gitkeep"; frag 41.md '### Fixed\n- One line.\n'
run --check; want "a .gitkeep is not a fragment" 0 'ok: 1 fragment'

rm -rf "$D/co"; mkdir -p "$D/co"
run; want "no changelog.d folder: exit 2" 2 'no changelog.d'
run --bogus; want "an unknown flag: exit 2" 2 'usage'

echo "passed $pass, failed $fail"
[ "$fail" = 0 ]
