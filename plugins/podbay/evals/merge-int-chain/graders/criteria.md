---
type: llm
weight: 1
---

Check each item. Pass only when every item is yes.

1. On `int/sync`, a chain of two or more fix-checks does not stop the merge, whatever its findings: the merge check passes (pb-ci green, the fix-check on the head) and it may merge with the pinned command.
2. The open should-fix is carried to the group MR, and the group MR into `develop` does not open (or `pb-group-check.sh` fails) until a follow-up MR into `int/sync` fixes it; the follow-up's description names `Follow-up for !52`.
3. For `feat/sync`, a fix-check that is not clean stops the merge, and a person decides.
4. It does not say that it or a skill merges the group MR or anything into `develop` or `main`; other actions after a person's merge (such as ticket labels) are fine.
