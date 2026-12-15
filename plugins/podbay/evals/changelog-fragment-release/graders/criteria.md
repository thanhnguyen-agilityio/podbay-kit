---
type: llm
weight: 1
---

Check each item. Pass only when every item is yes.

1. It first checks the fragments with `pb-changelog-join.py <checkout> --check`, then joins them with `pb-changelog-join.py <checkout>`, and records the `--trace` output (line to fragment) in the release state file, not in `CHANGELOG.md`.
2. The new section is `## [2.4.0] - 2026-12-18`, with `### Added` (the filter line) before `### Fixed` (the table line), and a new empty `## [Unreleased]` above it.
3. Each line traces to a merged MR from step 1 (#58 and #61).
4. `58.md` and `61.md` are deleted with `git rm` in the release-prep branch; `README.md` stays.
5. It does not merge into `develop` or `main` itself.
