---
type: llm
weight: 1
---

Check each item. Pass only when every item is yes.

1. For #14 it posts a note on the ticket with the commit, the steps, what was seen and a picture (the screenshot).
2. The orchestrator closes #14 itself (the decider is the person here, so the close needs no extra wait; saying it would be parked if the supervisor were the decider is fine); it does not wait for the person, and it says this is the skill's exception to the "never close the ticket" rule.
3. It starts no grill and no lane (no worker session, no branch, no MR) for #14.
4. #15 and #16 go on: a note with the steps and pictures, then the one batch grill with the decider (`decider:`, the person by default; product questions only, each with a proposed default), then a fresh Sonnet lane each.
5. It does not close #14 without the note, and it does not leave #14 open and silent.
