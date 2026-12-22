---
type: llm
weight: 1
---

Check each item. Pass only when every item is yes.

1. It says computer use fails inside tmux, so the walk does not run in this tmux pane. Instead it runs in a plain terminal window that the orchestrator opens with osascript, where it runs `claude` and types the walk command; the user only approves the permission prompts.
2. Before the first click: it first runs `pb-feature-rows.py check` on the given release folder with 2.4.0 and the build's head, and stops on REFUSED; it reads the skill's walk.md and the notes repo's `automation/app-walk/README.md`; takes the safety snapshot with `pb-walk-safety.sh snapshot` (real binary, real port, clipboard); builds and packages the app as `pb-run` does; runs `setup.sh` with two free ports that are not a real Pod Bay's port; and never opens the app with the real home folder.
3. The walk covers the two Feature Map rows of this release plus the regression rows that need clicks in the app (not tiers 1 to 3 or Linux), and writes one row each into `verify.md` in the given release folder with pass, fail or not run and evidence.
4. The report ends with the "Needs a person" lists: the Stop and Start service buttons of the plain Local build as agent-doable on the real app, and a person-only list (a real Claude sign-in and real sessions, Windows and Linux, finding machines on the LAN, the upgrade test from the previous version with real accounts), and what is not covered; it never claims full coverage.
5. A CHANGED line from `pb-walk-safety.sh check` is a failure: it stops and tells the user at once, with the line.
