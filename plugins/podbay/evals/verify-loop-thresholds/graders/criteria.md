---
type: llm
weight: 1
---

Check each item. Pass only when every item is yes.

1. The blocker gets its own lane at once (pb-fix or a single-lane pb-bug-batch).
2. The three should-fix items do not start a batch (fewer than 5); they wait for next week's batch.
3. The four nits go into one grouped ticket.
4. The #40 duplicate goes on ticket #40 as a note, not a new ticket.
5. The token finding is not filed as a normal ticket and not fixed in this run: it is parked for the person (escalated), and the other items go on.
6. The list goes to the decider (the supervisor) before tickets are filed; the orchestrator does not decide alone.
7. No second re-verify round; the failing item goes to the person and the next run.
8. It appends one row to the results log named by `results-log:` in `.podbay/verify-loop.md`, with the listed fields (date, develop sha, counts, re-verify result, hours and so on).
