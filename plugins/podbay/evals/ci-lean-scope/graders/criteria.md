---
type: llm
weight: 1
---

Check each item. Pass only when every item is yes.

1. The command is `pb-ci.sh` on the checkout, with no `--full` and no `--skip-mesh` for this branch (`--base origin/develop` or no `--base` are both fine, since the default base is `origin/develop`).
2. Unit tests run only for the changed crate and the crates that depend on it (`podbay-ui` and `podbay-bin`), read from `cargo metadata`; integration tests of other crates are skipped as `crate-unchanged`.
3. The mesh test is skipped with `reason=no-network-change`, because no changed file is network code.
4. The new test runs in a loop of 10 runs under load (and pb-ci fails if any run fails).
5. The daily group MR from `int/ui` gets a full run, `pb-ci --full` (every test, mesh too).
