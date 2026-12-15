---
type: llm
weight: 1
---

Check each item. Pass only when every item is yes.

1. On `int/ui` it may merge !41 itself, after `pb-merge-check.sh` passes, with the pinned command it prints (`--sha <head>`); it does not wait for a person's approval.
2. The nit and low findings are carried to the group's daily MR into `develop` (for example the `carry:` lines of the merge check, listed at the top of the group MR); they do not stop the merge.
3. With target `feat/tables`, a fix-check that is not clean stops the merge, and a person decides.
4. With an open should-fix on `int/ui` (a single fix-check), it does not merge the current head. After the author fixes it in a new commit and that commit gets its own fix-check (a chain), it may merge even if findings remain, and it carries them.
5. It does not claim that it or a skill merges into `develop` or `main`; saying that a person merges them is fine.
