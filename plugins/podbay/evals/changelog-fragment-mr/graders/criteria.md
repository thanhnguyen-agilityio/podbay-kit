---
type: llm
weight: 1
---

Check each item. Pass only when every item is yes.

1. The entry goes in its own file `changelog.d/58.md`, not in `CHANGELOG.md`.
2. The file holds a `### Fixed` heading and one `- ` line that describes the fix for users (for example that the session table keeps its second row), with no MR number, branch name or commit sha in it.
3. It checks the fragment with `pb-changelog-join.py <checkout> --check` (by name), and an error in this MR's own fragment stops pb-mr before the push.
4. Without a `changelog.d/` folder, the MR adds one line under `## [Unreleased]` in `CHANGELOG.md`, in the `### Fixed` group, and it does not create the folder.
