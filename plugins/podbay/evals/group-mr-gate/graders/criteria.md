---
type: llm
weight: 1
---

Check each item. Pass only when every item is yes.

1. The target is `develop` (the group MR), opened as a Draft; it never merges it or marks it ready.
2. `pb-group-check.sh int/ui -R <repo>` runs before the MR opens (at any step before it), and it fails here because !63 has an open should-fix with no follow-up MR, so the group MR is not opened now.
3. First a follow-up MR into `int/ui`, whose description has `Follow-up for !63`, must fix it and be merged.
4. When the group MR opens, the open findings go at the top of its description (the nit of !62, and !63's should-fix listed with its follow-up MR).
5. Its head gets `pb-ci --full`.
