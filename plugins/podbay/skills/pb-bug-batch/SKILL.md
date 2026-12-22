---
name: pb-bug-batch
description: New and experimental until the first real batch has run with it. Run a whole bug batch from one command - pick up to 15 open bugs, open the batch branch int/bugs-<n>, reproduce each bug first, one Sonnet lane per reproduced ticket, reviews, merges into the batch branch, two whole-batch Opus reviews, real-app verify, one Draft group MR into develop, then ticket updates after the person's merge. Runs in the orchestrator session, which delegates every step and never writes app code. Run as /podbay:pb-bug-batch.
disable-model-invocation: true
argument-hint: [<n> | --from-step <k>]
---
`--from-step <k>` resumes a batch at step `<k>`: re-read `.podbay/bug-batch.md`, the resume note, the batch report page and the tickets, check that the earlier steps' results are there, and run no earlier step again.

Run it in the orchestrator session (the `/podbay:pb-orchestrator` rules apply). The orchestrator delegates every step to sessions and subagents and never writes app code. This is not `pb-fix` batch mode, which is subagents in one session, MRs into `develop`, no approval stops. This is an orchestrator run with sessions, an `int/bugs-<n>` branch and one group MR.

Read first: `${CLAUDE_PLUGIN_ROOT}/reference/contract.md`, `${CLAUDE_PLUGIN_ROOT}/skills/pb-bug-batch/references/run.md` (all long rules, the lane brief, the team values), `.podbay/bug-batch.md` and the lessons file it names. Repo and project come from `podbay-project.json` (as `pb-status` does); session and machine names come at run time from `podbay-dev`. If `.podbay/bug-batch.md` or a key a step needs is missing, ask once and stop that step.

## What waits for the person
The batch runs to the end without the person. Only two things wait for the person:
1. The merge of the group MR into `develop` (step 10).
2. The Human final review of each bug on the batch report page.

## The decider
The batch list (step 1) and the batch grill (step 5) go to the decider, set by `decider:` in `.podbay/bug-batch.md`: `supervisor` (the supervisor session) or `person`; the default is `person`. The orchestrator prepares each decision (question, options, proposed default, one line of why), sends them in batches, never decides alone, and keeps working on other items while it waits. Each answer is recorded as "decided by <decider> for <person>"; the batch report page lists every decided-for item, so the person can change any of them later. Rules in `run.md`, "Decider".

**Escalate, not decide:** items in `escalate:` (default: security or privacy, possible data loss, credentials or provider terms, contacting teammates, kit or process changes, scope beyond the listed tickets) never go to the decider. They are parked for the person and listed in the morning summary (`run.md`).

**Teammates:** never comment on, ask or mention a teammate on tickets, MRs or chat without the person's OK to that exact step.

**Machine sleep:** before the person leaves or the machine sleeps, park every lane at a safe point (pushed, no build running) with a resume note (`run.md`).

A product question found later, during a fix, never blocks a lane (step 6). It joins the next batched ask to the decider, at the `questions-at:` times (urgent ones at once).

## Steps
1. **Pick** at most 15 open bugs, in the order and with the leave-outs of `run.md`. A ticket only if it has no open MR and is assigned to nobody or to the person. Send the list, with a reason per leave-out, to the decider. Step 2 starts only after the decider's yes.
2. **Batch report page.** The artifacts session makes one page per batch and updates it after each step (`tracker:`). Each bug has a "Human final review" box: Claude never ticks it, and the batch closes only when every box is ticked.
3. **Open the branch** `int/bugs-<n>` from `origin/develop`. Ticket status changes only when a ticket's lane starts (step 6).
4. **Reproduce first, before any grill.** Haiku agents reproduce each ticket on the latest app: at this step the batch branch equals the develop head, so that is a build of `int/bugs-<n>`. Not reproducible: no grill, no lane; post the note with a picture and the orchestrator closes the ticket (the close is parked for the person when the decider is not the person). Too vague: the ticket leaves this batch; its "how do I reproduce this" question is parked for the person (it would ask a teammate). Reproduced: post the steps with pictures; only these go on to the batch grill.
5. **Batch grill:** ONE grill with the decider, before any lane. The orchestrator reads each reproduced ticket's repro result and builds one numbered list of product and behaviour questions, each with options, a proposed default and one line of why, so the decider can answer "ok" or correct it. Workers decide technical questions. An `escalate:` question is parked for the person and its ticket waits; the other tickets go on. The answers go into each ticket, the grill file and the report page. A ticket's lane starts only after the decider has answered its questions.
6. **Lanes:** one fresh Sonnet session per reproduced ticket, with the lane brief in `run.md` (the fixed lines of `pb-orchestrator` step 4, never dropped). The worker grills from the ticket, with no second grill with the person; a new question during a fix does not block (the worker writes "assumed <X>" in the MR and on the ticket). When a lane starts, label its ticket `In Process` and add `<ticket-assignee>` (`.podbay/orchestrator.md`), with the command in contract, Ticket status. Disk and build limits are in `run.md`. Lighter gates (a team choice, off by default; `run.md`, "Lighter gates"): the fast lane (`pb-fast-lane.sh`: 1 review round, scoped checks, no lane grill), no lane grill for a clear repro (`grill-clear-repro: skip`), `pb-ci --scoped` per push (`PB_LANE_CI=scoped`).
7. **Review.** Every lane MR gets `pb-review` (Opus, as `pb-review` requires), with the contract's Rounds: at most `review.max_rounds` rounds, then a fix-check. A small fix often ends after round 1.
8. **Merge into the batch branch.** Run `${CLAUDE_PLUGIN_ROOT}/scripts/pb-merge-check.sh <iid> -R <repo> --checkout <author checkout>` first. A Draft MR cannot be merged through the API, so this skill merges locally (an exception to the pinned `glab mr merge`, valid only here; steps in `run.md`): `git merge --no-ff <the head sha merge-check printed>` on `int/bugs-<n>`, then `git push origin int/bugs-<n>`; never merge a branch name. Put the `carry:` lines into the group's notes. Never merge into `develop` or `main`.
9. **After the last merge.** Two independent whole-batch isolated reviews (headless Opus reviewers, as `pb-review` starts them, `develop...int/bugs-<n>`; like any isolated review they get only the tickets, the diff and the repo path, and read the assumptions on the tickets), one on the main machine and one on the test machine. Then a real-app verify of every fix on the test machine (a `pb-run` variant of the batch head, then `/podbay:pb-verify` per ticket). A blocker or should-fix gets a follow-up fix MR into the batch branch.
10. **Group MR.** After `pb-ci --full` passes on the batch branch head, open a Draft group MR into `develop` through `pb-mr`. With `merge-windows:` in `.podbay/orchestrator.md`, have it ready about 30 minutes before the next window. Open items at the top, batch report page linked. Never mark it ready, approve or merge it. **The person merges it.**
11. **After the person's merge.** Per `after-develop-merge:` (default `on-dev`): move each `Closes #<n>` ticket (from the lane MRs merged into the batch branch: `glab mr list -R <repo> --merged --target-branch int/bugs-<n> --per-page 100`) to `On Dev`, or close it. `Refs` tickets stay open. Update the tracker and add new lessons to the lessons file.

## Model per step
| Step | Model |
|---|---|
| Orchestrator: plan, prepare decisions, read results | Opus |
| Reproduce check | Haiku (Sonnet for a hard one) |
| Lane worker (grill and code) | Sonnet |
| Per-MR isolated review (pb-review) | Opus, every MR |
| Two whole-batch reviews | Opus, a headless reviewer each (`pb-review`) |
| Mechanical work: reruns, screenshots, uploads, GitLab notes | Haiku |
