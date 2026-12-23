# pb-bug-batch: the long rules

Team values live in `.podbay/bug-batch.md` in the orchestrator's checkout (`${CLAUDE_PLUGIN_ROOT}/templates/bug-batch.example.md` shows every key). The kit never holds a host, a person or a machine name. The numbers below are defaults the team may override in that file.

`pb-fix` batch mode is another thing: subagents in one session, MRs into `develop`, no approval stops. This run uses sessions, an `int/bugs-<n>` branch and one group MR.

```mermaid
flowchart LR
  P[Pick up to 15 bugs] --> R{Reproduce on the latest app}
  R -- no --> C[Note with a picture; orchestrator closes it]
  R -- yes --> N[Note: how it happens, with pictures]
  N --> B[One batch grill with the decider: product questions with defaults]
  B --> Q[Lane grills the ticket from the repro note and the answers]
  Q --> F[Fix: failing test first, then the code]
  F --> T[Retest on the app and run the related regression tests]
  T --> G[pb-ci, then review round 1]
  G -- nothing to fix --> M[Merge into the batch branch]
  G -- findings --> F2[Fix, then round 2 on the final head]
  F2 -- nothing to fix --> M
  F2 -- findings --> FC[Fix, then a fix-check] --> M
```

## Team values (`.podbay/bug-batch.md`)
- `tracker:` how the bug tracker page is rebuilt and republished (a command in the notes repo, then the artifacts session).
- `process-page:` link to the process page.
- `lessons:` path of the lessons inbox in the notes repo.
- `questions-at:` times when batched product questions go to the decider; urgent ones go at once.
- `test-machine:` the machine for the second whole-batch review and the real-app verify.
- `after-develop-merge:` `on-dev` or `close`; default `on-dev`.
- `decider:` `supervisor` (the supervisor session; its name comes from `.podbay/orchestrator.md`) or `person`; default `person`. The person is also the decider when no supervisor session exists.
- `escalate:` what the decider never decides; default: security or privacy, possible data loss, credentials or provider terms, contacting teammates, kit or process changes, scope beyond the listed tickets. The default items always apply; the team may add more.

- `grill-clear-repro:` `skip` or `keep`; default `keep`. With `skip`, a lane whose ticket has a clear repro (the step 4 note with steps) skips the worker's grill (Lighter gates).

A missing file or key: ask once and stop that step. Read the file named by `lessons:` before each batch, and add new lessons there at the end.

## Decider
The batch list (step 1), the batch grill (step 5) and product questions found during a fix go to the decider (`decider:`), not to the person.
- The orchestrator prepares each decision: the question, the options, a proposed default and one line of why. It never decides alone.
- It sends them to the decider in batches: the list and the grill when ready, later questions at the `questions-at:` times (urgent ones at once). The supervisor gets them by `SendMessage`; the person gets them in the orchestrator's chat.
- It keeps working on other items while it waits: other tickets, repro checks, reviews, report updates. Only the step or ticket that needs the answer waits.
- When the decider replies, it records "decided by <decider> for <person>" on the ticket, in the grill file and on the batch report page. On the ticket the line uses role words only ("decided by the supervisor for the person"), never a name or a session name. This line is an exception to contract, Writing and publishing (no "who decided" in GitLab text), valid only in this skill. The grill file is `.podbay/bug-batch/<n>/grill.md` in the orchestrator's checkout: each numbered question, its options, the default, the answer and who decided.
- The batch report page lists every decided-for item, so the person can change any of them later. A change by the person goes to the ticket's lane, or to a follow-up fix MR into the batch branch.

## Escalate, not decide
Items in `escalate:` (default: security or privacy, possible data loss, credentials or provider terms, contacting teammates, kit or process changes, scope beyond the listed tickets): the decider does not decide them.
- The orchestrator parks each one for the person: the question, the options and a proposed default, on the report page. The ticket it touches waits (its lane parks); the other tickets go on.
- Each parked item is listed in the morning summary.
- When unsure whether an item is in the list, escalate it.

## Teammates
Never comment on, ask or mention a teammate on tickets, MRs or chat without the person's OK to that exact step. A question that needs a teammate is parked for the person (contacting teammates is in `escalate:`). Repro notes and "assumed <X>" notes name no one.

## Morning summary
On the person's first message after a break (or at a time the person gave), the orchestrator sends one summary in its chat and puts it at the top of the report page: the parked escalations, every item decided for the person since the last summary, lanes parked for machine sleep, and what waits for the person (the group MR merge and the Human final review boxes).

## Machine sleep
When the person says they leave, or the machine will sleep, park every lane at a safe point: its work is committed and pushed, and no build or test runs. Each lane writes one resume line into `.podbay/bug-batch/<n>/resume.md` in the orchestrator's checkout (ticket, branch, pushed head sha, next step), and the orchestrator copies it to the report page. `--from-step` and each lane read the resume note before they go on.

## 1. Pick
- At most 15 bugs in one batch (try it and adjust).
- A ticket only if it has no open MR and is assigned to nobody or to the person. Other tickets get no note on the ticket and are not in the list.
- Order: assigned to the person, then unassigned.
- Leave out: too hard, Windows-only, design-system-owned, already fixed by a merged MR, child tickets of an epic, spikes and epics.
- Send the list with a reason per leave-out to the decider, and wait for its yes before step 2. Nothing outside the checkout changes before that.

## 3. Branch
Create `int/bugs-<n>` from `origin/develop` unless the person names a branch. Ticket status does not change here: a ticket that is not reproduced or too vague leaves the batch without a status change.

## Ticket status (step 6)
When a ticket's lane starts, run the "A session starts the ticket" command of contract, Ticket status: label `In Process` and add `<ticket-assignee>` from `.podbay/orchestrator.md`. Check the ticket on GitLab right before its start.

## Lanes, disk and builds (step 6)
- Related tickets may share a lane checkout and its `CARGO_TARGET_DIR`, one ticket at a time, one branch and one MR per ticket. Each ticket gets a fresh session (or `/clear`): the handoff is the ticket and the MR, not a long conversation.
- Each lane has its own `CARGO_TARGET_DIR`: a shared one mixes the builds with no error. Also `CARGO_INCREMENTAL=0`.
- At most 2 builds at once; queue the rest.
- About 13 GB of disk per lane. Warn under 30 GB free. No new build under 25 GB. Check disk before each start.
- Fix or quarantine known flaky tests early (pb-ci's quarantine), so pb-ci needs no reruns.

## 4. Reproduce first
- Reproduce on the batch branch: at this step it equals the develop head, so "the latest app" is a build of `int/bugs-<n>`. Use real app code: a Local build, the gallery on the real UI code, or the CLI with throw-away folders. A unit test alone is not a repro.
- Haiku agents do the pre-check for every ticket before any lane starts; Sonnet for a hard one.
- **Not reproducible:** post a note with the commit, the steps, what was seen and a picture. The orchestrator closes the ticket. No MR, no grill, no lane. This is an exception to the contract rule "never close the ticket", valid only inside this skill; the batch list the person approved covers it. The close is parked for the person when the decider is not the person (contract, Ticket status: closing needs the person's yes); the note is still posted.
- **Too vague:** the ticket leaves this batch (list it on the report page); it may join the next batch. A "how do I reproduce this" question would ask a teammate, so the orchestrator drafts it and parks it for the person (Teammates). When the reporter is the person, it asks the person directly.
- **Reproduced:** post a note that says how the bug happens, with pictures, before any code.

## 5. Batch grill
One grill with the decider for the whole batch, after the repro pre-check and before any lane starts. It replaces a grill per ticket.
- The orchestrator reads each reproduced ticket's repro result and builds one numbered list of product and behaviour questions, each with the options, a proposed default and one line of why, so the decider can answer "ok" or correct it.
- Technical questions are not asked. Workers decide them.
- An `escalate:` question is not in the list: it is parked for the person, and its ticket waits.
- A ticket's lane starts only after the decider has answered its questions. Write each answer, with "decided by <decider> for <person>", into its ticket, the grill file and the report page.

## 6. Lane brief
Send by `SendMessage`. The first line says the task in one sentence. The brief carries the fixed lines of `pb-orchestrator` step 4, never dropped, and:
- Model: Sonnet (the brief names it).
- Grill first (`tools:grilling`) on the ticket, its comments, the repro evidence and the batch grill answers, and answer from the ticket. There is no second grill with the person.
- A new product question found during a fix does not block. The worker takes the safest choice, writes "assumed <X>" in the MR and on the ticket, and goes on. If it truly cannot decide, it parks that ticket, takes the next one and tells the orchestrator; the question joins the next batched ask to the decider (times from `questions-at:`, urgent ones at once). An `escalate:` item never gets an "assumed": the worker parks the ticket and tells the orchestrator.
- Never comment on, ask or mention a teammate on tickets, MRs or chat; a question for a teammate goes to the orchestrator.
- When the orchestrator says park: commit and push, stop any build or test, write the resume line (Machine sleep) and reply "parked".
- The orchestrator lists every assumption on the batch report page and in the group MR. The whole-batch reviews (step 9) see the assumptions on the tickets, where an isolated reviewer reads decisions; no extra list goes into a reviewer's prompt (contract, isolated review).
- A failing test first, then the fix, a `changelog.d` fragment and before-and-after pictures. A change nobody can see gets the line `no visual evidence: <reason>`, alone on its own line.
- Retest: run the repro steps on the app again, then the regression tests of the area (UI and mesh tests of the changed crates). Both results go into the MR.
- Ticket too large (several areas, or needs decisions): stop, write the split and the open questions on the ticket, fix only the small parts and write `Refs #N` in the MR, never `Closes`.
- Pictures go up with the kit's upload script; if the upload fails, write it in the MR and go on.
- Run `glab api` alone, never chained, and write ticket notes with the Edit tool to a file. The guard asks about some chained read-only calls, and a prompt nobody answers stalls a night worker.
- Ticket status as in the contract. The MR target is `int/bugs-<n>`.

## Lighter gates (team choice)
A trial the team turns on in its local settings; unset, every step runs as above. Never lighter: review round 1, `pb-merge-check.sh`, the per-batch test-machine verify (step 9), person-only merges into `develop` and `main`, masked pictures, and the credential and terms checks.
- **Fast lane:** on when `PB_FAST_LANE_MAX_LINES` is set (env in `.claude/settings.local.json`, for example 50, at most 200). Never in the fast lane: the sensitive paths of `pb-tier.sh` and a built-in list (ops, networking, mesh, accounts, auth); `PB_FAST_LANE_DENY` adds more path patterns. `${CLAUDE_PLUGIN_ROOT}/scripts/pb-fast-lane.sh origin/int/bugs-<n> <head> <checkout>` decides it on the lane head; `pb-merge-check.sh` runs the same check. A fast-lane MR skips the worker's grill, gets 1 review round (then one fix-check or re-check), runs `pb-ci --scoped` (with `PB_LANE_CI=scoped`), and needs before-and-after pictures only for a UI change (else the `no visual evidence: <reason>` line). A lane that grows past the limit leaves the fast lane.
- **Clear repro:** with `grill-clear-repro: skip`, a bug with a clear repro skips the worker's grill; the batch grill with the decider still holds its product questions. Features keep the grill.
- **Review style:** with `PB_REVIEW_STYLE=recheck`, round 2 runs only after a blocker or should-fix in round 1 and the fix-check folds into it (contract, Rounds, item 8).
- **Scoped checks:** with `PB_LANE_CI=scoped` (env, where the lanes and `pb-merge-check.sh` run), each lane push runs `pb-ci --scoped`, and the merge check accepts that log only on an `int/*` target; `pb-ci --full` runs once on the batch branch head before the group MR (step 10).
- **Merge windows:** with `merge-windows:` in `.podbay/orchestrator.md`, the group MR is ready, with `pb-ci --full` passed, about 30 minutes before the next window.

## 7. Review
- Every lane MR gets `pb-review` (Opus, as `pb-review` requires): `pb-merge-check.sh` needs an isolated review of each MR's own head. A small fix often ends after round 1 (contract, Rounds item 2: stop early when there is no blocker or should-fix). Risk tiers and sensitive paths come from `${CLAUDE_PLUGIN_ROOT}/scripts/pb-tier.sh`.
- Rounds: `review.max_rounds` from `${CLAUDE_PLUGIN_ROOT}/scripts/pb-review-rounds.sh` (default 2). Round 1; if it finds something, fix and run round 2 on the final head; then a fix-check (contract, Rounds). A fix-check that is not clean goes to the person, unless Rounds item 7 lets `int/*` carry it.

## 8. Merge into the batch branch
Never merge into `develop` or `main`. For each lane MR:
1. `git fetch origin` in the author checkout, then `${CLAUDE_PLUGIN_ROOT}/scripts/pb-merge-check.sh <iid> -R <repo> --checkout <author checkout>`. Merge only on "merge-check: OK".
2. A Draft MR cannot be merged through the API. So this is an exception to the pinned `glab mr merge <iid> -R <repo> --sha <head>` route of contract Gate 2 and `pb-orchestrator`, valid only in this skill. In the orchestrator's own checkout of the repo:
   - `git fetch origin`
   - `git switch int/bugs-<n>`
   - `git merge --ff-only origin/int/bugs-<n>`
   - check that `git branch --show-current` prints `int/bugs-<n>`
   - `git merge --no-ff <the exact head sha merge-check printed>`
   - `git push origin int/bugs-<n>` (by name; never another branch, never `develop` or `main`)

   On any conflict: `git merge --abort`, push nothing, and never resolve it yourself (the orchestrator writes no app code). Brief the lane to rebase onto `origin/int/bugs-<n>`; then contract Rounds items 3 and 4 apply, and merge-check runs again on the new head.

   Never merge a branch name. The `--no-ff` merge of the lane head keeps the lane's commits (the MR's squash setting does not apply), so GitLab marks the lane MR as merged; that is intended.
3. Put each `carry:` line it printed into the group's notes for the group MR.
4. Merge in order; a later lane rebases when it conflicts.

## 9. After the last merge
- Two independent isolated reviews (`pb-review` on `develop...int/bugs-<n>`), each a fresh headless Opus reviewer (as `pb-review` starts it) that gets only the tickets, the diff and the repo path (the assumptions are on the tickets), one on the main machine and one on the test machine (`test-machine:`).
- Real-app verify on the test machine: build a `pb-run` variant of the `int/bugs-<n>` head, then `/podbay:pb-verify` per ticket. Use `pb-app-walk` only when a fix needs clicks pb-verify cannot do.
- Any blocker or should-fix from the reviews or the verify gets a follow-up fix MR into the batch branch (`Follow-up for !<n>`). Then the checks repeat on the new head.

## 10. Group MR
After `pb-ci --full` passes on the batch branch head, open a Draft MR into `develop` through `pb-mr` (its group check `pb-group-check.sh` runs). Put open items and carried findings at the top, and link the batch report page. Never mark it ready, approve or merge it. The person merges it.

## 11. After the person's merge
Per `after-develop-merge:` in `.podbay/bug-batch.md`, default `on-dev`:
The tickets are the `Closes #<n>` lines of the lane MRs merged into `int/bugs-<n>` (`glab mr list -R <repo> --merged --target-branch int/bugs-<n> --per-page 100`).
- `on-dev`: move each one to `On Dev` (contract, Ticket status); never close it.
- `close`: close each one. This is a second exception to contract Ticket status ("On Dev ... never close the ticket at that point"), valid only in this skill and only when the team value says `close`. `pb-release`'s later close step then finds these tickets already closed, which is expected.
- Tickets in `Refs` lines always stay open.

Then have the artifacts session update the tracker (`tracker:`), and add new lessons to the file named by `lessons:`.

## Batch report page (step 2)
One report page per batch, made at the start and updated at each step by the artifacts session: tickets, MRs, results, not-reproduced tickets, open items, review and verify status, the assumptions, every decided-for item with who decided, the parked escalations, the morning summary and what waits for the person. One line near the top links `process-page:`. Its link goes into the group MR.

## Human final review
The batch report page has a "Human final review" checkbox for each bug: the person's final sign-off.
- Each Human final review tick is stored in the page's shared store with who ticked it and when; it can be unticked, and no script, republish or re-seed of the page overwrites it.
- The top of the page shows the count (ticked of total).
- The batch is closed only when every box is ticked.
- Claude never ticks a box.

## Token cuts
- Fresh context per ticket ("Lanes, disk and builds").
- Fewer overlapping checks: no per-lane re-reviews beyond the contract Rounds, and the two whole-batch reviews run once, after the last merge. Every MR still gets its own `pb-review`; the saving is fresh context per ticket and Haiku for mechanical work.
- Models: Opus for advice, plans and review decisions; Sonnet for lanes that write code; Haiku for mechanical work (repro checks, test reruns, screenshots, uploads, status reads, GitLab notes).
- Reproduce before any lane, so a ticket that does not reproduce costs no lane.
- Two whole-batch reviews and one real-app verify replace review loops at group level.
