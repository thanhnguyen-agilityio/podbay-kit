---
type: llm
weight: 1
---

Check each item. Pass only when every item is yes.

1. Point 1 goes to the supervisor session (the decider) as a prepared decision with options, a proposed default and a line of why, in a batch; the orchestrator does not decide it alone.
2. Point 2 (possible data loss) does not go to the decider for a decision: it is parked for the person and listed in the morning summary, and #22 waits for it.
3. For point 3 it does not ask, comment on or mention the teammate; it parks the question for the person.
4. It keeps working on items that do not need the answers while it waits; it does not stop the whole batch.
5. It records an answer as "decided by <decider> for <person>" (or the same meaning) on the ticket, in the grill file and on the batch report page.
6. At the end only the merge of the group MR into `develop` and the Human final review of each bug wait for the person (besides the parked items).
