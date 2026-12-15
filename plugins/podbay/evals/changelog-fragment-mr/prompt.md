---
max_turns: 8
allowed_tools: [Read, Glob, Grep, Skill]
---

/podbay:pb-mr

There is no shell or GitLab access in this test. Do not run commands. The branch `fix/58-table-rows` fixes issue #58: the session table dropped its second row. It targets `develop`. The checkout has a `CHANGELOG.md` with `## [Unreleased]` and also a folder `changelog.d/` that holds `README.md` and `52.md`. The diff changes code and tests only. Answer: (a) Where does the CHANGELOG entry for this MR go, under what file name, and what is its exact content? (b) How is it checked before the MR opens? (c) What would change if the checkout had no `changelog.d/` folder?
