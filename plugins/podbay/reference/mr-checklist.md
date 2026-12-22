# MR checklist and description template

Read by `pb-mr`. Uses the rules in `contract.md` ("Merge requests", "Writing and publishing") and `preflight.md`.

## Branches and targets

| Change | Branch from | Branch name | MR target |
| --- | --- | --- | --- |
| Feature or fix | `origin/develop` | `<fix\|feat>/issue-<n>-<short-slug>` | `develop` |
| Epic: its integration branch (once per epic) | `origin/develop` | `feat/<epic-name>` | `develop`, by one final MR when the epic is done |
| Child ticket of an epic | `origin/feat/<epic-name>` | `<fix\|feat>/issue-<n>-<short-slug>` | `feat/<epic-name>` |
| Urgent fix for the live release only | `origin/main` | `hotfix/<short-name>` | `main` |
| Back-merge after an urgent fix | `origin/main` | `backmerge/main-<yyyy.mm.dd>` (today) | `develop` |

All work goes into `develop`; `develop` reaches `main` only through the release MR (`pb-release`). The protected branches are listed once, in `scripts/pb-targets.sh`: nobody pushes to `main` or `develop` directly; a person merges into `main` and `develop`; the orchestrator or the worker merges a child MR into its epic branch after a clean isolated review and passing checks (contract, Gate 2). There are no release branches any more.

An urgent fix is only for a problem in the live release that cannot wait for the next one, and only when the user asks for this route. Its MR into `main` gets the gates, `pb-ci` and the isolated review; a person merges it. A hotfix merged into `main` after the release MR merged and before the tag exists is part of that release: no version bump, its line goes into the existing `## [<x.y.z>]` section, the back-merge keeps that section, and the tag goes on the new `main` head (pb-release step 7). Otherwise the urgent-fix MR also bumps the patch version and adds its `## [x.y.z]` CHANGELOG section (release-checklist.md, step 5 rules), because `deploy.sh` refuses a version the server already has; after a person merges it, `pb-release <x.y.z> --urgent <iid>` drafts the tag and deploy hand-off. Right after that merge, branch `backmerge/main-<yyyy.mm.dd>` from `origin/main`, merge `origin/develop` into it (`git merge --no-ff origin/develop`; never rebase it), run the gates and `pb-ci` on that merged result, run `pb-review` on the back-merge MR head (its diff against `develop` is short; the orchestrator's merge check needs a review of that head), and open an MR into `develop` through `pb-mr`, without `--squash-before-merge` (a merge commit, so the fix is the same commit on both branches; its description says "Merge commit: do not tick Squash"). On a conflict, resolve it in that branch keeping the fix's intent, or stop and ask. A version conflict: keep `develop`'s version in `Cargo.toml`, `Cargo.lock` and `assets/credits.json`, and keep the urgent fix's `## [x.y.z]` section in `CHANGELOG.md` below `## [Unreleased]`, in version order (below a newer version section that is already there). Child MRs of an epic get the isolated review (`pb-review`) and are merged into `feat/<epic-name>`; a skill may do that merge after the review and a `pb-ci` pass, when the user asks (contract, Gate 2). When the epic is done, one MR takes `feat/<epic-name>` into `develop`, with its own `pb-ci` run and isolated review.

Epic detection: `glab api projects/<id>/issues/<n>` shows `.epic` (title and iid), or the parent work item in the issue's hierarchy. `<epic-name>` is the epic title as a slug. If `origin/feat/<epic-name>` does not exist, ask before creating it from `origin/develop`. If it is unclear whether the ticket belongs to an epic, ask.

## Checklist

1. **Title and description.** Title: one plain sentence with no prefix, ending in the issue id, for example `Show zero uncommitted lines on a clean checkout (#123)`. The description uses the template below. `Closes #<n>` is in Why. How names the approach, the trade-offs and the alternatives you did not take.
2. **Scope.** One purpose per MR. Aim for under 400 changed lines (`git diff --stat`). No unrelated refactors, renames, or whitespace or formatting changes. If the diff has more than one purpose, propose a split.
3. **Code quality.** Follow the repo's conventions and match the surrounding style by hand. Never run `cargo fmt` or `rustfmt` (preflight, Notes). Check that the diff has no `dbg!`, stray `println!`/`eprintln!`, commented-out code, `TODO` without an issue number, or secrets. Names are clear, and there is no copied code that an existing helper already covers.
4. **Tests.** New logic gets a test. A bug fix gets a test that fails on the base branch and passes on this branch. Cover the edge and error paths the change touches. All existing tests pass.
5. **Local gates** (there is no GitLab CI). On the final commit, with `CARGO_TARGET_DIR=$HOME/.cache/cargo-target/podbay`: `cargo clippy --all-targets --locked -- -D warnings`, `cargo test --locked`, `cargo build --locked`. Paste the pass and fail counts into Test evidence. Also run `pb-ci` (Docker, Linux) on the final commit and paste its summary line into Test evidence. The MR cannot leave Draft without a `pb-ci` pass for the current head (`mesh=skipped` needs a stated reason; `reason=no-network-change` is one, when no changed file matches pb-ci's `mesh-paths.txt`). Run `pb-ci --base origin/<target>`, so it compares against the MR's target.
6. **Verification evidence.** Use the level that `preflight.md` (Verification levels) requires. Give manual test steps. Visual evidence is required on every MR (`contract.md`, Visual evidence): a fix (issue labelled `bug`) gets before/after screenshots, or a video or GIF of the fixed behavior (for a failure with nothing on screen, of the terminal or log); a feature gets pictures of its new screens and behaviour; only a change nobody can see (tests, CI, refactor) carries the line `no visual evidence: <reason>` instead. Without one of the two, `pb-mr` does not open the MR and `pb-merge-check.sh` blocks the merge. Upload (`contract.md`, Screenshots; upload fallback in preflight, Notes). For a network or peer protocol change, add a sample message or log line.
7. **Safety and impact.** Check for changes to settings files, saved state formats, config, env vars, CLI flags and the peer protocol. Confirm that upgrading from the previous release still works (old settings and state load) and say how to roll back. Note any performance or security effect. A change under `src/net/`, `secure.rs`, `state.rs`, `ops.rs` or `service.rs` gets the label `pb::needs-advisor`.
8. **Docs.** When behaviour changes, update `README.md`. A user-visible change (something a user sees or notices: screen, behavior, settings, flags; not tests, refactors or CI) into `develop` or an epic branch adds its own line under `## [Unreleased]` in `CHANGELOG.md`, in the right group (`### Added`, `### Changed`, `### Fixed`, ...), as one plain sentence for users. Add the `## [Unreleased]` heading at the top if it is missing. On a conflict in `CHANGELOG.md`, keep both lines. When the repo has a `changelog.d/` folder, the MR adds its own fragment `changelog.d/<ticket>.md` (the issue number, or the branch name with `/` as `-` when there is no ticket; when that file already exists, a later MR for the same ticket adds `<ticket>-2.md`, `<ticket>-3.md`, and never edits another MR's fragment; when two open MRs for one ticket both add `<ticket>.md`, the one that merges later renames its file to the next free number) instead of a line in `CHANGELOG.md`: a `### <group>` heading and one `- ` line per change, one line each, as shipped, with no MR or commit references; parallel MRs then never touch the same file. The folder keeps a `README.md`, so it survives the release; a skill never creates the folder (adopting it is the repo's own change). `${CLAUDE_PLUGIN_ROOT}/scripts/pb-changelog-join.py <checkout> --check` checks it. The release-prep MR (`pb-release` step 4) turns the section into the version section. The user guide and the website change only in the release-prep MR.
9. **Process.** The branch contains the latest target branch and has no conflicts. Commits are plain sentences (`contract.md`). Read the full diff yourself before asking for review. Ask the user who reviews; never guess.
10. **Isolated review** (contract, Isolated review). Before the MR leaves Draft, `pb-review` has run in a fresh agent on the current head (after the last allowed round, a clean fix-check of the fix commit counts; see "Fix-check comment" below). Each finding is fixed or answered in one line. The description's `## Pre-review` section gives the summary. Each review round's full report goes in its own MR comment, headed with the commit it reviewed (see "Review comment" below). A later round adds a new comment; never rewrite earlier rounds in the description. Your own review in item 9 does not count. If the change is over about 200 lines, Pre-review also says that the plan was reviewed first (contract, Isolated review, "Plan review").

11. **No code comments.** No code comments: write clear code; source is the truth. The diff adds no comments (doc comments included); the only exception is a `// SAFETY:` comment right before each `unsafe`, saying why it is sound. No ADR is written: the code and the MR description are the record.

## Description template

```markdown
## What
<one to three sentences: what changes for the user or the code>

## Why
<the problem>. Closes #<n>

## How
<approach, trade-offs, alternatives not taken>; pb-fix batch mode adds the work log link
| Decision | Choice | Why |
| --- | --- | --- |

## Test evidence
- clippy: <result>; cargo test: <passed>/<failed>/<ignored>; cargo build: <result>
- pb-ci (Linux, Docker): `<summary line>`
- New tests: `<test_name>` (fails on <base>, passes here)
- Manual steps: <numbered steps and what you saw>
- Screenshots: <before/after, or pictures of the new screens; for a change nobody can see, the line "no visual evidence: <reason>">

## Impact
- Settings, state or config: <none, or what changes and how upgrade from the previous release works>
- Breaking change: <none, or what breaks>
- Rollback: <revert this MR, or the extra steps>
- Risks and follow-ups: <none, or a list>

## Pre-review
Isolated AI review (fresh agent, ticket + diff only), <N> rounds, last on <short sha>. Risk tier: <light | full | full, sensitive: <paths>>. Human review still required.
- <finding> - <fixed in <sha> | not changed: <why>>
<or "- No findings.">

## Rust in this diff
<short notes on the Rust a TypeScript/C# reader needs to follow the change>

## Checklist
- [ ] Self-reviewed the full diff
- [ ] Tests added or updated; clippy, cargo test and cargo build pass locally
- [ ] Docs and CHANGELOG updated, or not needed
- [ ] No secrets or debug code
- [ ] No new code comments (only `// SAFETY:` before `unsafe`)
- [ ] Isolated review done on the current head (see Pre-review)
```

## Review comment

One MR comment per review round, posted by the author (never by the reviewer). Write it to the scratchpad, run `publish-check.sh` and `private-ref-check.sh` on it, then post it with `glab mr note create <iid> -R <repo> < <file>` (second choice: `glab api -X POST projects/<id>/merge_requests/<iid>/notes -F body=@<file>`).

```markdown
### Isolated review, round <k>, commit <short sha>
Fresh agent, <model>, <date>. Input: ticket, diff, repo path.

<the round's plain-terms draft from pb-review: findings by file:line and behavior, Expected table, test proof, checks>

**Handling:** <one line per finding: fixed in <sha> | not changed: <why>>
```

## Fix-check comment

After the last allowed round, one fix commit gets one fix-check (contract, Rounds, item 5), posted the same way. A later fix commit after a clean fix-check gets a second fix-check that covers `<first sha7>..<sha7>`; at most two per MR. `pb-merge-check.sh` reads the heading and the verdict line; keep both exactly in this form. If the verdict is not clean, stop: a person decides; on an `int/<group>` target, see contract, Rounds, item 7. With findings, the fix-check ends with an `Open findings:` list, one `- <blocker|should fix|low|nit>: <text>` line per open finding.

With `PB_REVIEW_STYLE=recheck` (contract, Rounds, item 8) the re-check after round 1 replaces the fix-check and uses the heading `## Isolated review, round 2 (re-check), commit <sha7>, covers <base7>..<sha7>`, with the same body and one verdict line.

```markdown
## Isolated fix-check, after round <k>, commit <sha7>, covers <base7>..<sha7>
Fresh agent, <model>, <date>. Input: the fix diff <base7>..<sha7> and the round <k> findings.

<one row per round <k> finding: fixed / not fixed / changed beyond it; checks on the head>

**Verdict: clean.**
```

## Group MR

One MR from an `int/<group>` branch into `develop`, once a day per group (contract, Rounds, item 7). Before it opens, `${CLAUDE_PLUGIN_ROOT}/scripts/pb-group-check.sh int/<group> -R <repo>` must pass; its list goes at the top. Its pb-ci is `--full`.

```markdown
## Open findings carried from the group
<the list pb-group-check.sh printed, or "None.">

## Tickets
- !<child iid> <title> (Closes #<n>)

## pb-ci
<the summary line of `pb-ci --full` on the group head>

## Reviews
- !<child iid>: <clean round k | fix-check chain, findings above> (<reviewer line>)
```
