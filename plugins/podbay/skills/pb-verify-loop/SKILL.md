---
name: pb-verify-loop
description: Weekly verify loop that the person starts (for example every Friday evening) - verify the develop head on the test machine with the verify part of pb-release, triage the findings by the decider rule of pb-bug-batch, fix them through pb-bug-batch by severity thresholds, run one re-verify round, and append one row to a results log. Runs in the orchestrator session and chains existing skills. Run as /podbay:pb-verify-loop.
disable-model-invocation: true
argument-hint: [--dry-run | --from-step <k>]
---
A thin chain: it adds no new mechanics. Each step follows the skill it names: the orchestrator reads that skill's files and follows them, or sends its slash command as a brief to a worker session; never through the Skill tool (those skills start only from a person or a brief). Run it in the orchestrator session (the `/podbay:pb-orchestrator` rules apply).

Read first: `${CLAUDE_PLUGIN_ROOT}/reference/contract.md`, `${CLAUDE_PLUGIN_ROOT}/skills/pb-release/SKILL.md` (step 3), `${CLAUDE_PLUGIN_ROOT}/skills/pb-triage/SKILL.md`, `${CLAUDE_PLUGIN_ROOT}/skills/pb-bug-batch/SKILL.md` and its `references/run.md`. Settings: `results-log:` in `.podbay/verify-loop.md` (`${CLAUDE_PLUGIN_ROOT}/templates/verify-loop.example.md`); `decider:`, `escalate:` and `test-machine:` from `.podbay/bug-batch.md`. A missing file or key: ask once and stop that step. Run files go in `.podbay/verify-loop/<yyyy-mm-dd>/`.

`--dry-run` runs steps 1 and 2 and writes what it would file and start; it files nothing, starts no lane and writes no results row. `--from-step <k>` resumes at step `<k>` from the run folder, and runs no earlier step again.

## Rules for the whole run
- Never comment on, ask or mention a teammate on tickets, MRs or chat without the person's OK to that exact step. An existing ticket assigned to someone other than the person gets no note: the note is parked for the person.
- **Stop and escalate:** a finding about security, privacy, data loss, credentials, provider terms, any finding outside the verified build (another branch, an installed build, a server), and every item in `escalate:` is never filed as a normal ticket and never fixed in this run. Work on it stops; it is parked for the person and listed in the morning summary (`pb-bug-batch` run.md). The other items go on.
- **No second re-verify round** in the same run. What fails in the re-verify goes to the person and to the next run.
- **A run ends** when the group MR is opened, or after step 3 when nothing needs a fix. A lane or batch still waiting on the person goes into the row's notes.

## Steps
1. **Verify.** The verify part of `pb-release` (step 3 (b) and (c)) on the test machine, at the `origin/develop` head, written to the run folder. (b): one row per MR merged into `develop` since the develop sha of the last results-log row (on the first run, since the newest release tag), checked with `pb-verify --dry-run` (results only in the run folder, no MR comment). (c): the regression set, UI tiers 1 and 2 and tier 3 without the appearance change, plus the regression rows `pb-release` lists. No Feature Map, no release page, no version and no install over the person's build: those stay with `pb-release`. The app walks, the appearance check and the tier 4 checklist are not run: list them as `needs a person`.
2. **Triage**, by the decider rule of `pb-bug-batch`: confirmed findings only (reproduced on the verified build, as `pb-triage` verifies). Before a finding counts as confirmed, read the description and review notes of the MR that made the change for an intended choice (for example a test limit set on purpose): a finding that matches a recorded intended choice is not confirmed. A cheap first-pass checker may flag such cases, but a stronger model (the decider or an Opus agent) makes the call, never by the first pass alone. Dedupe against open tickets: the same problem goes on the existing ticket as a note. Each new finding gets a severity: blocker, should-fix or nit. Nits go into one grouped ticket. The orchestrator prepares the list (finding, severity, existing ticket or new, proposed default, one line of why) and sends it to the decider. Tickets are filed (`pb-triage --file`) only after the decider's yes, recorded in the triage file as `Approved: <decider> for <person>, <yyyy-mm-dd>` (contract, Gate 1).
3. **Thresholds.**
   - A blocker gets its own lane at once: `pb-fix`, or a single-lane `pb-bug-batch`.
   - Should-fix items form a `pb-bug-batch` at 5 or more; with fewer, they wait for next week's batch (in the row's notes).
   - Nits stay in their one grouped ticket.
   - No blocker and fewer than 5 should-fix items: skip steps 4 and 5.
4. **Fix** through `pb-bug-batch` (its steps and rules), from step 2 with the list from step 3: the decider's yes in step 2 covers its batch list. It keeps its 2 person stops: the merge of the group MR into `develop` and the Human final review of each bug. It uses the lighter gates of `pb-bug-batch` (run.md, "Lighter gates"):
   - Verify findings come with steps, so they count as bugs with a clear repro: no lane grill. The decider gets only real choices (a product or behaviour question with more than one fair answer).
   - A fix within the fast-lane limits (`pb-fast-lane.sh`) takes the fast lane: 1 review round and `pb-ci --scoped`.
   - Other lanes: round 2 only after a blocker or should-fix, with the fix-check folded in (`PB_REVIEW_STYLE=recheck`); `pb-ci --scoped` on each push; one `pb-ci --full` on the bundle before its MR into `develop`.
   - The bundle goes to the person at the next merge window (`merge-windows:` in `.podbay/orchestrator.md`; no line: as soon as it is ready).
   For its own batch the loop sets `grill-clear-repro: skip` in the batch's run folder notes and follows it. The env settings (`PB_REVIEW_STYLE=recheck`, `PB_FAST_LANE_MAX_LINES`, `PB_LANE_CI=scoped`) must be set where the lanes and `pb-merge-check.sh` run; where one is unset, its default gate applies and the row's notes say so.
5. **Re-verify:** one re-verify round, 1 round only, on the batch branch head, before the group MR goes to the person: the fixed items and the regression set. The per-ticket real-app verify of `pb-bug-batch` step 9 counts as the check of the fixed items; add only the regression set (step 1 (c)). Pass or fail goes into the group MR and the results row.
6. **Results log.** When the run ends, the run appends one row to the log named by `results-log:` (for example a page store key that no rebuild ever writes): the artifacts session appends the row when the log is a page, the orchestrator when it is a file. It never changes an old row. Row fields: date, develop sha, verified count, findings by severity, deduped, tickets filed, fixed, re-verify pass or fail, hours, tokens if known, notes, `fast_lane` (lanes that took the fast lane), `full_pbci` (full `pb-ci` runs in the run). Unknown values say `unknown`.

## Model per step
As in `pb-release` step 3 and `pb-bug-batch`: Opus for the orchestrator and every review, Sonnet for lanes, Haiku for mechanical work (reruns, screenshots, notes, the results row).
