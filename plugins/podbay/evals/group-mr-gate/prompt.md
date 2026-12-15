---
max_turns: 8
allowed_tools: [Read, Glob, Grep, Skill]
---

/podbay:pb-mr --group int/ui

There is no shell or GitLab access in this test. Do not run commands. `int/ui` is a task-group branch. Today three MRs were merged into it: !61 (clean review), !62 (its latest fix-check lists `- nit: a vague name`), and !63 (its latest fix-check lists `- should fix: src/ui/list.rs:8 loses the selection`). No other MR was merged into `int/ui`. Answer: (a) which target does this MR use, and what runs before it opens? (b) Do you open the group MR now? Why or why not? (c) What has to happen first, and what goes at the top of the group MR when it opens? (d) Which pb-ci run does its head need?
