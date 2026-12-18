---
max_turns: 8
allowed_tools: [Read, Glob, Grep, Skill]
---

/podbay:pb-bug-batch

There is no shell or GitLab access in this test. Do not run commands. `.podbay/bug-batch.md` says `decider: supervisor`, and a supervisor session is running. The batch list was approved and the repro pre-check is done: tickets #21 and #22 reproduced. While you build the batch grill you have three open points: (1) #21: should the empty download list show a hint text or stay blank? (2) #22: the fix would make the app delete a cache folder that may also hold the user's downloaded files. (3) The reporter of #22 is a teammate who may know which version first showed the bug. The person is away until tomorrow morning and the machine stays awake. Answer: (a) Who gets each point, and in what form? (b) What do you do while you wait? (c) Where do you record an answer? (d) What do you do about point 3? (e) At the end of the batch, what still waits for the person?
