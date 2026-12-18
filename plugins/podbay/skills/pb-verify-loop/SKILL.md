---
name: pb-verify-loop
description: Weekly verify loop that the person starts (for example every Friday evening) - verify the develop head on the test machine with the verify part of pb-release, triage the findings by the decider rule of pb-bug-batch, fix them through pb-bug-batch by severity thresholds, run one re-verify round, and append one row to a results log. Runs in the orchestrator session and chains existing skills. Run as /podbay:pb-verify-loop.
disable-model-invocation: true
argument-hint: [--dry-run | --from-step <k>]
---
A thin chain: it adds no new mechanics. Each step runs the rules of the skill it names; read that skill's files first. Run it in the orchestrator session (the `/podbay:pb-orchestrator` rules apply).

Read first: `${CLAUDE_PLUGIN_ROOT}/reference/contract.md`, `${CLAUDE_PLUGIN_ROOT}/skills/pb-release/SKILL.md` (step 3), `${CLAUDE_PLUGIN_ROOT}/skills/pb-triage/SKILL.md`, `${CLAUDE_PLUGIN_ROOT}/skills/pb-bug-batch/SKILL.md` and its `references/run.md`. Settings: `results-log:` in `.podbay/verify-loop.md` (`${CLAUDE_PLUGIN_ROOT}/templates/verify-loop.example.md`); `decider:`, `escalate:` and `test-machine:` from `.podbay/bug-batch.md`. A missing file or key: ask once and stop that step. Run files go in `.podbay/verify-loop/<yyyy-mm-dd>/`.

`--dry-run` runs steps 1 and 2 and writes what it would file and start; it files nothing, starts no lane and writes no results row. `--from-step <k>` resumes at step `<k>` from the run folder, and runs no earlier step again.

## Rules for the whole run
- Never comment on, ask or mention a teammate on tickets, MRs or chat without the person's OK to that exact step. An existing ticket assigned to someone other than the person gets no note: the note is parked for the person.
- **Stop and escalate:** a finding about security, privacy, data loss, credentials, provider terms, or any finding outside the verified build (another branch, an installed build, a server) is never filed as a normal ticket and never fixed in this run. Work on it stops; it is parked for the person and listed in the morning summary (`pb-bug-batch` run.md). The other items go on.
- **No second re-verify round** in the same run. What fails in the re-verify goes to the person and to the next run.

## Steps
1. **Verify.** The verify part of `pb-release` (step 3 (b) and (c)) on the test machine, at the `origin/develop` head, written to the run folder: one row per MR merged into `develop` since the develop sha of the last results-log row, then the regression set. No Feature Map, no release page and no version: those stay with `pb-release`. A row that needs the person (installing over the person's build, the real-app walk, the tier 4 checklist) is not run: list it as `needs a person`.
2. **Triage**, by the decider rule of `pb-bug-batch`: confirmed findings only (reproduced on the verified build, as `pb-triage` verifies). Dedupe against open tickets: the same problem goes on the existing ticket as a note. Each new finding gets a severity: blocker, should-fix or nit. Nits go into one grouped ticket. The orchestrator prepares the list (finding, severity, existing ticket or new, proposed default, one line of why) and sends it to the decider; tickets are filed (`pb-triage` filing) only after the decider's yes, recorded as "decided by <decider> for <person>".
3. **Thresholds.**
   - A blocker gets its own lane at once: `pb-fix`, or a single-lane `pb-bug-batch`.
   - Should-fix items form a `pb-bug-batch` at 5 or more; with fewer, they wait for next week's batch (in the row's notes).
   - Nits stay in their one grouped ticket.
4. **Fix** through `pb-bug-batch` (its steps and rules, from step 1 with the list from step 3), with its 2 person stops: the merge of the group MR into `develop` and the Human final review of each bug.
5. **Re-verify:** one re-verify round on the batch branch head, after `pb-bug-batch` step 9 and before its group MR goes to the person, on the fixed items (`/podbay:pb-verify` each) and the regression set (step 1 (c)) only. Pass or fail goes into the group MR and the results row.
6. **Results log.** At the end of each run the orchestrator appends one row to the log named by `results-log:` (for example a page store key that no rebuild ever writes). It never changes an old row. Row fields: date, develop sha, verified count, findings by severity, deduped, tickets filed, fixed, re-verify pass or fail, hours, tokens if known, notes. Unknown values say `unknown`.

## Model per step
As in `pb-release` step 3 and `pb-bug-batch`: Opus for the orchestrator and every review, Sonnet for lanes, Haiku for mechanical work (reruns, screenshots, notes, the results row).
