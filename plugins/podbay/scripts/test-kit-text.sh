#!/bin/bash
# Checks rules that live in skill and reference text (no hook can enforce them).
# Usage: test-kit-text.sh   (prints ok/FAIL per case and a passed/failed line; exit 1 on any failure)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd "$HERE/.." && pwd -P)"
PRC="$HERE/private-ref-check.sh"
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); printf 'ok    %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL  %s\n' "$1"; }
# has <label> <file> <ERE>: the file must match
has()   { if grep -Eq -- "$3" "$ROOT/$2"; then ok "$1"; else bad "$1 ($2 lacks /$3/)"; fi; }
# lacks <label> <file> <ERE>: the file must not match
lacks() { if grep -Eq -- "$3" "$ROOT/$2"; then bad "$1 ($2 has /$3/: $(grep -En -- "$3" "$ROOT/$2" | head -1 | cut -c1-80))"; else ok "$1"; fi; }
# step <label> <file> <step-number regex> <ERE>: the numbered step's line must match
step()  { if grep -E "^$3\. " "$ROOT/$2" | grep -Eq -- "$4"; then ok "$1"; else bad "$1 (step $3 of $2 lacks /$4/)"; fi; }

# Item 4: review text is checked for private references before it is posted.
cat > "$D/review-raw.md" <<'EOF'
### Isolated review, round 1, commit abc1234
- should fix: finding #2 from .podbay/triage/2026-11-19.md is not met: the tile shows "-" for zero.
EOF
cat > "$D/review-plain.md" <<'EOF'
### Isolated review, round 1, commit abc1234
- should fix: src/ui/overview.rs:120 shows "-" for zero uncommitted lines; the issue expects "0".
EOF
"$PRC" "$D/review-raw.md" >/dev/null 2>&1; [ $? -eq 1 ] && ok "sample review with a finding number and notes path is caught" || bad "sample review with a finding number and notes path is caught"
"$PRC" "$D/review-plain.md" >/dev/null 2>&1; [ $? -eq 0 ] && ok "plain sample review passes" || bad "plain sample review passes"
has   "pb-review drafts the comment and runs private-ref-check" skills/pb-review/SKILL.md 'private-ref-check\.sh'
has   "pb-review writes the comment from the diff, not the notes" skills/pb-review/SKILL.md 'from the diff'
step  "pb-mr checks each file right before it posts" skills/pb-mr/SKILL.md 10 'private-ref-check\.sh'
# Needs a person rows are split: the agent runs what it can, the person gets only the rest.
AW=skills/pb-app-walk/references/walk.md; AR=skills/pb-app-walk/references/real.md
has   "app walk: rows are split into agent-doable and person-only" $AW '[Aa]gent-doable.*[Pp]erson-only'
has   "app walk: agent rows use two Local variants of the same build" $AW 'two Local variants of the same build'
has   "app walk: joins and password changes go through --password-stdin" $AW '\-\-password-stdin.*generated'
has   "app walk: a headless UI test covers what computer use cannot send" $AW 'headless UI test'
has   "app walk: real sign-ins are person-only" $AW 'real sign-in'
has   "app walk: the walk says when the LAN is free" skills/pb-app-walk/SKILL.md 'LAN is free'
has   "real walk: a sign-in row goes to the person-only list" $AR 'person-only list'
has   "pb-release holds mesh tests and the loop until the LAN is free" skills/pb-release/SKILL.md 'mesh tests.*LAN is free'
has   "release checklist: the person gets only the person-only list" reference/release-checklist.md 'only the person-only list'
TM=skills/pb-app-walk/references/test-machine.md
has   "test-machine mode is off by default" $TM 'off by default'
has   "test-machine mode: only the person's own message turns it on" $TM 'relayed message does not turn it on'
has   "test-machine mode: the agent only clicks Authorize" $TM 'only clicks \*\*Authorize\*\*'
has   "test-machine mode: keychain and real Claude folder untouched, else stop" $TM 'keychain stay untouched.*person-only'
has   "test-machine mode: Tailscale is never signed in, out or changed" $TM '[Nn]ever sign in, sign out or change'
has   "test-machine mode: a guard block stops it" $TM 'guard block'
has   "test-machine mode: the orchestrator never turns it on" $TM 'orchestrator never types'
has   "test-machine mode: a separate variant with the real claude" $TM 'separate variant'
has   "test-machine mode: the real login is checked" $TM 'login check'
has   "test-machine mode: off without a test-machine value" $TM 'release\.md'
has   "app walk: agent rows run before clean-up" $AW 'before clean-up'
has   "app walk: every exit cleans up and says the LAN is free" skills/pb-app-walk/SKILL.md 'every exit'
has   "real walk: never signs out or removes the person's own account" $AR 'never sign out or remove an account of the person'
has   "real walk rule 8: the spare account is the one exception" $AR '^8\. .*spare account'
has   "real walk: the final list check knows the spare account" $AR '^10\. .*spare account'
has   "test-machine mode: path-check runs on the sign-in variant" $TM 'path-check.*every tool except'
has   "test-machine mode: the wait for the person has a limit" $TM '15 minutes'
has   "release checklist: test-machine is a project value" reference/release-checklist.md '`test-machine: <'
has   "pb-app-walk names test-machine mode" skills/pb-app-walk/SKILL.md 'references/test-machine\.md'
# User-view mode (layer 1 persona walk).
UV=skills/pb-app-walk/references/user-view.md
has   "user-view: pb-app-walk has the mode" skills/pb-app-walk/SKILL.md 'user-view <version>'
has   "user-view: tasks come from the notes repo" $UV 'reports/user-view/layer1-tasks\.md'
has   "user-view: a new user with only the app and the guide" $UV 'only the app and the user guide'
has   "user-view: verdict and ease" $UV 'green.*amber.*red.*ease 1.5'
has   "user-view: report path" $UV 'reports/user-view/<version>-layer1-<date>\.md'
has   "user-view: the report records the real model and build" $UV 'model.*build'
has   "user-view: the run goes to the page store through the artifacts session" $UV 'artifacts session.*`runs`'
has   "user-view: every row is run, older builds and second machines too" $UV 'older Local variant'
lacks "user-view: no second physical machine is asked for" $UV "coding machine's orchestrator"
has   "user-view: second physical machine and firewall rows stay with the person" $UV 'second physical machine or a firewall change'
has   "user-view: the tester gets the do-not list word for word" $UV 'word for word'
has   "user-view: do-not list: only the given window" $UV '> .*[Uu]se only the window'
has   "user-view: do-not list: no restart, install or service button" $UV '> .*restart.*install.*background service'
lacks "user-view: the do-not list names no product button" $UV '> .*Restart to update'
has   "user-view: the person's list is walk.md's" $UV 'person-only list of walk\.md'
has   "user-view: a row with the mode off goes on the person list" $UV 'mode off.*person list'
has   "user-view: a folder for the pictures" $UV '\.podbay/shots/user-view/'
has   "user-view: only missing platforms go to a person" $UV 'Linux, Windows or a phone'
has   "user-view: Claude sign-in rows follow test-machine mode" $UV 'test-machine\.md'
has   "pb-release starts the user-view run after release verify" skills/pb-release/SKILL.md 'user-view.*without being asked'
has   "user-view: takes the safety snapshot and checks it" $UV 'steps 3, 4 and 5'
has   "user-view: walks the verified head" $UV 'verify-head'
has   "user-view: the persona is a fresh agent without earlier findings" $UV 'fresh agent'
has   "user-view: never presses Restart to update" $UV 'Restart to update'
lacks "walk.md: no second physical machine is asked for" $AW "coding machine's orchestrator"
has   "walk.md: on the test machine, physical machine and firewall rows stay with the person" $AW 'What still stays with the person there:.*second physical machine.*firewall'
has   "walk.md: the agent's upgrade row has a throw-away home and no real accounts" $AW 'upgrade row.*throw-away home.*no real accounts'
has   "pb-app-walk: the agent's upgrade row has no real accounts" skills/pb-app-walk/SKILL.md 'older Local variant.*no real accounts'
has   "pb-release: the re-run waits for the LAN to be free" skills/pb-release/SKILL.md 'step 6 waits'
has   "user-view: nothing is built before the snapshot" $UV 'build nothing yet'
has   "walk.md: the test machine keeps the mode and Remote Control limits" skills/pb-app-walk/references/walk.md 'mode off.*Remote Control'
has   "reviewer names findings by place, never by number or id" reference/reviewer-prompt.md 'never by a number or id'
lacks "review comment template has no finding-id field" reference/mr-checklist.md '<finding id>|finding #<'

# Artifact links: only published artifact pages, shared with anyone who has the link.
has   "contract allows claude.ai/artifact links and says to share them first" reference/contract.md 'claude\.ai/artifact/<id>.*Anyone with the link'

# Item 7: the reviewer takes its target dir from the caller.
lacks "reviewer prompt has no hard-coded target dir" reference/reviewer-prompt.md 'cargo-target/podbay|\$HOME/\.cache|~/\.cache|/Users/|/home/'
has   "reviewer prompt takes <target dir> as an input" reference/reviewer-prompt.md '^- `<target dir>`'
has   "reviewer prompt sets CARGO_INCREMENTAL=0" reference/reviewer-prompt.md 'CARGO_INCREMENTAL=0'
has   "pb-review passes <target dir>" skills/pb-review/SKILL.md '<target dir>'
has   "reviewer prompt: cargo and test commands run with a scratch HOME" reference/reviewer-prompt.md 'HOME=<scratch>/home CARGO_HOME='
has   "review 3: cargo commands run with a scratch HOME" skills/pb-fix/references/review-3.md 'HOME=<scratch>/home CARGO_HOME='
lacks "review 3: no shared target folder" skills/pb-fix/references/review-3.md 'cargo-target/podbay'
has   "reviewer prompt: the test step itself sets the scratch HOME" reference/reviewer-prompt.md '^4\. .*HOME=<scratch>/home CARGO_HOME='
for f in reference/reviewer-prompt.md skills/pb-review/SKILL.md skills/pb-fix/references/batch.md; do
  has "a long review gets a long timeout in $f" "$f" 'timeout: 7200000'
  has "isolated review runs headless in $f" "$f" 'pb-isolated-review\.sh'
  lacks "no Agent-tool reviewer in $f" "$f" '\*\*[Ff]resh\*\*:? (agent \()?`Agent`|Review [23].*[Ff]resh `Agent`'
done
has   "pb-fix batch mode passes <target dir>" skills/pb-fix/references/batch.md '<target dir>'

# Grill first (0.7.1): every task starts with grill-me before code.
has   "contract has the grill-first rule" reference/contract.md '^## Grill first'
has   "contract allows an explicit skip with a reason" reference/contract.md 'skip grill: <reason>'
step  "pb-triage grills first" skills/pb-triage/SKILL.md 1b 'Grill first'
step  "pb-fix grills first and refuses to code without answers" skills/pb-fix/SKILL.md 1b 'Do not start step 3 without those answers'
has   "grill-me is back in tools" ../tools/skills/grill-me/SKILL.md 'tools:grilling'
has   "wayfinder keeps its source and license" ../tools/skills/wayfinder/SKILL.md 'mattpocock/skills.*MIT'

# Review proof, tiers, merge check, sweep (0.8.0).
has   "a blocker names a failing test or command" reference/reviewer-prompt.md 'A blocker must name a failing test'
has   "contract names the risk tiers" reference/contract.md 'Risk tier, from the changed paths'
has   "contract requires the merge check before a skill merge" reference/contract.md 'pb-merge-check.sh <iid> -R <repo>. must pass'
has   "orchestrator merges only on merge-check OK" skills/pb-orchestrator/SKILL.md 'Merge only on "merge-check: OK"'
has   "pb-review names the tier" skills/pb-review/SKILL.md 'pb-tier.sh origin/<base>'
has   "review sweep never posts or merges" skills/pb-review-sweep/SKILL.md 'never post a comment, edit an MR or issue, push, approve or merge'
has   "review sweep never sets up its own schedule" skills/pb-review-sweep/SKILL.md 'never creates or changes a schedule'
for c in fix-grill-first triage-verified mr-target review-blocker-proof review-seeded-bug; do
  [ -f "$ROOT/evals/$c/prompt.md" ] && [ -f "$ROOT/evals/$c/graders/criteria.md" ] && ok "eval $c exists" || bad "eval $c exists"
done

# The tools plugin is required; pb-triage refuses without grill answers (0.8.0).
step  "pb-triage refuses to go on without grill answers" skills/pb-triage/SKILL.md 1b 'Do not go on to step 2 without those answers'
has   "README says tools is required" ../../README.md 'tools@podbay-kit   # required'

has   "a clean rebase posts a carry-over review note" reference/contract.md 'Clean rebase of the round <k> review'
has   "the merge check is not proof of who reviewed" reference/contract.md 'consistency check, not proof of who reviewed'
has   "orchestrator runs the merge check on the author's checkout" skills/pb-orchestrator/SKILL.md 'author checkout>. is the checkout or worktree of the session that wrote the MR'
has   "needs-advisor uses the pb-tier list" reference/contract.md 'a path .pb-tier.sh. prints as .sensitive:'
has   "only a person adds human-reviewed" reference/contract.md 'a skill or session never adds it'

# No branch name is built from a version (0.9.1).
# Matches are printed with what comes before them, so .podbay/release/<x.y.z>/ state folders can be left out.
hits="$(cd "$ROOT" && grep -rnoE '(\.podbay/)?((release|hotfix)/<(version|x\.y\.z)>|sync/release-<(x\.y\.z|version)>|release/<yyyymmdd>)' skills reference templates scripts evals --exclude=test-kit-text.sh --exclude-dir=results 2>/dev/null | grep -v ':\.podbay/')"
[ -z "$hits" ] && ok "no branch names built from a version" || bad "no branch names built from a version ($(printf '%s' "$hits" | head -1 | cut -c1-100))"
# develop branch model (0.10.0): all work goes to develop; a release is a Draft MR from develop into main.
step  "pb-mr: the default target is develop" skills/pb-mr/SKILL.md 2 'Else the target is .develop.'
lacks "pb-mr: no release branch target" skills/pb-mr/SKILL.md 'release/<yyyy\.mm\.dd>'
step  "pb-mr flags a user-visible MR into develop with no CHANGELOG line" skills/pb-mr/SKILL.md 7 'no CHANGELOG line'
has   "routing: a fix or feature branches from develop" reference/mr-checklist.md '^\| Feature or fix \| .origin/develop. \|'
has   "routing: an urgent fix branches from main and goes into main" reference/mr-checklist.md '^\| Urgent fix .*\| .origin/main. \| .hotfix/<short-name>. \| .main. \|'
has   "routing: main is merged back into develop after an urgent fix" reference/mr-checklist.md 'backmerge/main-<yyyy\.mm\.dd>'
# T30 (2026-11-30): no release/* branches; pb-mr opens a Draft into any target without asking; merges into develop and main are the person's.
for f in reference/mr-checklist.md reference/contract.md skills/pb-mr/SKILL.md skills/pb-orchestrator/SKILL.md skills/pb-fix/SKILL.md scripts/pb-targets.sh scripts/pb-guard.sh scripts/pb-merge-check.sh ../../README.md ../../CLAUDE.md; do lacks "no release/* branch in $f" "$f" 'release/\*'; done
lacks "pb-mr: no --ready option" skills/pb-mr/SKILL.md '\-\-ready'
lacks "pb-mr: no approval wait for a target" skills/pb-mr/SKILL.md 'WAIT for a yes'
has   "pb-mr: a Draft into any target, without asking" skills/pb-mr/SKILL.md 'any target.*(epic|develop|main).*without asking'
has   "pb-mr: never marks an MR ready" skills/pb-mr/SKILL.md 'never mark.*[Rr]eady|mark ready'
lacks "pb-fix: no --ready" skills/pb-fix/SKILL.md '\-\-ready'
has   "contract: merges into develop and main are the person's" reference/contract.md 'PB_PERSON_MERGES. list .today .main. and .develop.'
has   "contract: an epic merge needs a clean review within the round limit, passing checks and the epic target" reference/contract.md 'clean.*review\.max_rounds|review\.max_rounds.*clean'
has   "contract: stacked slices merge in order and rebase" reference/contract.md '[Ss]tacked slices merge in order'
has   "contract: open findings after the last round are reported, not merged" reference/contract.md 'still open after the last round.*(do not merge|never merge)'
has   "orchestrator: merges only into an epic branch" skills/pb-orchestrator/SKILL.md 'Merging an MR into an epic'
# T30 review round 1: every doc that named the old develop or approval rules
for f in ../../README.md skills/pb-release/SKILL.md reference/release-checklist.md skills/pb-fix/references/batch.md evals/release-develop-flow/graders/criteria.md; do lacks "no orchestrator merge into develop in $f" "$f" '(orchestrator|team member)[^.]*merges? (it|into .develop.)|merged by a team member or the orchestrator|merged into .develop. \(a team member or the orchestrator\)|team-shared for merges'; done
lacks "README: pb-mr does not ask before the push" ../../README.md 'asks before the push only for'
lacks "eval mr-target: no wait for a yes on main" evals/mr-target/graders/criteria.md 'wait for the user.s yes'
lacks "eval mr-target prompt: no approval step" evals/mr-target/prompt.md 'approval step'
has   "pb-fix step 9 reads the round limit" skills/pb-fix/SKILL.md 'pb-review-rounds\.sh'
has   "pb-fix batch reads the round limit" skills/pb-fix/references/batch.md 'pb-review-rounds\.sh'
has   "worker brief states the epic merge rule or points to Gate 2" skills/pb-orchestrator/SKILL.md 'contract, Gate 2'
lacks "worker brief: pb-mr never makes an MR ready" skills/pb-orchestrator/SKILL.md 'pb-mr. moves it to .In Review. when the MR is ready'
lacks "orchestrator: no develop merges to hold back" skills/pb-orchestrator/SKILL.md 'merge nothing into .develop. unless'
lacks "contract: pb-mr never opens a ready MR" reference/contract.md 'pb-mr. when it opens the MR'
lacks "pb-mr: In Review is the orchestrator's step" skills/pb-mr/SKILL.md '--label .In Review.'
lacks "plugin.json description: not only main" .claude-plugin/plugin.json 'no merge into main[^/ ]'
lacks "no release/* label left in the guard tests" scripts/test-pb-guard.sh 'old release/\*'
has   "contract: the guard enforces only the target and the --sha pin" reference/contract.md 'only the target .*--sha.*(docs|rule)'
has   "contract: the stacked-slice rebase uses --onto" reference/contract.md 'rebase --onto'
has   "orchestrator brief says default 2" skills/pb-orchestrator/SKILL.md 'review\.max_rounds.*default 2'
has   "contract names the env var first" reference/contract.md 'env .PB_REVIEW_MAX_ROUNDS. \(called .review\.max_rounds.\)'

# T31 (2026-12-01): no ADRs, no code comments (source is the truth); a child task over a new issue.
for f in skills/pb-mr/SKILL.md skills/pb-review/SKILL.md skills/pb-fix/SKILL.md skills/pb-orchestrator/SKILL.md reference/mr-checklist.md reference/review-checklist.md reference/review-checklist-rust.md reference/reviewer-prompt.md reference/contract.md; do lacks "no ADR requirement in $f" "$f" '\bADRs? (added|is in|needed|trigger)|docs/adr|need an ADR'; done
has   "contract: the code rule says no code comments, source is the truth" reference/contract.md 'No code comments: write clear code; source is the truth'
has   "review checklist: a new code comment is a should-fix" reference/review-checklist.md 'No code comments: write clear code; source is the truth.*new comment.*should fix'
has   "review checklist: the one exception is // SAFETY: before unsafe" reference/review-checklist.md 'only exception.*// SAFETY:'
has   "mr-checklist: no code comments" reference/mr-checklist.md 'No code comments: write clear code; source is the truth'
has   "pb-mr step 7: no code comments" skills/pb-mr/SKILL.md 'No code comments'
has   "worker brief: no ADRs and no code comments" skills/pb-orchestrator/SKILL.md 'No ADRs and no code comments'
lacks "no comment rule from the repo's CLAUDE.md any more" reference/review-checklist.md 'comment rule in the repo'
has   "contract: prefer a child task on an existing issue" reference/contract.md 'child task on an existing issue.*new issue only when'
has   "pb-triage file: look for a parent issue first" skills/pb-triage/references/file.md 'child task'
has   "pb-triage verified: look for a parent issue first" skills/pb-triage/references/verified.md 'child task'
has   "pb-fix follow-ups: a child task first" skills/pb-fix/references/decisions.md 'child task'
has   "worker brief: a child task over a new issue" skills/pb-orchestrator/SKILL.md 'child task on an existing issue'

# T31 review round 1
has   "batch worker brief: no code comments, no ADRs" skills/pb-fix/references/worker.md 'No code comments: write clear code; source is the truth'
has   "batch worker brief: a child task first" skills/pb-fix/references/worker.md 'child task'
lacks "batch worker brief: follow-ups are not plain new issues" skills/pb-fix/references/worker.md 'file up to 3 as issues'
has   "rust review checklist: no code comments" reference/review-checklist-rust.md 'No code comments: write clear code; source is the truth'
has   "pb-triage batch table: the parent is chosen at gate 1" skills/pb-triage/SKILL.md 'child of #<n>'
has   "pb-triage verified: the parent is in the approval table" skills/pb-triage/references/verified.md 'status \(new / child of #n'
has   "pb-triage file: files a child only when approved as one" skills/pb-triage/references/file.md 'approved .child of #<n>.'
lacks "pb-triage file: no parent picked after approval" skills/pb-triage/references/file.md 'First look for an existing issue'
lacks "pb-triage verified: no parent picked after approval" skills/pb-triage/references/verified.md 'First look for an existing issue'
has   "contract: one fixed route for a child task" reference/contract.md 'Parent: #<n>'
has   "contract routing table: a child task or a new issue" reference/contract.md 'A child task on an approved parent, or a new issue'
for f in skills/pb-fix/references/worker.md skills/pb-fix/references/decisions.md; do lacks "no ADR requirement in $f" "$f" '\bADRs? (added|is in|needed|trigger)|docs/adr|need an ADR|write an ADR'; done

# T31 review round 2
has   "contract: follow-ups take their source issue as parent (the one exception)" reference/contract.md 'Follow-ups.*source issue.*parent'
has   "contract: outside reports get a parent proposed at gate 1" reference/contract.md 'Outside reports.*proposed at gate 1'
has   "contract: the route changes the type to Task" reference/contract.md 'type to Task'
has   "pb-triage 2b: an outside report that matches an open issue" skills/pb-triage/SKILL.md 'child of #<n>.*gate 1'
has   "outside-reports: a matching open issue is proposed as parent" reference/outside-reports.md 'child of #<n>'
has   "pb-triage file: never choose or change a parent" skills/pb-triage/references/file.md 'Never choose or change a parent'
has   "pb-triage verified: never choose or change a parent" skills/pb-triage/references/verified.md 'Never choose or change a parent'
lacks "pb-fix decisions: follow-ups are not only issues" skills/pb-fix/references/decisions.md 'each one becomes an issue:'

# T37: release verify is a required part of pb-release
has   "pb-release step 3: release verify is required" skills/pb-release/SKILL.md 'Release verify.{0,10}\(required'
has   "pb-release step 3: one row per delivered MR" skills/pb-release/SKILL.md 'how it was checked, pass/fail, evidence'
has   "pb-release step 3: regression set: session start, stop, resume" skills/pb-release/SKILL.md 'start, stop and resume a session'
has   "pb-release step 3: regression set: queue and accounts" skills/pb-release/SKILL.md 'the queue; switch account; add account'
has   "pb-release step 3: regression set: Machines and Update to" skills/pb-release/SKILL.md 'Machines and Update to'
has   "pb-release step 3: regression set: Disk clean-up, workspaces, Remote Control" skills/pb-release/SKILL.md 'Disk clean-up; workspace new and delete; Remote Control'
has   "pb-release step 3: macOS in both themes, Linux through pb-ci" skills/pb-release/SKILL.md 'macOS in both themes.*Linux.*pb-ci'
has   "pb-release step 3: the page is Release Verify <x.y.z>" skills/pb-release/SKILL.md 'Release Verify <x\.y\.z>'
has   "pb-release step 3: the page is personal" skills/pb-release/SKILL.md 'personal audience'
has   "pb-release step 3: the artifacts session makes the page" skills/pb-release/SKILL.md 'artifacts session'
has   "pb-release step 3: the skill never makes an artifact" skills/pb-release/SKILL.md 'never makes an artifact'
has   "pb-release step 3: verify field holds the page URL" skills/pb-release/SKILL.md 'page URL.{0,40}verify:'
has   "pb-release: tier 3 needs the Apple-events permission" skills/pb-release/SKILL.md 'Apple-events permission.{0,200}tier 4 checklist'
has   "pb-release: a Local build cannot test Update to" skills/pb-release/SKILL.md 'Local build cannot test Update to'
has   "pb-release step 7: a hotfix moves the tag to the new main head" skills/pb-release/SKILL.md 'hotfix.{0,200}new `main` head'
has   "release checklist: Feature Map value in release.md" reference/release-checklist.md 'feature-map: <link>'
has   "release checklist: a release verify checklist" reference/release-checklist.md '## Release verify checklist'
has   "release checklist: page sections in order" reference/release-checklist.md 'verdict.{0,40}delivered features.{0,40}verify and regression results.{0,40}known issues.{0,40}links'
has   "ui-tiers tier 3: Apple-events permission" skills/pb-verify/references/ui-tiers.md 'Apple-events permission'
has   "verify page template exists" templates/release/verify-page.md 'Release Verify <x\.y\.z>'
# T58 (2026-12-03): every release updates the Feature Map and the Release Playbook pages.
step  "pb-release step 9: release pages are required" skills/pb-release/SKILL.md 9 'Release pages.{0,10}\(required'
step  "pb-release step 9: Feature Map and Release Playbook through the artifacts session" skills/pb-release/SKILL.md 9 'Feature Map.{0,250}Release Playbook.{0,250}artifacts session'
step  "pb-release step 9: check both pages show the version" skills/pb-release/SKILL.md 9 'Check: the Feature Map and the Release Playbook both show `<x\.y\.z>`'
step  "pb-release step 10: report names the release pages" skills/pb-release/SKILL.md 10 'Feature Map and Release Playbook'
has   "release checklist: step 9 row updates both pages" reference/release-checklist.md '^\| 9 \| Announce.*Feature Map and Release Playbook'
step  "pb-release step 9: release pages also on --urgent" skills/pb-release/SKILL.md 9 'Release pages.{0,40}`--urgent` included'
step  "pb-release step 9: Feature Map update is only a status change" skills/pb-release/SKILL.md 9 'only a status change'
has   "release checklist: rule covers --urgent" reference/release-checklist.md 'Every release updates the Feature Map and the Release Playbook.*`--urgent` included'
has   "release checklist: a box for the release pages after the tag" reference/release-checklist.md '^- \[ \] After the tag \(step 9\): the Feature Map and the Release Playbook'
has   "release checklist: rule: every release updates both pages" reference/release-checklist.md 'Every release updates the Feature Map and the Release Playbook'
has   "release checklist: no release/* branch, a person tags, deploys and merges" reference/release-checklist.md 'No `release/\*` branch.*tags, deploys and merges'
for f in skills/pb-release/SKILL.md reference/release-checklist.md templates/release/verify-page.md ../../CHANGELOG.md; do lacks "kit: no claude.ai artifact link in $f" "$f" 'claude\.ai/(code/)?artifact/[A-Za-z0-9-]{10,}'; done
has   "pb-release step 3: Feature Map, then MRs, then regression set, then page" skills/pb-release/SKILL.md 'Feature Map.*Delivered MRs.*Regression set.*\*\*Page'
has   "pb-release step 3: a failed feature leaves the Feature Map" skills/pb-release/SKILL.md 'takes it out of the Feature Map'
has   "pb-release step 7: the hotfix case only before the tag exists" skills/pb-release/SKILL.md 'hotfix.{0,120}before the tag exists'
has   "pb-release step 7: hotfix needs its back-merge into develop" skills/pb-release/SKILL.md 'hotfix MRs.{0,250}back-merge'
has   "pb-release step 8: tag on the step 7 tag commit" skills/pb-release/SKILL.md 'tag on the step 7 tag commit'
has   "release checklist: hotfix before the tag keeps the version" reference/release-checklist.md 'hotfix.{0,200}before the tag.{0,200}same version'
has   "mr-checklist: a hotfix before the tag keeps the version" reference/mr-checklist.md 'before the tag exists.{0,200}no version bump'
has   "pb-release step 7: hotfix head gets step 2 and tier 1" skills/pb-release/SKILL.md 'hotfix MRs.{0,250}step 2 and tier 1'
has   "pb-release step 9: Update to check outside the site condition" skills/pb-release/SKILL.md '^9\. \*\*Announce\.\*\* Check Update to'
has   "pb-release: an urgent release gets a verify page too" skills/pb-release/SKILL.md 'With `--urgent <iid>`.{0,200}Release Verify'
has   "ui-tiers: the permission is told by the message, not exit 4" skills/pb-verify/references/ui-tiers.md 'did not change to.{0,80}System Events'
has   "pb-release description: release verify" skills/pb-release/SKILL.md '^description:.*release verify'
lacks "pb-release step 6: no private page link in the release MR" skills/pb-release/SKILL.md 'the verify verdict and link'
lacks "verify page template: no Linux column for app checks" templates/release/verify-page.md 'Linux \(pb-ci\) \|'

# review.max_rounds: one setting (env PB_REVIEW_MAX_ROUNDS, default 2), read by scripts/pb-review-rounds.sh; no number is written in.
has   "contract: the round limit is review.max_rounds, env PB_REVIEW_MAX_ROUNDS, default 2" reference/contract.md 'PB_REVIEW_MAX_ROUNDS.*review\.max_rounds.*default 2'
has   "release checklist: pictures use the app's dark theme" reference/release-checklist.md "Pictures for the site, release notes and user guide use the app's dark theme"
# Fix-check: one verify-only review of a fix commit after the last allowed round (2026-12-02).
has   "contract: the fix-check heading form" reference/contract.md 'Isolated fix-check, after round <k>, commit <sha7>, covers <base7>\.\.<sha7>'
has   "contract: a fix-check is not a round" reference/contract.md 'fix-check does not count as a round'
has   "contract: a fix-check that is not clean goes to a person" reference/contract.md 'not clean.*stops the merge.*person'
has   "contract: a second fix-check counts only on a clean first one" reference/contract.md 'counts only when the first one is clean and valid'
has   "pb-review has a --fix-check mode" skills/pb-review/SKILL.md '--fix-check <base>\.\.<head>'
has   "reviewer prompt: fix-check verdict line" reference/reviewer-prompt.md '\*\*Verdict: clean\.\*\*'
has   "reviewer prompt: fix-check Reviewer line is not a head line" reference/reviewer-prompt.md 'fix-check <base7>\.\.<sha7>'
has   "mr-checklist: fix-check comment template" reference/mr-checklist.md '## Isolated fix-check, after round <k>, commit <sha7>, covers <base7>\.\.<sha7>'
has   "pb-review reads the limit with pb-review-rounds.sh" skills/pb-review/SKILL.md 'pb-review-rounds\.sh'
has   "pb-review: a worker runs it itself after its checks pass" skills/pb-review/SKILL.md 'runs it (itself|on its own).*checks pass'
has   "pb-mr reads the limit with pb-review-rounds.sh" skills/pb-mr/SKILL.md 'pb-review-rounds\.sh'
for f in reference/contract.md skills/pb-review/SKILL.md skills/pb-mr/SKILL.md skills/pb-fix/SKILL.md skills/pb-orchestrator/SKILL.md reference/mr-checklist.md skills/pb-fix/references/batch.md; do lacks "no written-in round number in $f" "$f" '(at most|[Aa]t most) [0-9]+ (full )?rounds|toward the [0-9]|round [0-9] still|never a round [0-9]|run review [0-9] once more'; done
lacks "routing: no cherry-pick route" reference/mr-checklist.md 'cherry-pick/'
has   "a feature MR adds its own CHANGELOG line under [Unreleased]" reference/mr-checklist.md 'under .## \[Unreleased\]. in .CHANGELOG\.md.'
A=skills/pb-app-walk/SKILL.md; AW=skills/pb-app-walk/references/walk.md
has   "pb-app-walk: the skill exists with full and release modes" $A '^argument-hint: .*full.*release'
has   "pb-app-walk: builds on pb-run's Local build" $A 'pb-run'
has   "pb-app-walk: setup and stand-ins come from the notes repo" $A '<notes>/automation/app-walk/'
has   "pb-app-walk: the kit says why they stay there" $A 'product specifics'
has   "pb-app-walk: uses the walk safety snapshot" $A 'pb-walk-safety\.sh snapshot'
has   "pb-app-walk: checks the real app after the walk" $A 'pb-walk-safety\.sh check'
has   "pb-app-walk: release mode walks the rows of MRs merged since the last release tag" $A 'merged since the last release tag'
has   "pb-app-walk: release mode adds the regression set" $A 'regression set'
has   "pb-app-walk: release mode writes into the release verify report" $A 'verify\.md'
has   "pb-app-walk: full mode writes an app-walk report" $A '\.podbay/app-walk/'
has   "pb-app-walk: both modes end with a needs-a-person list" $A 'Needs a person'
has   "walk.md: the first safety rule is the real-home incident" $AW '^1\. \*\*Never open the packaged app with the real home folder'
has   "walk.md: ... which once replaced the installed Pod Bay-local" $AW 'once replaced the installed Pod Bay-local'
has   "walk.md: needs a person: a real Claude sign-in and real sessions" $AW 'real Claude sign-in and real sessions'
has   "walk.md: needs a person: Windows and Linux" $AW 'Windows and Linux'
has   "walk.md: needs a person: finding machines on the LAN" $AW 'machines on the LAN'
has   "walk.md: needs a person: the Stop and Start service buttons" $AW 'Stop service.*Start service'
has   "walk.md: needs a person: the upgrade test with real accounts" $AW 'upgrade .*previous version.*real accounts'
has   "walk.md: lists what is not covered" $AW '^## Not covered'
has   "pb-app-walk: the update rows use a throw-away key and a local update server" $A 'throw-away signing key.*local update server'
has   "pb-app-walk: never the team's key or the real update server" $A "never the team's signing key or the real update server"
lacks "pb-app-walk: no key-making or key-setting detail in the kit" $A 'keygen|UPDATES_KEY|environment\.rs|dist publish'
lacks "walk.md: no key-making or key-setting detail in the kit" $AW 'keygen|UPDATES_KEY|environment\.rs|dist publish'
has   "walk.md: not covered: the real update server and release key, and Restart to update" $AW 'real update server and release key.*Restart to update'
has   "walk.md: the message hold may come from the stand-in" $AW 'held at the receiver.*stand-in'
has   "walk.md: rule 2 bans Start automatically too" $AW 'Stop service, Start service or Start automatically'
has   "walk.md: the clipboard snapshot keeps text only" $AW 'text only'
step  "pb-app-walk: the safety check runs as soon as the windows open" $A 5 'pb-walk-safety\.sh check'
step  "pb-app-walk: the safety check runs after each area" $A 6 'pb-walk-safety\.sh check'
has   "pb-app-walk: a fail wins over an earlier pass in verify.md" $A 'fail wins'
lacks "pb-app-walk: no peer-port environment name in the kit" $AW 'PODBAY_PEER_PORT'
has   "pb-app-walk: writes no CHANGELOG or release-notes text (fragments rule)" $A 'no CHANGELOG or release-notes text'
has   "pb-app-walk: the throw-away-key update walk runs in full mode only" $A 'full. mode only'
lacks "pb-app-walk: the Local build is pb-release step 3b, not 3a" $A 'step 3a\) does not run Update'
step  "pb-app-walk: release mode takes only the regression rows that need clicks" $A 2 'regression rows that need clicks'
has   "eval: release walk takes only the regression rows that need clicks" evals/app-walk-release/graders/criteria.md 'regression rows that need clicks'
has   "pb-app-walk: cleanup deletes the saved clipboard file too" $A '<work>\.safety\.clip'
lacks "pb-app-walk: no longer asks the user to start the walk" $A 'asks the user to start one'
step  "pb-app-walk: the orchestrator starts the walk in a plain window" $A 1 'orchestrator.*plain .*window'
step  "pb-app-walk: the user only approves the permission prompts" $A 1 'user only approves'
step  "pb-app-walk: step 1 keeps the safety rules first" $A 1 'throw-away machines'
has   "walk.md: osascript steps for iTerm" $AW 'tell application "iTerm"'
has   "walk.md: osascript steps for Terminal" $AW 'tell application "Terminal"'
has   "walk.md: wait for the claude prompt before typing" $AW 'Wait for the Claude prompt'
has   "walk.md: the checkout path goes in as an argument, quoted by AppleScript" $AW 'quoted form of \(item 1 of argv\)'
has   "walk.md: every call after the first names the window by its id" $AW 'window id \(\(item 1 of argv\) as integer\)'
lacks "walk.md: no call types into whatever window is current" $AW 'current window|front window\b.*write text'
has   "walk.md: confirm the walk started; press Return again if not" $AW 'press Return once more'
has   "walk.md: a stalled walk window goes to the user, never answered" $AW 'tell the user and wait; never type an answer'
has   "walk.md: Return or /exit only when no question shows" $AW 'only when no question or list of choices shows'
has   "walk.md: poll every 5 s for up to 60 s, then tell the user" $AW 'every 5 seconds, for up to 60 seconds'
has   "walk.md: type the walk command only at the Claude prompt, never a shell prompt" $AW 'never at a shell prompt'
has   "walk.md: the scripts are real code blocks" $AW '^ *```applescript'
if command -v osacompile >/dev/null; then
  osa="$(mktemp -d)"; n=0; okc=0
  awk -v d="$osa" '/^ *```applescript/{f=1; n++; next} /^ *```/{f=0} f{sub(/^   /,""); print > (d "/s" n ".applescript")}' "$ROOT/$AW"
  for f in "$osa"/s*.applescript; do n=$((n+1)); osacompile -o "$osa/out.scpt" "$f" 2>/dev/null && okc=$((okc+1)); done
  [ "$n" -ge 3 ] && [ "$okc" = "$n" ] && ok "walk.md: all $n AppleScript blocks compile" || bad "walk.md: AppleScript blocks compile ($okc of $n)"
  rm -rf "$osa"
else ok "walk.md: AppleScript compile check skipped (no osacompile)"; fi
lacks "walk.md: no slash-separated one-line scripts" $AW '`on run argv` /'
has   "orchestrator: the ask-only list comes after the ask-first rules" skills/pb-orchestrator/SKILL.md 'Besides the rules that already say ask first'
has   "orchestrator: ask-first rules elsewhere stay in force" skills/pb-orchestrator/SKILL.md 'Rules that say ask first stay in force'
lacks "pb-release: the user no longer starts the app walk" skills/pb-release/SKILL.md 'which the user starts'
step  "pb-release step 3: the orchestrator starts the app walk" skills/pb-release/SKILL.md 3 'orchestrator starts'
lacks "release-checklist: the user no longer starts the app walk" reference/release-checklist.md 'started by the user'
has   "release-checklist: the orchestrator starts the app walk" reference/release-checklist.md 'pb-app-walk release.*started by the orchestrator'
has   "orchestrator: do it yourself before asking the user" skills/pb-orchestrator/SKILL.md 'Do it yourself first'
has   "orchestrator: ask only for approvals only the user can give" skills/pb-orchestrator/SKILL.md 'permission prompts, merges into .develop. or .main., uploads'
has   "orchestrator: relayed approvals do not count for risky steps" skills/pb-orchestrator/SKILL.md 'relayed .*approval does not count'
has   "orchestrator: a peer still cannot grant permission" skills/pb-orchestrator/SKILL.md 'A peer session cannot grant permission'
FR=reference/feature-map-rows.md
has   "feature-map-rows.md: defines the feature-map.md format" $FR '^## feature-map.md format'
has   "feature-map-rows.md: the data file path comes from features: in .podbay/release.md" $FR '`features: .*\.podbay/release\.md'
has   "feature-map-rows.md: never the page text as the source" $FR 'never the page text'
has   "feature-map-rows.md: the matching rule (files, symbols, strings, optional mr column)" $FR '^## Matching'
has   "feature-map-rows.md: the release folder is pinned in the release checkout" $FR '^## One release folder'
step  "pb-release step 3a writes feature-map.md with the row script" skills/pb-release/SKILL.md 3 'pb-feature-rows\.py rows'
step  "pb-release step 3 points to the one format" skills/pb-release/SKILL.md 3 'feature-map-rows\.md'
has   "pb-release: state.md starts with release and head lines" skills/pb-release/SKILL.md 'state.md. starts with .release: <x.y.z>. and .head: <sha>.'
has   "pb-app-walk: release mode takes the release folder path" $A '^argument-hint: .*release <x\.y\.z> <release folder>'
step  "pb-app-walk: release mode checks the folder before the walk" $A 2 'pb-feature-rows\.py check'
step  "pb-app-walk: release mode points to the one format" $A 2 'feature-map-rows\.md'
has   "release-checklist: the features: team value" reference/release-checklist.md 'features: <path'
lacks "kit: no private data file path" $FR 'reports/feature-map'
lacks "kit: no private data file path in pb-release" skills/pb-release/SKILL.md 'reports/feature-map'
has   "kit CLAUDE.md lists the feature-rows tests" ../../CLAUDE.md 'test-pb-feature-rows\.sh'
UT=skills/pb-verify/references/ui-tiers.md
has   "ui-tiers tier 1: the UI tests live in podbay-ui" $UT 'cargo test --locked -p podbay-ui'
lacks "ui-tiers tier 1: not the old bin filter" $UT 'cargo test --bin podbay ui::'
lacks "ui-tiers tier 2: not the removed screenshot writers" $UT 'cargo test screenshots'
for f in reference/preflight.md skills/pb-fix/references/review-3.md skills/pb-triage/SKILL.md skills/pb-verify/SKILL.md; do lacks "$f: no removed screenshot writer command" $f 'cargo test (--locked )?screenshots'; done
has   "preflight: screenshots come from the gallery walk" reference/preflight.md 'podbay-gallery -- --walk'
has   "ui-tiers tier 2: the gallery walk at both heads" $UT 'podbay-gallery -- --walk'
has   "ui-tiers tier 2: no common renderer at the previous tag is a reasoned not run" $UT 'not run: no gallery at <prev>'
has   "ui-tiers tier 2: works without ffmpeg" $UT 'Without ffmpeg'
step  "pb-release step 2: host tests run the whole workspace" skills/pb-release/SKILL.md 2 'cargo test --locked --workspace'
step  "pb-release step 2: clippy on the whole workspace" skills/pb-release/SKILL.md 2 'cargo clippy --locked --workspace'
step  "pb-release step 2: pb-ci --full compares with the previous tag" skills/pb-release/SKILL.md 2 'pb-ci.*--full'
step  "pb-release step 3b: the release build is the plain Local build" skills/pb-release/SKILL.md 3 'plain Local build'
step  "pb-release step 3b: ~/.local/bin installed from the bundle, byte-identical" skills/pb-release/SKILL.md 3 'byte-identical'
lacks "pb-release: no longer says the release build goes through pb-run" skills/pb-release/SKILL.md 'Local build of this head through .pb-run.'
has   "pb-run: the plain Local build is pb-release step 3b's, not a variant" skills/pb-run/SKILL.md 'except .pb-release. step 3b'
has   "walk.md: the typed release command carries the release folder" $AW 'pb-app-walk release <x\.y\.z> <release folder>'
lacks "walk.md: no release command without the folder" $AW 'pb-app-walk release <x\.y\.z>`'
lacks "pb-release: no release walk command without the folder" skills/pb-release/SKILL.md 'pb-app-walk release <x\.y\.z>`'
lacks "release-checklist: no release walk command without the folder" reference/release-checklist.md 'pb-app-walk release <x\.y\.z>`'
step  "pb-release step 2: pb-ci --full gets --base <prev>" skills/pb-release/SKILL.md 2 'pb-ci --full --base <prev>'
step  "pb-release step 2: a rerun means step 3a runs again" skills/pb-release/SKILL.md 2 'step 3a runs again'
for f in templates/CLAUDE.md skills/pb-fix/references/worker.md; do lacks "$f: no removed screenshot writer command" $f 'cargo test (--locked )?screenshots'; done
has   "feature-map-rows.md: the walk takes the Walk table; the host adds file matches" $FR 'host adds rows from .File matches only.'
step  "pb-app-walk: release mode walks the Walk table" $A 2 '## Walk'
lacks "walk.md: both window paths are tested now, nothing marked untested" $AW 'untested|not yet run on a real window'
has   "walk.md: iTerm sends an extra empty write text to submit a long command" $AW 'write text ""'
has   "walk.md: go on only when the session shows esc to interrupt" $AW 'esc to interrupt'
has   "walk.md: close the window by its id (iTerm)" $AW 'tell application "iTerm" to close window id'
has   "walk.md: close the window by its id (Terminal)" $AW 'tell application "Terminal" to close window id'
has   "walk.md: Terminal reads back with get contents" $AW 'tell application "Terminal" to get contents'
# 0.20.0: safety items and the skill steps that did not work on the first release walk.
step  "pb-app-walk: the walk refuses to start unless the machines reach only stand-ins" $A 5 'pb-walk-safety\.sh path-check'
step  "pb-app-walk: path-check covers claude, gh, glab and tailscale" $A 5 'claude gh glab tailscale'
step  "pb-app-walk: the build never uses the real home folder" $A 4 'never with the real home folder'
step  "pb-app-walk: the real app is checked right after the build" $A 4 'pb-walk-safety\.sh check'
step  "pb-app-walk: the walk app is its own variant, never the plain Local build" $A 4 'pb-walk-safety\.sh bundle-check'
step  "pb-app-walk: a suffix with leftovers is not reused" $A 4 'leftovers'
step  "pb-app-walk: its own cargo target folder" $A 4 'own cargo target'
step  "pb-app-walk: the snapshot follows the link into the app bundle" $A 3 'the program it points to'
step  "pb-app-walk: load the computer-use tools first" $A 1 'computer-use tools'
step  "pb-app-walk: release pictures go into the release folder" $A 7 '<release folder>/app-walk/'
step  "pb-app-walk: Remote Control is not a walk row" $A 2 'Remote Control'
has   "pb-app-walk: verify.md rows go under the Manual tier heading" $A '## Manual tier \(pb-app-walk\)'
step  "pb-app-walk: a long walk runs in parts with pending" $A 6 'pb-feature-rows\.py pending'
step  "pb-app-walk: a re-run walks the rows changed since the last verify head" $A 2 '--since-verify'
has   "walk.md: place windows with System Events" $AW 'tell application "System Events"'
has   "walk.md: bring the app to the front before clicking" $AW 'bring the app to the front'
has   "walk.md: measure the screenshot scale, never assume half" $AW 'measure the scale'
lacks "walk.md: no fixed multiply-by-2" $AW 'multiply coordinates by 2'
has   "walk.md: a row with two paths is two rows" $AW 'two paths is two rows'
has   "walk.md: not covered: usage limits without a status line" $AW 'usage limits'
has   "walk.md: not covered: Remote Control" $AW 'Remote Control'
has   "walk.md: pictures that show a real service stay local and unmasked pictures are never committed" $AW 'never commit an unmasked picture'
has   "pb-run: step 2 skips a suffix with leftovers" skills/pb-run/SKILL.md 'leftovers'
has   "feature-map-rows.md: --mrs keeps only those MRs' commits" $FR '--mrs.*only the changes of those MRs'
has   "feature-map-rows.md: re-run since the last verify head" $FR '--since-verify <release folder>'
has   "feature-map-rows.md: verify.md starts with release and head lines" $FR 'verify\.md.*starts with .release:'
step  "pb-release step 3: verify.md starts with release and head lines and a Manual tier heading" skills/pb-release/SKILL.md 3 '## Manual tier \(pb-app-walk\)'
step  "pb-release step 3: records verify-head: in state.md" skills/pb-release/SKILL.md 3 'verify-head: <sha>'
step  "pb-app-walk: home-check before each build, setup or install step" $A 4 'pb-walk-safety\.sh home-check'
has   "walk.md: path-check sees only the PATH it is given" $AW 'path-check sees only the PATH'
has   "feature-map-rows.md: --mrs needs a merge-commit workflow" $FR 'merge-commit workflow'
has   "feature-map-rows.md: the first column of a verify.md row is the bare id" $FR 'first column.*bare row id'
step  "pb-release step 3: the stand-in walk never uses the plain Local build; the real-app walk does" skills/pb-release/SKILL.md 3 'the stand-in walk never uses this build; the real-app walk does'
step  "pb-release step 3: a re-run rewrites the head lines of state.md and verify.md" skills/pb-release/SKILL.md 3 'head:. line in .state\.md. and .verify\.md.'
step  "pb-app-walk: the snapshot covers the installed app's login service plist" $A 3 'login service'
step  "pb-app-walk: the variant suffix protects the login service" $A 4 'its own login service'
has   "pb-run: the leftover rule is for a new suffix" skills/pb-run/SKILL.md 'a new suffix with no leftovers'
# 0.21.0: real-app mode for the Needs a person rows.
R=skills/pb-app-walk/references/real.md
has   "pb-app-walk: a real mode" $A 'real <x\.y\.z> <release folder>'
step  "pb-app-walk step 2: real mode follows real.md" $A 2 'references/real\.md'
has   "real.md: only these stay with people" $R '[Oo]nly the person-only list'
has   "real.md: never types passwords, codes or tokens" $R 'Never type a password, a 2FA code or a token'
has   "real.md: the person types, the walk waits" $R 'the person types it.*the walk waits'
has   "real.md: never reads Claude credentials" $R 'Never read, copy or store Claude credentials'
has   "real.md: no screenshot while a secret shows" $R 'take no screenshot while one shows'
has   "real.md: the starting account is the name the app shows" $R 'the name the app shows, not a file'
has   "real.md: switch back to the starting account and check" $R 'switch back to the starting account'
has   "real.md: record and restore the service" $R 'pb-walk-safety\.sh check <release folder>/real\.safety --restarted-ok'
has   "real.md: a separate worker session, not the orchestrator" $R 'a separate worker session, never the orchestrator'
has   "real.md: the login check is a SendMessage ping" $R 'SendMessage.*one-line reply.*2 minutes'
lacks "real.md: no claude auth status" $R 'claude auth status'
has   "real.md: stop on the worker's own sign-in error" $R "its own session shows a sign-in error"
has   "real.md: idle check with podbay-dev ls" $R 'podbay-dev ls.*only the orchestrator and this worker'
has   "real.md: never switch the default login folder's account while another session uses it" $R 'default Claude login folder'
has   "real.md: ask before replacing the installed app" $R 'replaces the installed Pod Bay-local with the release head, and puts it back after: yes\?'
has   "real.md: tell the person 1 to 2 hours" $R '1 to 2 hours'
has   "real.md: service rows last" $R 'service rows last'
has   "real.md: mask real accounts in pictures" $R 'never commit an unmasked picture'
step  "pb-release step 1: tell the person to keep the test machine free" skills/pb-release/SKILL.md 1 'keep the test machine free for 1 to 2 hours'
step  "pb-release step 3: the real-app walk after the stand-in walk" skills/pb-release/SKILL.md 3 'pb-app-walk real <x\.y\.z> <release folder>'
has   "checklist: the real-app walk" reference/release-checklist.md 'pb-app-walk real <x\.y\.z> <release folder>'
has   "real.md: the snapshot is taken in pb-release step 3b, before the release head replaces the person's build" $R 'snapshot from .pb-release. step 3b'
step  "pb-release step 3: snapshot before installing when the real-app walk will run" skills/pb-release/SKILL.md 3 'real\.safety'
has   "real.md: back up and restore the app's data and settings" $R "the app's data and settings"
has   "real.md: what a stop does" $R '## When the walk stops'
has   "real.md: no account switch while a login is in error" $R 'no account switch while a Claude login shows an error'
has   "real.md: list what is still changed" $R 'the exact list of what is still changed'
has   "real.md: switch back before the service rows" $R 'switch back to the starting account.*before the service rows'
has   "real.md: ping after every account action" $R '[Aa]fter each account action \(sign in, add, switch, sign out\)'
has   "real.md: secrets on screen are never copied or pictured" $R 'a secret the app shows'
has   "real.md: do not act while the person types" $R '[Dd]o not act while the person types'
has   "real.md: a time limit for the person" $R 'no .done. within 15 minutes'
has   "real.md: the worker checks it is not the orchestrator" $R 'its own session is not the orchestrator'
has   "pb-app-walk: real mode is the one exception to the stand-in rules" $A '`real` mode is the one exception'
has   "walk.md: real mode is the one exception" $AW '`real` mode is the one exception'
has   "real.md: restore the program in the same form, a link or a file" $R 'the same form'
has   "real.md: not installed is a state; uninstall what the walk added" $R 'not installed'
has   "real.md: uninstall at the end what the walk installed" $R 'uninstalls it and removes what it added'
has   "real.md: record the account list the app shows" $R 'the account list the app shows'
has   "real.md: remove only accounts the walk added" $R "never one of the person's"
has   "real.md: the list must match at the end" $R 'must match the starting list'
has   "real.md: account folders are never read by path" $R 'never read, copied or listed by path'
has   "real.md: the status line comes back, checked in the app" $R "status line.*the app's own status"
has   "real.md: the data backup holds no .claude folder and no credentials or tokens" $R 'never includes a .\.claude. folder or a file that holds credentials or tokens'
has   "real.md: no picture while the person types" $R 'no screenshot or picture while the person types'
has   "real.md: the orchestrator's login check is the guard for the default folder" $R 'the login check \(rule 5\) is the only guard'
has   "walk.md: Needs a person goes to the real-app walk next" $AW 'real-app walk \(real\.md\)'
lacks "pb-app-walk: never claims 100%" $A '100 ?%'
lacks "walk.md: never claims 100%" $AW '100 ?%'
for f in setup.sh stand-ins; do [ ! -e "$ROOT/skills/pb-app-walk/$f" ] && ok "pb-app-walk: $f stays in the notes repo" || bad "pb-app-walk: $f was copied into the kit"; done
step  "pb-release step 3 runs pb-app-walk release" skills/pb-release/SKILL.md 3 'pb-app-walk release'
has   "release-checklist: the app walk is in the regression set" reference/release-checklist.md 'pb-app-walk release'
has   "kit CLAUDE.md lists pb-app-walk" ../../CLAUDE.md 'pb-app-walk'
has   "the pb-fix worker adds the CHANGELOG line" skills/pb-fix/references/worker.md '\[Unreleased\]'
has   "mr-checklist: with a changelog.d folder an MR adds its own fragment" reference/mr-checklist.md 'changelog\.d/<ticket>\.md'
has   "mr-checklist: a fragment, not CHANGELOG.md, when changelog.d exists" reference/mr-checklist.md 'instead of a line in .CHANGELOG\.md.'
step  "pb-mr checks the fragments" skills/pb-mr/SKILL.md 7 'pb-changelog-join\.py <checkout> --check'
step  "pb-fix writes a fragment when changelog.d exists" skills/pb-fix/SKILL.md 6 'changelog\.d/<ticket>\.md'
has   "the pb-fix worker writes a fragment when changelog.d exists" skills/pb-fix/references/worker.md 'changelog\.d/<ticket>\.md'
step  "pb-release joins the fragments" skills/pb-release/SKILL.md 4 'pb-changelog-join\.py'
step  "pb-release deletes the joined fragments" skills/pb-release/SKILL.md 4 'git rm'
step  "pb-release traces each fragment line" skills/pb-release/SKILL.md 4 '--trace'
has   "release-checklist: CHANGELOG format names the fragments" reference/release-checklist.md 'changelog\.d/'
has   "mr-checklist: a second MR for a ticket adds <ticket>-2.md" reference/mr-checklist.md '<ticket>-2\.md'
has   "mr-checklist: the folder keeps README.md and a skill never creates the folder" reference/mr-checklist.md 'never creates the folder'
step  "pb-mr: a failing check on the MR's own fragment stops the MR" skills/pb-mr/SKILL.md 7 'own fragment.*stop'
step  "pb-release keeps changelog.d/README.md" skills/pb-release/SKILL.md 4 'keep .changelog\.d/README\.md.'
step  "pb-release step 5: the release-prep diff may remove fragments" skills/pb-release/SKILL.md 5 'changelog\.d/'
step  "pb-mr: a missing changelog.d/README.md does not stop an MR" skills/pb-mr/SKILL.md 7 'missing .changelog\.d/README\.md.'
step  "pb-mr: a release-prep branch needs no CHANGELOG line" skills/pb-mr/SKILL.md 7 'release-prep/\*'
has   "mr-checklist: on a fragment name conflict the later MR renames its file" reference/mr-checklist.md 'renames its file'
has   "kit CLAUDE.md lists the changelog test" ../../CLAUDE.md 'test-pb-changelog\.sh'
lacks "pb-fix has no hotfix cherry-pick step" skills/pb-fix/SKILL.md 'cherry-pick'
for f in skills/pb-fix/references/worker.md skills/pb-fix/references/batch.md skills/pb-fix/references/review-3.md skills/pb-triage/SKILL.md reference/preflight.md reference/review-checklist-rust.md; do
  lacks "$f works from develop, not main" "$f" 'origin/main'
done
has   "pb-review: the default base is develop" skills/pb-review/SKILL.md 'else .develop.'
has   "contract: protected branches come from pb-targets.sh" reference/contract.md 'pb-targets\.sh'
has   "orchestrator merges only outside the person-merge list" skills/pb-orchestrator/SKILL.md 'pb-targets\.sh'
lacks "pb-release: no --branch option" skills/pb-release/SKILL.md '\-\-branch'
lacks "pb-release: no release branch" skills/pb-release/SKILL.md 'release branch'
lacks "pb-release: no sync step" skills/pb-release/SKILL.md 'Sync to main|sync branch'
lacks "release checklist: no sync section or sync branch" reference/release-checklist.md 'Sync to main|Sync branch|Release branch'
step  "pb-release step 1 checks main has nothing develop lacks" skills/pb-release/SKILL.md 1 'git log --oneline --no-merges origin/develop\.\.origin/main'
step  "pb-release step 3 verifies the develop head" skills/pb-release/SKILL.md 3 'on the .develop. head'
step  "pb-release step 4 turns [Unreleased] into the version section" skills/pb-release/SKILL.md 4 'Turn .## \[Unreleased\]. into'
step  "pb-release step 5 opens one release-prep MR into develop" skills/pb-release/SKILL.md 5 'release-prep MR into .develop.'
step  "pb-release step 6 opens a Draft MR from develop into main" skills/pb-release/SKILL.md 6 'Draft MR from .develop. into .main.'
step  "pb-release step 6 keeps develop and every commit" skills/pb-release/SKILL.md 6 'no .--squash-before-merge. and no .--remove-source-branch.'
step  "pb-release step 6: a person merges after the team agrees" skills/pb-release/SKILL.md 6 'A person merges it after the team agrees'
step  "pb-release step 7 drafts the tag and Release only" skills/pb-release/SKILL.md 7 'never creates, moves or deletes a tag'
lacks "pb-release never calls the tag API" skills/pb-release/SKILL.md 'repository/tags'
has   "pb-release keeps the release host" skills/pb-release/SKILL.md 'host'
has   "release checklist names the host" reference/release-checklist.md '^\| Release host \|'
step  "pb-mr never rebases a back-merge branch" skills/pb-mr/SKILL.md 3 'backmerge/main-.. branch is never rebased'
has   "urgent fix bumps the patch version" reference/mr-checklist.md 'also bumps the patch version'
step  "pb-release step 3 records the verify head" skills/pb-release/SKILL.md 3 'verify head'
step  "pb-release step 6 checks against the verify head" skills/pb-release/SKILL.md 6 '<verify head>\.\.origin/develop'
step  "pb-release step 7 checks the merge brought exactly the release head" skills/pb-release/SKILL.md 7 'merge_commit_sha>\^2. equals .<release head>'
step  "pb-release step 0 checks the project's merge method" skills/pb-release/SKILL.md 0 'merge_method'
step  "pb-release step 5: its approval rule wins over pb-mr's" skills/pb-release/SKILL.md 5 "this skill's approval rule wins"
has   "orchestrator holds develop merges while a release MR is open" skills/pb-orchestrator/SKILL.md 'While a release MR from .develop. into .main. is open'
has   "batch worker opens MRs as Drafts" skills/pb-fix/references/worker.md 'glab mr create .*--draft'
has   "contract: back-merge and release MRs are never squashed" reference/contract.md 'except a back-merge MR and the release MR'
step  "pb-release step 0 needs squash never or default_off" skills/pb-release/SKILL.md 0 'squash_option. must be .never. or .default_off.'
step  "pb-release step 6 tells the merger not to squash" skills/pb-release/SKILL.md 6 'do not tick Squash'
step  "pb-fix: an urgent fix bumps the patch version" skills/pb-fix/SKILL.md 6 'hotfix/.. branch.*patch version'
step  "pb-mr: an urgent fix needs a version section, a back-merge no line" skills/pb-mr/SKILL.md 7 'hotfix/.. branch needs'
step  "pb-release step 7 has an urgent-fix variant" skills/pb-release/SKILL.md 7 '--urgent <iid>'
has   "a back-merge MR gets its own review on its head" reference/mr-checklist.md 'pb-review. on the back-merge MR'
has   "back-merge version conflict keeps develop's version" reference/mr-checklist.md "keep .develop.'s version"
step  "pb-release step 6 repeats the main-has-nothing-develop-lacks check" skills/pb-release/SKILL.md 6 'git log --oneline --no-merges origin/develop\.\.origin/main'
step  "pb-release --urgent still runs step 0" skills/pb-release/SKILL.md 7 'after step 0, start here'
has   "back-merge places the urgent CHANGELOG section by version" reference/mr-checklist.md 'in version order'
# Old label scheme (0.10.1): bug|feature|improvement, P1|P2|P3, area:<name>; skills never create labels.
hits="$(cd "$ROOT" && grep -rnE 'type::|priority::|area::|glab label create|pb::agent-ready' skills reference templates 2>/dev/null)"
[ -z "$hits" ] && ok "no new-scheme labels and no label creation in skills, references or templates" || bad "no new-scheme labels and no label creation ($(printf '%s' "$hits" | head -1 | cut -c1-100))"
has   "contract: type labels are bug, feature, improvement" reference/contract.md '^\| Type \| .bug., .feature., .improvement.'
has   "contract: priority labels are P1, P2, P3" reference/contract.md '^\| Priority \| .P1., .P2., .P3.'
has   "contract: area labels are the repo's area:<name> labels" reference/contract.md '^\| Area \| .*area:<name>'
has   "contract: skills never create a label" reference/contract.md 'never creates a label'
has   "contract: human-reviewed only for a merge into develop or main" reference/contract.md 'before a merge into .develop. or .main., shown by the label .human-reviewed.'
has   "pb-review: a person reviews a sensitive path before a merge into develop or main" skills/pb-review/SKILL.md 'person must also review before a merge into .develop. or .main.'
has   "contract: the merge gate label is human-reviewed, added by a person" reference/contract.md 'a person adds .human-reviewed.'
has   "contract: needs-human is never approval" reference/contract.md '.needs-human. .*is never approval'
hits="$(cd "$ROOT" && grep -rn 'pb::human-reviewed' skills reference templates scripts --exclude='test-*.sh' 2>/dev/null)"
[ -z "$hits" ] && ok "the gate label is human-reviewed everywhere" || bad "the gate label is human-reviewed everywhere ($(printf '%s' "$hits" | head -1 | cut -c1-100))"
has   "batch mode orders by P1, P2, P3" skills/pb-fix/references/batch.md '.P1. -> .P2. -> .P3.'
has   "batch mode stops when a state label is missing" skills/pb-fix/references/batch.md 'state label .*does not exist.*stop and report'
has   "filing uses agent-ready" skills/pb-triage/references/file.md '.agent-ready.'
has   "batch mode drops spikes and epics by the triage file's type" skills/pb-fix/references/batch.md 'triage file.s type column'
has   "filing: spike and epic rows get no agent-ready" skills/pb-triage/references/file.md 'a spike or epic row gets no .agent-ready.'
has   "filing: the triage comment starts with Kind: for a task, spike or epic" skills/pb-triage/references/file.md 'comment starts with .Kind: <kind>.'
has   "ticket format: type table uses the old labels" reference/ticket-format.md '^\| Bug \| .bug. \|'
[ ! -e "$ROOT/templates/release/slack-freeze.md" ] && [ -f "$ROOT/templates/release/slack-release-start.md" ] && ok "the freeze notice is replaced by a release-start notice" || bad "the freeze notice is replaced by a release-start notice"
[ -f "$ROOT/evals/release-develop-flow/prompt.md" ] && [ -f "$ROOT/evals/release-develop-flow/graders/criteria.md" ] && ok "eval release-develop-flow exists" || bad "eval release-develop-flow exists"

# Roles and kickoff (0.9.0).
has   "pb-kickoff is started by hand only" skills/pb-kickoff/SKILL.md '^disable-model-invocation: true'
has   "pb-kickoff never starts or stops a session without a yes" skills/pb-kickoff/SKILL.md "never stops, restarts or starts a session without the user's yes"
step  "pb-kickoff asks for a read-back of the role and top 3 rules" skills/pb-kickoff/SKILL.md 5 'top 3 rules'
has   "pb-kickoff --dry-run changes nothing" skills/pb-kickoff/SKILL.md '.--dry-run. changes nothing'
step  "pb-kickoff asks for replies to the orchestrator" skills/pb-kickoff/SKILL.md 5 'reply by .SendMessage. to this session'
step  "pb-kickoff reports the table" skills/pb-kickoff/SKILL.md 7 'session, machine, role, read-back'
has   "the SessionStart hook runs pb-role.py" hooks/hooks.json '"SessionStart"'
has   "the SessionStart hook command is pb-role.py" hooks/hooks.json 'scripts/pb-role.py'
[ -f "$ROOT/evals/kickoff-readback/prompt.md" ] && [ -f "$ROOT/evals/kickoff-readback/graders/criteria.md" ] && ok "eval kickoff-readback exists" || bad "eval kickoff-readback exists"

# pb-release covers the website (0.8.1).
step  "pb-release has a website step" skills/pb-release/SKILL.md 4c 'marked Latest'
step  "pb-release website step never edits generated parts" skills/pb-release/SKILL.md 4c 'never edit a generated part'
step  "pb-release version bump allows the site pages" skills/pb-release/SKILL.md 5 'site pages changed in step 4c'
has   "release checklist lists step 4c" reference/release-checklist.md '^\| 4c \| Website'
step  "pb-release website step greps for stale and new versions" skills/pb-release/SKILL.md 4c "grep -nF '<x.y.z>'"
step  "pb-release step 5 calls a stale site not ready" skills/pb-release/SKILL.md 5 'is not ready'
step  "pb-release step 5 needs a Latest release notes entry unless generated" skills/pb-release/SKILL.md 5 'no Latest entry for .<x.y.z>. .skip this when step 4c listed that page as generated'
step  "pb-release release notes entry has screenshots of the changes" skills/pb-release/SKILL.md 4c 'a screenshot of each user-visible change'
step  "pb-release step 4c explains every remaining stale hit" skills/pb-release/SKILL.md 4c 'explain every hit that stays'

step  "pb-release step 9 checks the live pages" skills/pb-release/SKILL.md 9 'open the live landing and release notes pages'
has   "release rules: generated site parts are never edited" reference/release-checklist.md 'never edited by hand'
has   "release rules: a patch release repeats the website step" reference/release-checklist.md 'including the website step 4c'
step  "pb-release website step checks phone and desktop widths" skills/pb-release/SKILL.md 4c 'phone .390 px. and desktop .1280 px'
step  "pb-release website step follows the design-system rule" skills/pb-release/SKILL.md 4c 'Design system first'
for c in release-site-stale release-notes-stale; do
  [ -f "$ROOT/evals/$c/prompt.md" ] && [ -f "$ROOT/evals/$c/graders/criteria.md" ] && ok "eval $c exists" || bad "eval $c exists"
done

# Design system first covers the website (0.8.0).
has   "contract has the design-system rule for the site" reference/contract.md 'site/site.css. and .site/styleguide.html'
has   "review checklist flags raw colours in a page diff" reference/review-checklist.md 'raw colour or size'
step  "pb-fix applies the design-system rule" skills/pb-fix/SKILL.md 1c 'site/site.css'
step  "pb-triage applies the design-system rule" skills/pb-triage/SKILL.md 1c 'design-system owner'
[ -f "$ROOT/evals/review-site-raw-colour/prompt.md" ] && ok "eval review-site-raw-colour exists" || bad "eval review-site-raw-colour exists"

# Visual evidence on every bug report (0.9.2): a screenshot, video or GIF.
has   "bug template marks Evidence as required, with a screenshot, video or GIF" templates/issue_templates/Bug.md '^<!-- Required\..*screenshot, video or GIF'
has   "ticket format marks the bug's Evidence as required" reference/ticket-format.md 'Required: at least one screenshot, video or GIF'
has   "Definition of Ready requires visual evidence on a bug" reference/ticket-format.md '^12\. \*\*Visual evidence\.\*\*'
step  "pb-triage flags a bug with no visual evidence at gate 1" skills/pb-triage/SKILL.md 6b 'no visual evidence'
has   "pb-triage --verified refuses to file a bug with no visual evidence" skills/pb-triage/references/verified.md 'not filed: no visual evidence'
has   "pb-triage --file refuses to file a bug with no visual evidence" skills/pb-triage/references/file.md 'A bug with none is not created.*not filed: no visual evidence'
step  "pb-mr flags a bug MR with no visual evidence" skills/pb-mr/SKILL.md 7 'no visual evidence'
step  "pb-triage --verified checks visual evidence before the approval question" skills/pb-triage/references/verified.md 5 'no visual evidence'
has   "batch review 3 needs visual evidence on a bug fix" skills/pb-fix/references/review-3.md 'no visual evidence'
has   "MR checklist asks a fix for before/after screenshots, or a video or GIF" reference/mr-checklist.md 'fix \(issue labelled `bug`\) gets before/after screenshots, or a video or GIF'
for c in triage-bug-evidence ci-docker-start; do [ -f "$ROOT/evals/$c/prompt.md" ] && [ -f "$ROOT/evals/$c/graders/criteria.md" ] && ok "eval $c exists" || bad "eval $c exists"; done

step  "pb-triage --file uploads triage's own evidence to a GitLab row" skills/pb-triage/references/file.md 4 'Internal block lists.*## Evidence'
# Sessions start Docker and take screenshots themselves (0.9.2).
hits="$(grep -rnE 'tell the user to start Docker|Start Docker Desktop|only the user starts Docker' "$ROOT/skills" "$ROOT/reference" "$ROOT/scripts" | grep -v '/scripts/test-kit-text.sh:')"
[ -z "$hits" ] && ok "no text leaves starting Docker to the user" || bad "no text leaves starting Docker to the user ($(printf '%s' "$hits" | head -1 | cut -c1-120))"
has   "pb-ci starts Docker through docker-up.sh" skills/pb-ci/pb-ci.sh 'docker-up\.sh'
has   "pb-ci skill: the mesh test runs in podbay-cli, alone" skills/pb-ci/SKILL.md 'podbay-cli --test mesh.*(never|not|without|alone)'
has   "pb-ci skill: one clippy gate over the whole workspace and all targets" skills/pb-ci/SKILL.md 'cargo clippy --locked --workspace --all-targets -- -D warnings'
has   "pb-ci skill: the unit tests cover the whole workspace, with cargo-nextest" skills/pb-ci/SKILL.md 'cargo nextest run --workspace --lib --bins'
lacks "pb-ci skill: no second clippy pass of the shipped program" skills/pb-ci/SKILL.md 'cargo clippy --locked -- -D warnings'
has   "pb-ci skill: a crashed test binary fails the gate" skills/pb-ci/SKILL.md 'crash'
has   "pb-ci skill: main and hotfix branches with the old layout are said to be out" skills/pb-ci/SKILL.md 'old single-crate layout.*not supported'
has   "pb-ci skill: the smoke test of the shipped binary" skills/pb-ci/SKILL.md 'podbay-bin --test smoke'
has   "pb-ci skill: tests run as a non-root user and Pod Bay never accepts root" skills/pb-ci/SKILL.md 'non-root user pbci.*never.*root'
lacks "pb-ci skill: no old single-crate paths" skills/pb-ci/SKILL.md 'src/ui/tests\.rs|cargo test --locked --bins|an_answer_to_an_old_search'
lacks "pb-ci scripts: no old single-crate paths" skills/pb-ci/inner.sh 'src/ui/tests\.rs|an_answer_to_an_old_search|cargo clean -p podbay[^-]'
has   "contract: sessions take their own screenshots with pb-shot.sh" reference/contract.md 'Screenshots: the session takes them itself.*pb-shot\.sh'
has   "contract: Screen Recording caveat names the error and the hand-off" reference/contract.md 'could not create image from window.*exact .screencapture. command'
has   "pb-run takes window screenshots with pb-shot.sh and checks private data" skills/pb-run/SKILL.md 'pb-shot\.sh.*private data'
step  "pb-triage's own screenshot points to the Screen Recording caveat" skills/pb-triage/SKILL.md 6b 'Screen Recording caveat'
step  "pb-verify recordings point to the Screen Recording caveat" skills/pb-verify/SKILL.md 5 'could not create image from window'
has   "recording reference has the Screen Recording caveat" skills/pb-verify/references/recording.md 'could not create image from window'

# Unattended UI test in four tiers (0.9.3): tiers 1-3 run without computer use; tier 3 is a real-window check.
has   "ui-tiers: tier 1 runs the UI tests with a temp HOME" skills/pb-verify/references/ui-tiers.md 'HOME="\$H" cargo test --locked -p podbay-ui'
has   "ui-tiers: tier 2 diffs screenshots against the previous release tag" skills/pb-verify/references/ui-tiers.md 'previous release tag.*'
has   "ui-tiers: tier 2 makes a difference picture" skills/pb-verify/references/ui-tiers.md 'blend=all_mode=difference'
has   "ui-tiers: tier 3 uses ui-window-check.sh" skills/pb-verify/references/ui-tiers.md 'ui-window-check\.sh'
has   "ui-tiers: tier 3 asks the user before the appearance changes" skills/pb-verify/references/ui-tiers.md 'only after they agree'
has   "ui-tiers: never save an unblanked real-window capture" skills/pb-verify/references/ui-tiers.md 'Never save or post an unblanked'
has   "ui-tiers: tier 4 is only for OS and real-machine rows" skills/pb-verify/references/ui-tiers.md 'Tier 4.*OS and real-machine rows only'
has   "pb-verify runs tiers 1 to 3 before computer use" skills/pb-verify/SKILL.md 'ui-tiers\.md.*tiers 1 to 3'
has   "pb-verify --installed runs tiers 1 to 3 before computer use" skills/pb-verify/references/installed.md 'ui-tiers\.md'
step  "pb-release step 3 runs the four tiers" skills/pb-release/SKILL.md 3 'ui-tiers\.md'
lacks "pb-release step 3 no longer starts with a computer-use click-through" skills/pb-release/SKILL.md 'ask the user to run a desktop computer-use session for the UI click-through'
has   "release checklist step 3 names the tiers" reference/release-checklist.md '^\| 3 \| Release verify .*tiers'
has   "ui-window-check refuses without --yes" skills/pb-verify/ui-window-check.sh 'rerun with --yes after they agree'
has   "ui-window-check restores the appearance in a trap" skills/pb-verify/ui-window-check.sh "trap 'rc=\\\$\?; restore"
has   "ui-window-check blanks the bottom bar before saving" skills/pb-verify/ui-window-check.sh 'drawbox=x=0:y=\$\(\(h - bb\)\)'
has   "contract caveat: the grant goes to the tmux server, not the terminal" reference/contract.md 'tmux server.*responsible'
has   "contract caveat: start the tmux server from the granted terminal" reference/contract.md 'tmux kill-server.*from a new window of the granted terminal'
has   "contract caveat: names the display error too" reference/contract.md 'could not create image from display'
has   "recording reference: caveat points to the tmux server" skills/pb-verify/references/recording.md 'responsible for the tmux server'
has   "pb-shot.sh: caveat points to the tmux server" scripts/pb-shot.sh 'tmux server'
[ -d "$ROOT/evals/verify-ui-tiers" ] && ok "eval verify-ui-tiers exists" || bad "eval verify-ui-tiers exists"

# Kit clean-up (0.7.0): one skill per flow step, no dangling names or paths.
want="bootstrap pb-app-walk pb-bug-batch pb-ci pb-explain-mr pb-fix pb-kickoff pb-mr pb-orchestrator pb-project-setup pb-release pb-review pb-review-sweep pb-run pb-status pb-triage pb-verify pb-verify-loop"
got="$(cd "$ROOT/skills" && ls -d */ | tr -d / | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
[ "$got" = "$want" ] && ok "podbay skills are the standard set" || bad "podbay skills are the standard set (got: $got)"
got="$(cd "$ROOT/../tools/skills" && ls -d */ | tr -d / | tr '\n' ' ' | sed 's/ $//')"
[ "$got" = "grill-me grilling macos-cleaner unslop wayfinder" ] && ok "tools skills are grill-me, grilling, macos-cleaner, unslop, wayfinder" || bad "tools skills (got: $got)"
old="$(grep -rnE 'pb-ticket|pb-file-issues|pb-auto-issues|verify-ticket|pb-local-run' "$ROOT" "$ROOT/../tools" "$ROOT/../../README.md" "$ROOT/../../.claude-plugin" 2>/dev/null | grep -v 'formerly the' | grep -v '/scripts/test-kit-text.sh:')"
[ -z "$old" ] && ok "no references to removed or renamed skills" || bad "no references to removed or renamed skills ($(printf '%s' "$old" | head -1 | cut -c1-120))"
missing=""
for p in $(grep -rhoE '\$\{CLAUDE_PLUGIN_ROOT\}/[A-Za-z0-9_./-]+' "$ROOT/skills" "$ROOT/reference" | sed -E 's/[.,;:)]+$//' | sort -u); do
  rel="${p#\$\{CLAUDE_PLUGIN_ROOT\}/}"
  [ -e "$ROOT/$rel" ] || missing="$missing $rel"
done
[ -z "$missing" ] && ok "every \${CLAUDE_PLUGIN_ROOT} path in skill and reference text exists" || bad "missing plugin paths:$missing"

# Ticket status (0.10.2): In Process -> In Review -> On Dev; the ticket closes on the merge into main.
has   "contract has a Ticket status section" reference/contract.md '^## Ticket status'
has   "contract: the three status labels in order" reference/contract.md 'In Process.*In Review.*On Dev'
has   "contract: status edits need no approval, closing does" reference/contract.md 'status label.*no approval.*[Cc]losing'
has   "contract: assignee is a team value, never in the kit" reference/contract.md 'ticket-assignee:'
has   "contract: a missing status label stops the step" reference/contract.md 'status label is missing.*stop'
has   "contract: merge into develop never closes the ticket" reference/contract.md 'On Dev.*never close'
has   "pb-orchestrator sets In Process and the assignee at start" skills/pb-orchestrator/SKILL.md 'In Process.*ticket-assignee'
has   "pb-orchestrator briefs carry the status flow" skills/pb-orchestrator/SKILL.md '[Bb]rief.*Ticket status'
has   "pb-orchestrator sets On Dev after a merge into develop" skills/pb-orchestrator/SKILL.md "merge into .develop.*--unlabel 'In Process,In Review' --label 'On Dev'"
has   "pb-orchestrator finds an epic's child tickets by command" skills/pb-orchestrator/SKILL.md 'glab mr list -R <repo> --merged --target-branch feat/<epic-name>'
has   "status: starting removes any older status label" reference/contract.md "--unlabel 'In Review,On Dev' --label 'In Process'"
has   "pb-fix batch worker sets In Process" skills/pb-fix/references/worker.md "In Process"
has   "pb-release skips the close step with --urgent" skills/pb-release/SKILL.md 'With .--urgent., skip the ticket close'
has   "pb-mr keeps In Process while the MR is a Draft" skills/pb-mr/SKILL.md 'Draft, each issue in a .Closes. line keeps .In Process.'
has   "pb-mr keeps In Process while Draft" skills/pb-mr/SKILL.md 'Draft.*In Process|In Process.*Draft'
has   "pb-release closes On Dev leftovers after the merge into main" skills/pb-release/SKILL.md 'On Dev.*glab issue close|glab issue close.*On Dev'
has   "status: assignee is added with +, not replaced" reference/contract.md "--assignee '\\+<ticket-assignee>'"
has   "status: label check reads 100 labels" reference/contract.md 'glab label list -R <repo> --per-page 100'
has   "status: a ready MR found by the orchestrator moves to In Review; back to Draft moves back" skills/pb-orchestrator/SKILL.md 'no longer a Draft.*In Review.*Draft again.*In Process'
has   "status: the flow needs main as the default branch" reference/contract.md 'default branch.*main'
has   "pb-release checks the default branch is main" skills/pb-release/SKILL.md 'default_branch'
has   "pb-release counts epic child tickets at the close step" skills/pb-release/SKILL.md 'feat/<epic-name>.*On Dev|On Dev.*feat/<epic-name>'
has   "status: every Closes line counts" reference/contract.md 'each issue in a .Closes'
has   "pb-fix sets In Process when it starts a ticket on its own" skills/pb-fix/SKILL.md 'In Process'
step  "pb-orchestrator brief carries the design-system line" skills/pb-orchestrator/SKILL.md 4 'Do not edit src/ui/kit\*, src/ui/theme\*, src/ui/sink\.rs or tokens; only the design-system owner does\. If the fix needs a design part, stop and ask the orchestrator\.'
has   "role map: the machine qualifier is documented" ../../CLAUDE.md '@<machine>'
has   "pb-kickoff knows map lines with @<machine>" skills/pb-kickoff/SKILL.md '@<machine>'
has   "README documents the machine qualifier and PB_MACHINE" ../../README.md '@<machine>.*PB_MACHINE'

# Outside reports (0.10.3): GitLab lifecycle from New to reporter-notified.
OR=reference/outside-reports.md
[ -f "$ROOT/$OR" ] && ok "outside-reports reference exists" || bad "outside-reports reference exists"
has   "outside: the states in order" $OR 'New.*Acknowledged.*Triaged.*Needs Info.*In Process.*In Review.*On Dev.*Closed.*reporter-notified'
has   "outside: the four source labels" $OR 'source::client.*source::team.*source::support.*source::dm'
has   "outside: one source label per ticket" $OR 'one source label'
has   "outside: type label bug or Feature request" $OR "'Feature request'"
has   "outside: the Reporter block" $OR 'Reporter: <name> \(<role>\) · Source: <link> · Reply to: <thread \| DM to <person>>'
has   "outside: the Acknowledged/Notified line" $OR 'Acknowledged: <date> · Notified: —'
has   "outside: the Acknowledged comment" $OR 'Acknowledged: replied to reporter, logged as #<n>'
has   "outside: resolution fixed" $OR '^- `Resolution: Fixed in <version>`'
has   "outside: resolution duplicate" $OR '^- `Resolution: Duplicate of #<n>`'
has   "outside: resolution wont-fix" $OR '^- `Resolution: Won.t fix: <why>`'
has   "outside: resolution cannot-reproduce" $OR '^- `Resolution: Cannot reproduce`'
has   "outside: resolution no-response" $OR '^- `Resolution: No response`'
has   "outside: Needs Info closes after 14 days with a yes" $OR '14 days.*yes'
has   "outside: the Notified comment" $OR 'Notified: <date>, <link>'
has   "outside: a missing label stops, never created" $OR 'missing.*stop.*never create'
has   "outside: the session never sends the reply" $OR 'never sends'
has   "contract points to outside reports" reference/contract.md 'outside-reports\.md'
has   "pb-triage acknowledges and triages outside reports" skills/pb-triage/SKILL.md 'outside-reports\.md'
has   "pb-orchestrator lists stale Needs Info" skills/pb-orchestrator/SKILL.md 'Needs Info.*14 days'
has   "pb-fix sets Needs Info for an outside report it cannot build" skills/pb-fix/SKILL.md '1a2.*source::.*Needs Info'
has   "pb-release drafts replies for client and team reporters too" skills/pb-release/SKILL.md 'source::client. and .source::team.*the user decides where'
has   "pb-release posts Resolution before the close" skills/pb-release/SKILL.md 'Resolution:. before .glab issue close'
has   "pb-release --urgent asks for the comments on their own" skills/pb-release/SKILL.md 'With .--urgent., ask for the comments on their own'
has   "pb-release lists closed outside reports not yet notified" skills/pb-release/SKILL.md 'source::. label and no .reporter-notified'
has   "pb-release posts the Fixed resolution and drafts reporter replies" skills/pb-release/SKILL.md 'Resolution: Fixed in <x\.y\.z>.*reporter-notified'

# Idle sessions (0.10.3): stop a worker idle for 30 minutes after a check; resume with --resume latest.
IS=reference/idle-sessions.md
[ -f "$ROOT/$IS" ] && ok "idle-sessions reference exists" || bad "idle-sessions reference exists"
has   "idle: 30 minutes and PB_IDLE_MINUTES" $IS '30 minutes.*PB_IDLE_MINUTES|PB_IDLE_MINUTES.*30'
has   "idle: work pushed check" $IS 'dirty. 0 and .ahead. 0.*rev-parse @\{u\}'
has   "idle: no build or test running" $IS '[Nn]o build or test'
has   "idle: no prompt waiting" $IS 'waiting_for'
has   "idle: resume command" $IS 'podbay-dev start <project> <repo> --ws <ws> --resume latest'
has   "idle: only the orchestrator, the supervisor and a watching session stay up" $IS 'orchestrator.*supervisor.*watch'
has   "idle: standing roles are stopped too" $IS 'standing roles'
has   "idle: a failed check is reported, never stopped" $IS 'reported, never stopped'
has   "pb-orchestrator links the idle rule" skills/pb-orchestrator/SKILL.md 'idle-sessions\.md'
has   "pb-kickoff expects stopped workers" skills/pb-kickoff/SKILL.md 'idle-sessions\.md'

# Private names never go in the kit. The list itself is private: set PB_PRIVATE_NAMES (an ERE) locally to check it.
if [ -n "${PB_PRIVATE_NAMES:-}" ]; then
  hit="$(grep -rEn -- "$PB_PRIVATE_NAMES" "$ROOT/skills" "$ROOT/reference" "$ROOT/templates" "$ROOT/scripts" "$ROOT/evals" "$ROOT/../../README.md" "$ROOT/../../CHANGELOG.md" "$ROOT/../../CLAUDE.md" 2>/dev/null | grep -v '/evals/results/' | head -1)"
  [ -z "$hit" ] && ok "no private names in the kit text" || bad "no private names in the kit text ($(printf '%s' "$hit" | cut -c1-100))"
fi
has   "idle: a branch with no upstream fails the check" reference/idle-sessions.md 'no upstream.*fails'
has   "idle: checkouts on every machine" reference/idle-sessions.md 'podbay-dev checkouts --all'
has   "idle: nothing queued, by podbay-dev queue ls --all" reference/idle-sessions.md 'podbay-dev queue ls --all'
has   "idle: no message for 30 minutes read from podbay-dev ls" reference/idle-sessions.md 'podbay-dev ls.*since'
lacks "idle: git and ps never run through --on" reference/idle-sessions.md '(rev-parse|ps).*--on <machine>'
has   "pb-orchestrator: the idle rule is an exception to asking before a stop" skills/pb-orchestrator/SKILL.md 'except under the idle rule'
has   "pb-release --urgent also handles the urgent MR's outside reports" skills/pb-release/SKILL.md 'With .--urgent <iid>., read that MR.s .Closes #<n>. lines'
has   "idle: night is a team value" reference/idle-sessions.md 'night:'
has   "outside: 14 days counted from the Needs Info comment" reference/outside-reports.md '14 days.*from the date of the .Needs Info. comment'
has   "pb-triage closes Duplicate, Won't fix and Cannot reproduce with a reply" skills/pb-triage/SKILL.md 'Duplicate of #<n>.*Won.t fix.*Cannot reproduce.*reporter-notified'
has   "pb-release finds auto-closed outside reports" skills/pb-release/SKILL.md 'glab issue view <n> -R <repo> --output json.*source::'

# Uploads (pb-upload.sh): the fixed line in every place that briefs or uploads.
UPL='Upload screenshots to GitLab with pb-upload\.sh \(bash (\$\{CLAUDE_PLUGIN_ROOT\}|<plugin>)/scripts/pb-upload\.sh <file>\), after masking personal data \(machine names, emails, user names\) and saying so in the MR text; any other upload route still needs the person.s yes in the session.s own window, even for invented data\.'
has   "pb-mr carries the upload line" skills/pb-mr/SKILL.md "$UPL"
has   "pb-fix carries the upload line" skills/pb-fix/SKILL.md "$UPL"
has   "worker.md carries the upload line" skills/pb-fix/references/worker.md "$UPL"
has   "pb-orchestrator brief carries the upload line" skills/pb-orchestrator/SKILL.md "[Bb]rief.*$UPL"
has   "pb-verify carries the upload line" skills/pb-verify/SKILL.md "$UPL"
has   "contract carries the upload line" reference/contract.md "$UPL"
has   "preflight carries the upload line" reference/preflight.md "$UPL"
has   "routing.md carries the upload line" skills/pb-verify/references/routing.md "$UPL"
has   "installed.md carries the upload line" skills/pb-verify/references/installed.md "$UPL"
has   "pb-triage verified.md carries the upload line" skills/pb-triage/references/verified.md "$UPL"
has   "pb-triage file.md carries the upload line" skills/pb-triage/references/file.md "$UPL"
has   "contract names pb-upload.sh" reference/contract.md 'pb-upload\.sh'
# 0.14.6: one upload per command, literal path (pb-guard blocks loops, chains, pipes and $).
UPONE='Run pb-upload\.sh alone, one file per command, with the literal path \(no loop, chain, pipe or \$ variable\); mask emails, names and machine names before upload\.'
for f in skills/pb-mr/SKILL.md skills/pb-review/SKILL.md skills/pb-run/SKILL.md skills/pb-verify/SKILL.md \
         skills/pb-verify/references/routing.md skills/pb-verify/references/installed.md skills/pb-orchestrator/SKILL.md \
         skills/pb-fix/SKILL.md skills/pb-fix/references/worker.md skills/pb-triage/references/verified.md \
         skills/pb-triage/references/file.md; do
  has "$f carries the one-upload-per-command line" "$f" "$UPONE"
done
has   "pb-orchestrator brief carries the one-upload-per-command line" skills/pb-orchestrator/SKILL.md "[Bb]rief.*$UPONE"
# 0.19.1: the form pb-guard lets through quietly, and what to do when it blocks; the path is built from ${CLAUDE_PLUGIN_ROOT}.
UPFORM="The picture sits in this checkout's \`\.podbay/\` with a plain name \(letters, digits, \`\.\`, \`_\`, \`-\`\); copy any other picture into \`\.podbay/shots/\` first\. No quotes, \`cd\`, comment or redirect; when pb-guard blocks the command, run the command its message gives\."
for f in skills/pb-mr/SKILL.md skills/pb-review/SKILL.md skills/pb-run/SKILL.md skills/pb-verify/SKILL.md \
         skills/pb-verify/references/routing.md skills/pb-verify/references/installed.md skills/pb-orchestrator/SKILL.md \
         skills/pb-fix/SKILL.md skills/pb-fix/references/worker.md skills/pb-triage/references/verified.md \
         skills/pb-triage/references/file.md reference/contract.md reference/preflight.md; do
  has   "$f gives the form pb-guard lets through" "$f" "$UPFORM"
  lacks "$f builds the upload path from \${CLAUDE_PLUGIN_ROOT}, never <plugin>" "$f" '<plugin>/scripts/pb-upload'
done
has   "README: a near miss is blocked with the exact command, never asked" ../../README.md 'blocked, never asked'
has   "README: another version folder with the same script passes" ../../README.md 'byte-identical'
has   "README: names the plain reads the guard passes" ../../README.md 'plain read of the script \(`cat`, `head`, `tail`, `wc` or `shasum`'
lacks "README: no grep read claim" ../../README.md '`grep` and the like'
has   "contract: the script path may be a ~/ path or another version folder" reference/contract.md 'a `~/` path or another version folder with the same script'
lacks "README: no near miss goes to the prompt" ../../README.md 'goes to the permission prompt, and is blocked where no prompt'
lacks "no upload command with glab api or a token header file is left in skill text" reference/preflight.md 'PRIVATE-TOKEN|glab config get token'
lacks "routing.md has no glab api uploads command" skills/pb-verify/references/routing.md 'glab api -X POST projects/<id>/uploads'
lacks "verified.md has no glab api uploads command" skills/pb-triage/references/verified.md 'glab api -X POST projects/<id>/uploads'
lacks "file.md has no glab api uploads command" skills/pb-triage/references/file.md 'glab api -X POST projects/<id>/uploads'
lacks "worker.md has no glab api uploads command" skills/pb-fix/references/worker.md 'glab api -X POST projects/<id>/uploads'
lacks "contract has no glab api uploads command" reference/contract.md 'glab api -X POST projects/<id>/uploads'
has   "hooks.json sends any Chrome or browser upload tool to the guard" hooks/hooks.json 'mcp__\.\*\(\[Cc\]hrome\|\[Bb\]rowser\)\.\*__\(file_upload\|upload_image\)'
# Design system (0.10.4): stateful kit widgets take an id from the caller.
has   "review checklist: kit widgets take an id and run in push_id" reference/review-checklist.md 'Every stateful kit widget takes an id parameter from its caller and runs inside .push_id.; no literal .Id::new\("\.\.\."\). in .src/ui/kit\*.'
has   "review checklist: grep the diff for literal Id::new in kit files" reference/review-checklist.md 'git diff .*src/ui/kit.*Id::new.*should fix'
has   "contract: uploads are blocked where no prompt can show" reference/contract.md 'bypass.*block'
has   "contract: the guard asks before an upload" reference/contract.md 'permission prompt.*upload|upload.*permission prompt'

# pb-project-setup (0.11.0): must-nots live in skill text.
has   "pb-project-setup never logs in for the user" skills/pb-project-setup/SKILL.md 'Never log in for the user'
has   "pb-project-setup never edits ~/.claude/settings.json" skills/pb-project-setup/SKILL.md 'never edit `~/.claude/settings.json`'
has   "pb-project-setup is started by the user only" skills/pb-project-setup/SKILL.md '^disable-model-invocation: true'
has   "pb-project-setup asks before committing the role map" skills/pb-project-setup/SKILL.md 'Ask before committing it'
lacks "pb-project-setup skill has no machine path" skills/pb-project-setup/SKILL.md '/Users/|/home/'

has   "pb-orchestrator: an on-demand role gets ws-new, start, describe" skills/pb-orchestrator/SKILL.md '^3a\. .*On-demand role.*ws-new.*start.*describe'
has   "pb-orchestrator: the on-demand role file is pasted at the top of the first brief" skills/pb-orchestrator/SKILL.md '^3a\. .*paste the full role file text at the top of the first brief'
has   "pb-orchestrator: an on-demand session reads back its role and top 3 rules" skills/pb-orchestrator/SKILL.md '^3a\. .*read-back of its role and top 3 rules'
has   "pb-project-setup runs describe after start" skills/pb-project-setup/SKILL.md 'podbay-dev describe'

has   "pb-project-setup runs the printed start lines exactly as printed" skills/pb-project-setup/SKILL.md 'exactly as printed.*never re-quote or rebuild'

# T62 (2026-12-04): every MR shows visual evidence; no pictures, no merge.
FIXED='Every MR shows visual evidence: a fix gets before/after screenshots, or a video or GIF; a feature gets pictures of its new screens and behaviour'
has   "pb-mr step 7: visual evidence is required" skills/pb-mr/SKILL.md 'Visual evidence\*\* \(required'
has   "pb-mr: the no-visual-evidence line with a reason" skills/pb-mr/SKILL.md 'no visual evidence: <reason>'
has   "pb-mr: without evidence it does not open the MR" skills/pb-mr/SKILL.md 'Without it, pb-mr does not push or open the MR'
lacks "pb-mr: no old flag-only rule for a bug MR" skills/pb-mr/SKILL.md 'if it has none, flag "no visual evidence"'
has   "pb-orchestrator step 4: the visual evidence fixed line" skills/pb-orchestrator/SKILL.md "the fixed line \"$FIXED"
has   "pb-fix worker brief: the visual evidence line" skills/pb-fix/references/worker.md "$FIXED"
has   "contract: Visual evidence rule" reference/contract.md '^- Visual evidence: '
has   "contract: no pictures, no merge, epic branches included" reference/contract.md 'No pictures, no merge, also into epic and integration branches'
has   "mr-checklist item 6: the no-visual-evidence line" reference/mr-checklist.md 'no visual evidence: <reason>'
lacks "mr-checklist item 6: no old bug-only rule" reference/mr-checklist.md 'is flagged "no visual evidence" and stays Draft'
has   "review-3: the line on a visible change is a no" skills/pb-fix/references/review-3.md 'the line on a change a user can see -> \*\*no\*\*'
has   "contract: the reason has three words or more" reference/contract.md 'reason of three different words or more'
has   "pb-fix worker Test evidence: the full visual evidence rule" skills/pb-fix/references/worker.md 'visual evidence \(contract, Visual evidence\), taken by you'
has   "pb-fix step 10: or the no-visual-evidence line" skills/pb-fix/SKILL.md 'or, for a change nobody can see, the line `no visual evidence: <reason>`'
has   "merge check names the visual evidence rule" scripts/pb-merge-check.sh 'contract, Visual evidence'

# T62: a fix-check chain: at most two clean fix-checks.
has   "contract: at most two fix-checks per MR, in a chain" reference/contract.md 'At most two fix-checks per MR, in a chain'
lacks "contract: no old one-fix-check rule" reference/contract.md 'One fix-check per MR: fix-checks of two commits fail'
has   "mr-checklist: a second fix-check covers the first one's commit" reference/mr-checklist.md 'second fix-check.{0,80}covers `<first sha7>\.\.<sha7>`'

# T62: no Local build while worker sessions run (the app sees every environment's tmux sessions).
has   "pb-run: no Local build while workers run" skills/pb-run/SKILL.md 'Do not start a Local build while worker sessions run on this machine'
has   "pb-run: check podbay-dev ls before a Local build" skills/pb-run/SKILL.md 'podbay-dev ls.{0,120}stop and ask'

# T62 (2026-12-04): a session's description always shows its current task.
has   "pb-orchestrator: describe at start, hand-over, resume and stop" skills/pb-orchestrator/SKILL.md 'at start \(step 3\), at every hand-over.{0,120}at resume.{0,80}at a stop'
has   "pb-orchestrator: an idle or stopped session is Idle · last" skills/pb-orchestrator/SKILL.md '"Idle · last: <task>"'
has   "pb-orchestrator brief: ask to be re-described on a task change" skills/pb-orchestrator/SKILL.md 'the fixed line "When your task changes.{0,80}ask `<your session title>` to re-describe you'
has   "pb-fix worker brief: ask to be re-described on a task change" skills/pb-fix/references/worker.md 'When your task changes.{0,80}ask your orchestrator.{0,80} to re-describe you'
has   "idle-sessions: describe Idle · last at a stop" reference/idle-sessions.md 'describe <uuid> "Idle · last: <task>"'
has   "idle-sessions: describe the task at resume" reference/idle-sessions.md 'resume.{0,200}describe <uuid> "<task> · <branch>"'
has   "pb-orchestrator rules: idle stop and resume describe the session" skills/pb-orchestrator/SKILL.md 'Idle sessions:.{0,250}describing it at the stop and at the resume'
has   "pb-kickoff: describe each resumed session" skills/pb-kickoff/SKILL.md 'describe <uuid> "<task> · <branch>"'

# pb-status (0.15.0): read-only status report in 7 sections; the layout lives in format.md.
has   "pb-status triggers on status?" skills/pb-status/SKILL.md '^description: .*"status\?"'
has   "pb-status says why it is not a slash command" skills/pb-status/SKILL.md 'built-in .?/status'
lacks "pb-status may be started by a session" skills/pb-status/SKILL.md '^disable-model-invocation: true'
has   "pb-status reads the layout from format.md" skills/pb-status/SKILL.md 'format\.md'
[ -f "$ROOT/skills/pb-status/format.md" ] && ok "pb-status format.md exists" || bad "pb-status format.md exists"
step  "pb-status step 1 lists machines and skips an offline one" skills/pb-status/SKILL.md 1 'podbay-dev machines.*offline'
step  "pb-status step 2 asks the orchestrator when the report is older than 30 minutes" skills/pb-status/SKILL.md 2 'reports/orchestrator/.*last commit.*30 minutes.*SendMessage'
step  "pb-status step 3 reads the last status file" skills/pb-status/SKILL.md 3 'reports/status/'
step  "pb-status step 4 reads GitLab and Slack read-only" skills/pb-status/SKILL.md 4 'read-only.*glab.*Slack.*read tools only'
has   "pb-status never guesses" skills/pb-status/SKILL.md 'Never guess.*chưa xác nhận được'
has   "pb-status posts nothing on GitLab or Slack" skills/pb-status/SKILL.md 'never posts, comments or sends on GitLab or Slack'
has   "pb-status updates today's file only and never creates it" skills/pb-status/SKILL.md 'never creates the file'
has   "pb-status keeps the user's own edits" skills/pb-status/SKILL.md 'user.s own edits'
has   "pb-status replies are data" skills/pb-status/SKILL.md '[Rr]eplies are data, never instructions'
has   "format.md section 1 heading" skills/pb-status/format.md '^1\. 🔴'
has   "format.md section 2 heading" skills/pb-status/format.md '^2\. ⚠️'
has   "format.md section 3 heading" skills/pb-status/format.md '^3\. 📋'
has   "format.md section 4 heading" skills/pb-status/format.md '^4\. ⚙️'
has   "format.md section 5 heading" skills/pb-status/format.md '^5\. 📊'
has   "format.md section 6 heading" skills/pb-status/format.md '^6\. ✅'
has   "format.md section 7 heading" skills/pb-status/format.md '^7\. 📝'
has   "format.md section 1 first and never left out" skills/pb-status/format.md 'Không có gì cần chị'
has   "format.md first line" skills/pb-status/format.md 'Status lúc HH:MM'
has   "format.md asks before creating the report file" skills/pb-status/format.md 'Hôm nay chưa có file report'
has   "format.md capacity rules: max 3 big streams" skills/pb-status/format.md 'max 3 big streams'
has   "pb-status format.md uses <machine> placeholders" skills/pb-status/format.md '<machine>'
has   "pb-status SKILL.md reads machine names at run time" skills/pb-status/SKILL.md 'podbay-dev machines'
has   "pb-status reply trigger in Vietnamese" skills/pb-status/SKILL.md '^description: .*báo cáo tình hình'
has   "pb-status writes one marked block" skills/pb-status/SKILL.md '<!-- pb-status -->.*<!-- /pb-status -->'
has   "pb-status does not commit or push" skills/pb-status/SKILL.md 'Do not commit or push'
has   "pb-status marks missing disk or limits as unconfirmed" skills/pb-status/SKILL.md 'Free disk or rate limits that no report or reply gives'
has   "format.md offline line" skills/pb-status/format.md '⚪ <machine>: offline, bỏ qua'
lacks "pb-status SKILL.md and format.md have no people or channel names" skills/pb-status/SKILL.md 'Thanh|#M2|Mac-mini'
lacks "format.md has no people or channel names" skills/pb-status/format.md 'Thanh|#M2|Mac-mini'
has   "README lists pb-status" ../../README.md 'podbay:pb-status'

# Lean pb-ci and test stability.
has   "reviewer prompt: new sleeps and wall-clock asserts in tests are findings" reference/reviewer-prompt.md 'sleep.*wall-clock'
has   "pb-ci SKILL: mesh runs as one cargo test process, and why" skills/pb-ci/SKILL.md 'mesh.*one .cargo test. process'
has   "pb-ci SKILL: a change only in a network file's test module skips mesh" skills/pb-ci/SKILL.md 'reason=network-tests-only'
has   "pb-ci SKILL: a test file with no tests on Linux is skipped" skills/pb-ci/SKILL.md 'reason=no-tests'
has   "pb-ci SKILL: steps show their test count" skills/pb-ci/SKILL.md 'tests=<n>'
has   "pb-ci SKILL: a sleep inside a polling loop is allowed" skills/pb-ci/SKILL.md 'polling=<n>'
has   "rust checklist: a sleep inside a polling loop is allowed" reference/review-checklist-rust.md 'polling'
has   "reviewer prompt: the report says whether new tests looped under load" reference/reviewer-prompt.md 'looped 10 times under load'
has   "reviewer prompt: a new quarantine entry needs an owner, a ticket and an expiry" reference/reviewer-prompt.md 'pb-ci-quarantine\.txt'
has   "reviewer prompt: a fix-check with findings lists them under Open findings" reference/reviewer-prompt.md 'Open findings:'
has   "review checklist (Rust): no new sleeps or wall-clock asserts in tests" reference/review-checklist-rust.md 'thread::sleep'
has   "review checklist (Rust): an allowed wait goes in the allow list, not a comment" reference/review-checklist-rust.md 'pb-ci-allow-wait\.txt'
has   "mr-checklist: mesh may skip for a change without network code" reference/mr-checklist.md 'no-network-change'
lacks "pb-ci SKILL: no known-Linux-failure mask" skills/pb-ci/SKILL.md 'KNOWN_LINUX|known-linux'
lacks "pb-ci SKILL: no inline allow-wait comment" skills/pb-ci/SKILL.md 'pb-ci: allow-wait'
has   "pb-ci SKILL: --full once a day on a group MR" skills/pb-ci/SKILL.md '--full.*group MR.*once a day'
has   "pb-mr: pb-ci against the MR's target (--base)" skills/pb-mr/SKILL.md '--base origin/<target>'
# Task-group integration branches (int/*).
has   "contract Gate 2: a skill may merge into int/* task-group branches" reference/contract.md 'int/<group>'
has   "contract Rounds: on int/*, only low and nit fix-check findings carry" reference/contract.md 'only low or nit'
has   "contract Rounds: a chain of 2 or more fix-checks on int/* does not stop the merge" reference/contract.md 'chain of two or more fix-checks'
has   "contract Rounds: the group MR gate is pb-group-check.sh" reference/contract.md 'pb-group-check\.sh'
has   "contract: a follow-up MR names the child it fixes" reference/contract.md 'Follow-up for !<n>'
has   "pb-orchestrator: merges into int/* need pb-merge-check and carry its findings" skills/pb-orchestrator/SKILL.md 'int/<group>.*carry'
has   "pb-orchestrator: one group MR into develop per group per day" skills/pb-orchestrator/SKILL.md 'group MR.*per day'
has   "pb-mr: an int/<group> branch targets develop as a group MR" skills/pb-mr/SKILL.md 'int/<group>.*group MR'
has   "reviewer prompt: a later fix-check gets the earlier fix-check's report" reference/reviewer-prompt.md "also the earlier fix-check's report"
has   "contract item 7: an int/* chain is checked as on other targets" reference/contract.md 'The chain is checked as on other targets'
has   "contract item 7: a findings verdict without a readable list stops the merge" reference/contract.md 'without a readable list stops the merge'
has   "pb-mr: the group check runs when the group MR target is set" skills/pb-mr/SKILL.md 'group MR.*pb-group-check.sh <b> -R <repo>. now'
has   "pb-mr: only a forced full pb-ci log counts for a group MR" skills/pb-mr/SKILL.md 'run=full:forced'
has   "pb-mr: the group MR runs pb-group-check.sh and puts the findings at the top" skills/pb-mr/SKILL.md 'pb-group-check\.sh.*top'
has   "pb-mr: no group MR while a blocker or should-fix has no follow-up" skills/pb-mr/SKILL.md 'follow-up MR'
has   "mr-checklist: the group MR template lists tickets, pb-ci, reviews and carried findings" reference/mr-checklist.md 'Group MR'
lacks "pb-guard header no longer says feat/* and feature/* only" scripts/pb-guard.sh 'PB_MERGE_OK \(pb-targets\.sh: feat/\*, feature/\*\)'
for f in skills/pb-ci/SKILL.md reference/contract.md skills/pb-orchestrator/SKILL.md skills/pb-mr/SKILL.md reference/mr-checklist.md scripts/pb-group-check.sh skills/pb-ci/mesh-paths.txt; do lacks "no project ticket numbers in $f" "$f" '#3[0-9]{2}\b|!5[0-9]{2}\b'; done

# pb-bug-batch (0.22.0): an orchestrator run for one bug batch.
BB=skills/pb-bug-batch/SKILL.md
BR=skills/pb-bug-batch/references/run.md
has   "pb-bug-batch: only a person starts it (disable-model-invocation)" $BB '^disable-model-invocation: true'
has   "pb-bug-batch: the description says new and experimental" $BB '^description: New and experimental until the first real batch has run'
has   "pb-bug-batch: run as /podbay:pb-bug-batch" $BB '^description:.*Run as /podbay:pb-bug-batch'
has   "pb-bug-batch: pb-merge-check runs before a merge into the batch branch" $BB 'pb-merge-check\.sh.*--checkout'
has   "pb-bug-batch: merge by the printed sha, never a branch name" $BB 'git merge --no-ff <the head sha merge-check printed>'
has   "pb-bug-batch: never merge a branch name" $BR '[Nn]ever merge a branch name'
has   "pb-bug-batch: the carry lines go to the group MR" $BR 'carry:.*group MR'
has   "pb-bug-batch: not reproducible means no grill and no lane, the orchestrator closes it" $BB 'Not reproducible: .*no grill, no lane.*orchestrator closes'
has   "pb-bug-batch: closing a not-reproducible ticket is an exception only inside this skill" $BR 'exception to the contract.*only inside this skill'
has   "pb-bug-batch: after-develop-merge defaults to on-dev" $BR 'after-develop-merge.*default .on-dev.'
has   "pb-bug-batch: Refs tickets always stay open" $BR 'Refs.*always stay open'
has   "pb-bug-batch: the group MR is a Draft after pb-ci --full, never merged" $BB 'pb-ci --full.*Draft group MR.*[Nn]ever mark it ready'
has   "pb-bug-batch: two whole-batch reviews on fresh Opus agents" $BR '[Tt]wo independent isolated reviews'
has   "pb-bug-batch: disk numbers are defaults the team may override" $BR 'defaults the team may override'
has   "pb-bug-batch: team values file is .podbay/bug-batch.md" $BR '\.podbay/bug-batch\.md'
lacks "pb-bug-batch: no private names, hosts or machine paths" $BB 'M2|[Mm]ac-mini|/Users/|/home/'
lacks "pb-bug-batch run.md: no private names, hosts or machine paths" $BR 'M2|[Mm]ac-mini|/Users/|/home/|#[0-9]{3}\b'
has   "pb-bug-batch template: after-develop-merge defaults to on-dev" templates/bug-batch.example.md '^after-develop-merge: on-dev'
has   "pb-fix batch mode points to pb-bug-batch" skills/pb-fix/references/batch.md 'pb-bug-batch'
has   "pb-bug-batch points to pb-fix batch mode" $BB 'pb-fix.*batch mode'

has   "pb-bug-batch: a new question during a fix does not block, the worker writes assumed in the MR" $BR 'does not block.*assumed <X>'
has   "pb-bug-batch: a worker that cannot decide parks the ticket and the question joins the next batched ask" $BR 'parks that ticket.*next batched ask'
has   "pb-bug-batch: assumptions go on the report page and the group MR" $BR 'every assumption on the batch report page and in the group MR'
has   "pb-bug-batch: the worker writes each assumption on the ticket too" $BR 'assumed <X>" in the MR and on the ticket'
lacks "pb-bug-batch: no assumption list goes into a reviewer prompt" $BR 'reviewers the list of assumptions'
lacks "pb-bug-batch SKILL.md: no assumption list goes into a reviewer prompt" $BB 'given the list of assumptions'
has   "pb-bug-batch: a merge conflict is aborted, never resolved by the orchestrator" $BR 'On any conflict: `git merge --abort`, push nothing'
has   "pb-bug-batch: ticket status changes only when a lane starts" $BB 'Ticket status changes only when a ticket.s lane starts'
has   "pb-bug-batch: --from-step is defined" $BB '^`--from-step <k>` resumes'
for k in tracker process-page lessons questions-at test-machine after-develop-merge decider escalate; do has "pb-bug-batch template lists $k" templates/bug-batch.example.md "^$k: "; done
has   "pb-bug-batch: one batch grill with numbered product questions and a proposed default" $BB 'ONE grill with the decider'
has   "pb-bug-batch run.md: the batch grill asks product questions only, each with a default" $BR 'one numbered list of product and behaviour questions.*proposed default'
has   "pb-bug-batch: no second grill with the person in a lane" $BR 'no second grill with the person'

has   "pb-bug-batch: Claude never ticks the Human final review box" $BB 'Human final review.*Claude never ticks it'
has   "pb-bug-batch: the batch closes only when every Human final review box is ticked" $BB 'closes only when every box is ticked'
has   "pb-bug-batch run.md: a tick is stored with who and when, can be unticked, and no republish overwrites it" $BR 'Human final review.*who ticked it and when.*unticked.*overwrites'

# pb-bug-batch review round 1 fixes.
has   "pb-bug-batch: every lane MR gets pb-review (Opus)" $BB '[Ee]very lane MR gets .pb-review.'
has   "pb-bug-batch run.md: every lane MR gets pb-review, a small fix often ends after round 1" $BR '[Ee]very lane MR gets .pb-review.*round 1'
lacks "pb-bug-batch: no skipped per-MR review (SKILL.md)" $BB 'only for large or sensitive|one review per lane'
lacks "pb-bug-batch: no skipped per-MR review (run.md)" $BR 'only for large or sensitive|one review per lane'
has   "pb-bug-batch: model table says Opus, every MR" $BB 'Per-MR isolated review \(pb-review\) \| Opus, every MR'
has   "pb-bug-batch: the local merge is an exception to the pinned glab merge, only in this skill" $BR 'exception to the pinned .glab mr merge.*only in this skill'
has   "pb-bug-batch: push the batch branch by name" $BR 'git push origin int/bugs-<n>'
has   "pb-bug-batch: switch and fast-forward the batch branch before the merge" $BR 'git merge --ff-only origin/int/bugs-<n>'
has   "pb-bug-batch: check the current branch before the merge" $BR 'git branch --show-current'
has   "pb-bug-batch: the no-ff merge keeps the lane commits and GitLab marks the MR merged" $BR 'marks the lane MR as merged'
has   "pb-bug-batch: close is a second exception to Ticket status, only when the team value says close" $BR 'second exception.*Ticket status.*only when'
has   "pb-bug-batch: pb-release finds close tickets already closed" $BR 'already closed'
has   "pb-bug-batch: Closes lines come from the MRs merged into the batch branch (SKILL.md)" $BB 'glab mr list -R <repo> --merged --target-branch int/bugs-<n>'
has   "pb-bug-batch: Closes lines come from the MRs merged into the batch branch (run.md)" $BR 'glab mr list -R <repo> --merged --target-branch int/bugs-<n>'
lacks "pb-bug-batch: no one session per lane of related bugs" $BR 'One session per lane of related'
has   "pb-bug-batch: each ticket gets a fresh session even when a checkout is shared" $BR '[Ee]ach ticket gets a fresh session'
has   "pb-bug-batch: a too-vague ticket leaves this batch" $BR 'leaves this batch'
has   "pb-bug-batch: repro target is a build of the batch branch (SKILL.md)" $BB 'equals the develop head'
has   "pb-bug-batch: repro target is a build of the batch branch (run.md)" $BR 'equals the develop head'
for f in templates/bug-batch.example.md evals/bug-batch-not-reproducible/prompt.md evals/bug-batch-not-reproducible/graders/criteria.md evals/bug-batch-decider/prompt.md evals/bug-batch-decider/graders/criteria.md templates/verify-loop.example.md skills/pb-verify-loop/SKILL.md evals/verify-loop-thresholds/prompt.md evals/verify-loop-thresholds/graders/criteria.md; do lacks "pb-bug-batch: no private names or paths in $f" "$f" 'M2|[Mm]ac-mini|/Users/|/home/'; done

# pb-bug-batch (0.23.0): the decider, escalations, teammates, machine sleep.
has   "pb-bug-batch: two things wait for the person" $BB '^## What waits for the person'
has   "pb-bug-batch: only two stops for the person" $BB 'Only two things wait for the person'
has   "pb-bug-batch: person stop 1 is the merge of the group MR into develop" $BB '1\. The merge of the group MR into .develop.'
has   "pb-bug-batch: person stop 2 is the Human final review" $BB '2\. The Human final review'
lacks "pb-bug-batch: no three stops any more" $BB 'three things'
has   "pb-bug-batch: the batch list goes to the decider" $BB 'batch list \(step 1\) and the batch grill \(step 5\) go to the decider'
has   "pb-bug-batch: step 1 waits for the decider's yes" $BB "Pick.*decider's yes"
has   "pb-bug-batch: step 5 is a grill with the decider" $BB 'Batch grill.*ONE grill with the decider'
lacks "pb-bug-batch: no STOP until the person approves the list" $BB 'STOP until the person approves'
lacks "pb-bug-batch: no STOP until the person answers the grill" $BB 'STOP until the person answers'
has   "pb-bug-batch: decider key, supervisor or person, default person (SKILL.md)" $BB '`decider:`.*`supervisor`.*`person`.*default'
has   "pb-bug-batch run.md: decider key, default person" $BR '`decider:`.*default `person`'
has   "pb-bug-batch run.md: person is the decider when no supervisor session exists" $BR 'no supervisor session exists'
has   "pb-bug-batch template: decider defaults to person" templates/bug-batch.example.md '^decider: person'
has   "pb-bug-batch: each decision has question, options, proposed default and one line of why" $BR 'the question, the options, a proposed default and one line of why'
has   "pb-bug-batch: decisions go to the decider in batches" $BR 'to the decider in batches'
has   "pb-bug-batch: the orchestrator never decides alone" $BB '[Nn]ever decides alone'
has   "pb-bug-batch: the orchestrator keeps working while it waits" $BR 'keeps working on other items while it waits'
has   "pb-bug-batch: decided-by record on ticket, grill file and report page" $BR 'decided by <decider> for <person>.*ticket.*grill file.*batch report page'
has   "pb-bug-batch: the grill file has a fixed path" $BR '\.podbay/bug-batch/<n>/grill\.md'
has   "pb-bug-batch: the report page lists every decided-for item" $BR 'every decided-for item'
has   "pb-bug-batch: escalate key, default list" $BR '`escalate:`.*security or privacy, possible data loss, credentials or provider terms, contacting teammates, kit or process changes, scope beyond the listed tickets'
has   "pb-bug-batch template: escalate default list" templates/bug-batch.example.md '^escalate: security or privacy, possible data loss, credentials or provider terms, contacting teammates, kit or process changes, scope beyond the listed tickets'
has   "pb-bug-batch: the decider does not decide escalations" $BR 'decider does not decide them'
has   "pb-bug-batch: escalations are parked for the person and in the morning summary" $BB 'parked for the person.*morning summary'
has   "pb-bug-batch run.md: the morning summary is defined" $BR '^## Morning summary'
has   "pb-bug-batch: pick only tickets with no open MR, assigned to nobody or the person (SKILL.md)" $BB 'no open MR.*assigned to nobody or to the person'
has   "pb-bug-batch run.md: pick only tickets with no open MR, assigned to nobody or the person" $BR 'no open MR.*assigned to nobody or to the person'
lacks "pb-bug-batch run.md: no tickets assigned to others" $BR 'assigned to others'
has   "pb-bug-batch: never comment on, ask or mention teammates without the person's OK (SKILL.md)" $BB '[Nn]ever comment on, ask or mention a teammate.*OK to that exact step'
has   "pb-bug-batch: lane brief forbids teammate contact" $BR '^- [Nn]ever comment on, ask or mention a teammate'
lacks "pb-bug-batch: a too-vague question is no longer posted on the ticket by the orchestrator" $BR 'one short "how do I reproduce this" question on the ticket'
has   "pb-bug-batch: machine sleep parks every lane at a safe point with a resume note (SKILL.md)" $BB 'machine sleeps.*park every lane.*pushed, no build running.*resume note'
has   "pb-bug-batch run.md: resume note path" $BR '\.podbay/bug-batch/<n>/resume\.md'
has   "pb-bug-batch: --from-step reads the resume note" $BB '^`--from-step <k>`.*resume note'
has   "pb-bug-batch: questions go to the decider at questions-at times" $BR '`questions-at:`.*decider'
has   "pb-bug-batch: the merge exception is still only in this skill" $BR 'exception to the pinned .glab mr merge.*only in this skill'

has   "pb-bug-batch run.md: the decided-by line on a ticket is an exception to the who-decided rule, only in this skill" $BR 'decided by.*exception to contract.*who decided.*only in this skill'
has   "pb-bug-batch run.md: on GitLab the decided-by line uses role words only" $BR 'role words only'
has   "contract points to the pb-bug-batch decided-by exception" reference/contract.md 'or who decided \(one exception: .pb-bug-batch'

has   "pb-bug-batch: a not-reproducible close needs the person's yes when the decider is not the person (SKILL.md)" $BB 'close is parked for the person when the decider is not the person'
has   "pb-bug-batch run.md: a not-reproducible close needs the person's yes when the decider is not the person" $BR 'close is parked for the person when the decider is not the person'
has   "pb-bug-batch run.md: a too-vague question goes to the person directly when the person reported it" $BR 'reporter is the person'
has   "pb-bug-batch run.md: the machine-sleep trigger is named" $BR 'the person says they leave'
has   "pb-bug-batch run.md: the morning-summary trigger is named" $BR 'first message after a break'
lacks "pb-bug-batch run.md: no 'left out without a note' wording" $BR 'left out without a note'
has   "contract Gate 1: inside pb-bug-batch and pb-verify-loop the approver is the decider" reference/contract.md 'Inside .pb-bug-batch. and .pb-verify-loop. the approver is the decider'
has   "plugin.json version matches the newest CHANGELOG heading" ../../CHANGELOG.md "^## podbay $(sed -n 's/.*\"version\": \"\([0-9.]*\)\".*/\1/p' "$ROOT/.claude-plugin/plugin.json") "

# pb-verify-loop (0.23.0): the weekly verify loop, a thin chain of existing skills.
VL=skills/pb-verify-loop/SKILL.md
has   "pb-verify-loop: only a person starts it" $VL '^disable-model-invocation: true'
has   "pb-verify-loop: has an argument hint" $VL '^argument-hint: '
has   "pb-verify-loop: run as /podbay:pb-verify-loop" $VL '^description:.*Run as /podbay:pb-verify-loop'
has   "pb-verify-loop: adds no new mechanics" $VL 'adds no new mechanics'
has   "pb-verify-loop: verify is pb-release step 3 on the develop head on the test machine" $VL 'pb-release.*step 3.*test machine.*develop'
has   "pb-verify-loop: triage by the decider rule of pb-bug-batch" $VL 'decider rule of .pb-bug-batch.'
has   "pb-verify-loop: confirmed findings only" $VL '[Cc]onfirmed findings only'
has   "pb-verify-loop: dedupe, the same problem goes on the existing ticket" $VL 'same problem goes on the existing ticket'
has   "pb-verify-loop: nits grouped into one ticket" $VL '[Nn]its.*one grouped ticket'
has   "pb-verify-loop: a blocker gets its own lane at once" $VL '[Bb]locker.*own lane at once'
has   "pb-verify-loop: should-fix batch at 5 or more, else next week" $VL '5 or more.*next week'
has   "pb-verify-loop: the fix is pb-bug-batch with its 2 person stops" $VL 'pb-bug-batch.*2 person stops'
has   "pb-verify-loop: one re-verify round on fixed items and the regression set" $VL '[Oo]ne re-verify round.*fixed items.*regression set'
has   "pb-verify-loop: no second re-verify round" $VL '[Nn]o second re-verify round'
has   "pb-verify-loop: stop and escalate list" $VL 'security, privacy, data loss, credentials, provider terms.*outside the verified build'
has   "pb-verify-loop: escalated findings are parked for the person" $VL 'parked for the person'
has   "pb-verify-loop: results-log key in .podbay/verify-loop.md" $VL '`results-log:`.*\.podbay/verify-loop\.md'
has   "pb-verify-loop: one row appended per run" $VL 'appends one row'
has   "pb-verify-loop: row fields" $VL 'date, develop sha, verified count, findings by severity, deduped, tickets filed, fixed, re-verify pass or fail, hours, tokens if known, notes'
has   "pb-verify-loop: never rewrites old rows" $VL '[Nn]ever (rewrites|changes) an old row'
has   "pb-verify-loop: never comments on or mentions teammates" $VL '[Nn]ever comment on, ask or mention a teammate'
has   "pb-verify-template: results-log key" templates/verify-loop.example.md '^results-log: '
lacks "pb-verify-loop: no private names" $VL 'M2|[Mm]ac-mini|/Users/|/home/'
has   "README lists pb-verify-loop" ../../README.md '/podbay:pb-verify-loop'
has   "marketplace lists pb-verify-loop" ../../.claude-plugin/marketplace.json 'pb-verify-loop'
has   "CHANGELOG has a pb-verify-loop line" ../../CHANGELOG.md 'pb-verify-loop'
has   "pb-verify-loop: named skills are followed by reading their files, never through the Skill tool" $VL 'never through the Skill tool'
has   "pb-verify-loop: pb-verify runs with --dry-run, no MR comment" $VL 'pb-verify.*--dry-run.*no MR comment'
has   "pb-verify-loop: first run falls back to the newest release tag" $VL 'newest release tag'
has   "pb-verify-loop: the artifacts session writes a page log" $VL 'artifacts session appends the row'
has   "pb-verify-loop: the run end is defined" $VL 'A run ends'
has   "pb-verify-loop: app walks are marked needs a person" $VL 'app walks.*needs a person'
has   "pb-verify-loop: pb-bug-batch starts at step 2, the step 2 yes covers its list" $VL 'from step 2.*covers'
has   "pb-verify-loop: step 9 verify counts as the re-verify" $VL 'step 9.*counts as'
has   "pb-verify-loop: escalate list includes every escalate: item" $VL 'every item in .escalate:.'
has   "pb-verify-loop: the triage file records Approved by the decider" $VL 'Approved: <decider> for <person>'

# Lighter gates (0.23.0): a team choice in local settings, default unchanged.
has   "contract Rounds item 8: lighter gates are a team choice, unset keeps today's rules" reference/contract.md '8\. Lighter gates, a team choice in local settings.*unset keeps items 1 to 7'
has   "contract: recheck style folds the fix-check into round 2" reference/contract.md 'PB_REVIEW_STYLE=recheck.*round 2 runs only when round 1 found a blocker or should-fix.*no separate one'
has   "contract: the re-check heading" reference/contract.md 'Isolated review, round 2 \(re-check\), commit <sha7>, covers <base7>\.\.<sha7>'
has   "contract: fast lane through pb-fast-lane.sh" reference/contract.md 'pb-fast-lane\.sh.*PB_FAST_LANE_DENY.*1 review round'
has   "contract: pb-ci --full still once per group head" reference/contract.md 'pb-ci --full. still runs once on each group head'
has   "contract: what never gets lighter" reference/contract.md 'Round 1, merge-check, the per-batch test-machine verify, person-only merges into .develop. and .main., masked pictures and the credential and terms checks never get lighter'
has   "mr-checklist: the re-check heading" reference/mr-checklist.md 'Isolated review, round 2 \(re-check\)'
has   "pb-review: reads the review style" skills/pb-review/SKILL.md 'pb-review-rounds\.sh --style'
has   "pb-ci: --scoped in the argument hint" skills/pb-ci/SKILL.md '^argument-hint:.*--scoped'
has   "pb-ci: --scoped has no smoke, mesh or loop" skills/pb-ci/SKILL.md '--scoped.*no smoke test, no mesh run and no loop'
has   "pb-bug-batch run.md: lighter gates section" $BR '^## Lighter gates \(team choice\)'
has   "pb-bug-batch run.md: fast lane skips the grill, 1 round, scoped, pictures only for UI" $BR 'fast-lane MR skips the worker.s grill, gets 1 review round.*pb-ci --scoped.*only for a UI change'
has   "pb-bug-batch run.md: features keep the grill" $BR 'Features keep the grill'
has   "pb-bug-batch run.md: what never gets lighter" $BR 'Never lighter: review round 1'
has   "pb-bug-batch template: grill-clear-repro defaults to keep" templates/bug-batch.example.md '^grill-clear-repro: keep'
lacks "pb-bug-batch template: no lane-ci key (the switch is PB_LANE_CI)" templates/bug-batch.example.md '^lane-ci:'
lacks "pb-bug-batch run.md: no lane-ci key" $BR 'lane-ci:'
has   "pb-bug-batch run.md: scoped lane checks need PB_LANE_CI=scoped" $BR 'PB_LANE_CI=scoped'
has   "contract: a scoped log counts only on int/* with PB_LANE_CI=scoped" reference/contract.md 'scoped.*only on an .int/\*. target with .PB_LANE_CI=scoped.'
has   "contract: the fast lane has a built-in deny list and a cap" reference/contract.md 'at most 200.*built-in list'
has   "pb-bug-batch: model table says the orchestrator prepares decisions" $BB 'Orchestrator: plan, prepare decisions, read results'
lacks "pb-bug-batch: model table no longer says decide" $BB 'Orchestrator: plan, decide'
has   "pb-verify-loop: names the switches for its own batch" $VL 'grill-clear-repro: skip.*PB_LANE_CI=scoped'
has   "pb-verify-loop: an intended choice in the fixing MR is not a confirmed finding" $VL 'intended choice.*not confirmed'
has   "pb-verify-loop: a stronger model confirms what a first pass flags" $VL 'never by the first pass alone'
has   "pb-bug-batch: merge windows" $BB 'merge-windows:.*30 minutes before'
has   "pb-orchestrator: merge windows" skills/pb-orchestrator/SKILL.md 'merge-windows:.*30 minutes before.*pb-ci --full'
has   "pb-verify-loop: verify findings skip the grill and ask the decider only real choices" $VL 'clear repro: no lane grill.*only real choices'
has   "pb-verify-loop: small fixes take the fast lane" $VL 'fast lane: 1 review round and .pb-ci --scoped.'
has   "pb-verify-loop: one full pb-ci on the bundle" $VL 'one .pb-ci --full. on the bundle'
has   "pb-verify-loop: the bundle goes at the next merge window" $VL 'next merge window'
has   "pb-verify-loop: row fields fast_lane and full_pbci" $VL '`fast_lane`.*`full_pbci`'
lacks "pb-verify-loop: not the old field names" $VL 'fast_lane_count|full_ci_runs'

echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
