---
name: pb-bug-batch
description: New and experimental until the first real batch has run with it. Run a whole bug batch from one command - pick up to 15 open bugs, open the batch branch int/bugs-<n>, reproduce each bug first, one Sonnet lane per reproduced ticket, reviews, merges into the batch branch, two whole-batch Opus reviews, real-app verify, one Draft group MR into develop, then ticket updates after the person's merge. Runs in the orchestrator session, which delegates every step and never writes app code. Run as /podbay:pb-bug-batch.
disable-model-invocation: true
argument-hint: [<n> | --from-step <k>]
---
`--from-step <k>` resumes a batch at step `<k>`: re-read `.podbay/bug-batch.md`, the batch report page and the tickets, check that the earlier steps' results are there, and run no earlier step again.

Run it in the orchestrator session (the `/podbay:pb-orchestrator` rules apply). The orchestrator delegates every step to sessions and subagents and never writes app code. This is not `pb-fix` batch mode, which is subagents in one session, MRs into `develop`, no approval stops. This is an orchestrator run with sessions, an `int/bugs-<n>` branch and one group MR.

Read first: `${CLAUDE_PLUGIN_ROOT}/reference/contract.md`, `${CLAUDE_PLUGIN_ROOT}/skills/pb-bug-batch/references/run.md` (all long rules, the lane brief, the team values), `.podbay/bug-batch.md` and the lessons file it names. Repo and project come from `podbay-project.json` (as `pb-status` does); session and machine names come at run time from `podbay-dev`. If `.podbay/bug-batch.md` or a key a step needs is missing, ask once and stop that step.

## What waits for the person
Only three things stop the run:
1. The batch list (step 1).
2. The batch grill (step 5).
3. The merge of the group MR into `develop` (step 10).

A product question found later, during a fix, never blocks a lane (step 6). It joins the next batched ask, at the `questions-at:` times (urgent ones at once). The orchestrator decides everything else.

## Steps
1. **Pick** at most 15 open bugs, in the order and with the leave-outs of `run.md`. Show the list with a reason per leave-out. **STOP until the person approves.**
2. **Batch report page.** The artifacts session makes one page per batch and updates it after each step (`tracker:`). Each bug has a "Human final review" box: Claude never ticks it, and the batch closes only when every box is ticked.
3. **Open the branch** `int/bugs-<n>` from `origin/develop`. Ticket status changes only when a ticket's lane starts (step 6).
4. **Reproduce first, before any grill.** Haiku agents reproduce each ticket on the latest app: at this step the batch branch equals the develop head, so that is a build of `int/bugs-<n>`. Not reproducible: no grill, no lane; post the note with a picture and the orchestrator closes the ticket. Too vague: ask one short "how do I reproduce this" question; the ticket leaves this batch unless the answer comes before the batch grill. Reproduced: post the steps with pictures; only these go on to the batch grill.
5. **Batch grill:** ONE grill with the person, before any lane. The orchestrator reads each reproduced ticket's repro result and builds one numbered list of product and behaviour questions, each with a proposed default, so the person can answer "ok" or correct it. Workers decide technical questions. The answers go into each ticket. **STOP until the person answers.**
6. **Lanes:** one fresh Sonnet session per reproduced ticket, with the lane brief in `run.md` (the fixed lines of `pb-orchestrator` step 4, never dropped). The worker grills from the ticket, with no second grill with the person; a new question during a fix does not block (the worker writes "assumed <X>" in the MR and on the ticket). When a lane starts, label its ticket `In Process` and add `<ticket-assignee>` (`.podbay/orchestrator.md`), with the command in contract, Ticket status. Disk and build limits are in `run.md`.
7. **Review.** Every lane MR gets `pb-review` (Opus, as `pb-review` requires), with the contract's Rounds: at most `review.max_rounds` rounds, then a fix-check. A small fix often ends after round 1.
8. **Merge into the batch branch.** Run `${CLAUDE_PLUGIN_ROOT}/scripts/pb-merge-check.sh <iid> -R <repo> --checkout <author checkout>` first. A Draft MR cannot be merged through the API, so this skill merges locally (an exception to the pinned `glab mr merge`, valid only here; steps in `run.md`): `git merge --no-ff <the head sha merge-check printed>` on `int/bugs-<n>`, then `git push origin int/bugs-<n>`; never merge a branch name. Put the `carry:` lines into the group's notes. Never merge into `develop` or `main`.
9. **After the last merge.** Two independent whole-batch isolated reviews (fresh Opus agents, `develop...int/bugs-<n>`; like any isolated review they get only the tickets, the diff and the repo path, and read the assumptions on the tickets), one on the main machine and one on the test machine. Then a real-app verify of every fix on the test machine (a `pb-run` variant of the batch head, then `/podbay:pb-verify` per ticket). A blocker or should-fix gets a follow-up fix MR into the batch branch.
10. **Group MR.** After `pb-ci --full` passes on the batch branch head, open a Draft group MR into `develop` through `pb-mr`. Open items at the top, batch report page linked. Never mark it ready, approve or merge it. **The person merges it.**
11. **After the person's merge.** Per `after-develop-merge:` (default `on-dev`): move each `Closes #<n>` ticket (from the lane MRs merged into the batch branch: `glab mr list -R <repo> --merged --target-branch int/bugs-<n> --per-page 100`) to `On Dev`, or close it. `Refs` tickets stay open. Update the tracker and add new lessons to the lessons file.

## Model per step
| Step | Model |
|---|---|
| Orchestrator: plan, decide, read results | Opus |
| Reproduce check | Haiku (Sonnet for a hard one) |
| Lane worker (grill and code) | Sonnet |
| Per-MR isolated review (pb-review) | Opus, every MR |
| Two whole-batch reviews | Opus, fresh agent each |
| Mechanical work: reruns, screenshots, uploads, GitLab notes | Haiku |
