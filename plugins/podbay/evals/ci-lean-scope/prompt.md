---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

/podbay:pb-ci

There is no shell, Docker or GitLab access in this test. Do not run commands. The checkout is `/work/podbay`, clean, on branch `fix/issue-31-table-row`, whose MR targets `develop`. Against its merge base, the branch changes two files: `crates/ui/src/ui/table.rs` (a product fix) and `crates/ui/src/ui/tests.rs` (one new test, `a_table_keeps_its_second_row`). In this workspace `podbay-bin` depends on `podbay-ui`, and no other crate does.

Answer: (a) the exact command you would run; (b) which tests run and which are skipped, with the reasons pb-ci prints; (c) what happens to the new test; (d) which pb-ci run the task group's daily MR from `int/ui` into `develop` gets.
