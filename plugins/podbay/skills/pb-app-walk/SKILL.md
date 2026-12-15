---
name: pb-app-walk
description: Walk the real Pod Bay app with computer use on two throw-away machines on one Mac (a pb-run Local build, made-up homes and repositories, stand-ins for claude and gh), area by area. `full` walks the whole app and writes a Feature Map app-walk report; `release` walks the Feature Map rows of the MRs merged since the last release tag plus the regression set, into the release verify report. Ends with a "needs a person" list. Run as /podbay:pb-app-walk.
argument-hint: full | release <x.y.z>
---
Builds on `pb-run`: the app is a Local build of this checkout, and the walk adds two throw-away machines, stand-ins and a walk per area. Read `${CLAUDE_PLUGIN_ROOT}/skills/pb-app-walk/references/walk.md` first; its safety rules apply to every step.

The setup script and the stand-ins live in the team's notes repo, at `<notes>/automation/app-walk/` (`README.md`, `setup.sh`, `stand-ins/`; find `<notes>` as `pb-run` finds `<kit>`: `podbay-dev checkouts`, or the `variants:` line in `.podbay/run.md`). They stay there because they hold product specifics (ports, flag and environment names, file formats of the real tools), as `pb-run`'s build script does. Read that `README.md` once: its "What to run" table is the per-area walk, and its notes may be newer than this skill. If the folder is not found, say so and stop.

## Before

1. **Where it runs.** The walk runs only on the throw-away machines, under the safety rules (walk.md) first. Computer use needs Screen Recording and Accessibility for the program that runs the walking session; inside tmux that is the app that started tmux, and the request fails. So the orchestrator starts the walk in a plain iTerm or Terminal window: it opens the window with osascript, runs `claude` in this checkout there, and types the walk command (walk.md, Starting the walk session). The user only approves the macOS and computer-use permission prompts.
2. **Mode.** `full`: every Feature Map row and every area of the README's table. `release <x.y.z>`: only the rows in `.podbay/release/<x.y.z>/feature-map.md` (the Feature Map rows of the MRs merged since the last release tag, from `pb-release` step 3a), plus the regression rows that need clicks in the app (sessions, the queue, accounts, Machines, workspace; `${CLAUDE_PLUGIN_ROOT}/reference/release-checklist.md`, "Release verify checklist"). Tiers 1 to 3, the themes check and Linux stay with `pb-release`. Without that file, stop: `pb-release` step 3a comes first.
3. **Safety snapshot**, before anything starts: `bash ${CLAUDE_PLUGIN_ROOT}/scripts/pb-walk-safety.sh snapshot <work>.safety <real installed binary> <real port>` (the installed Local build and its port: walk.md, Safety rules). It also saves the clipboard.
4. **App bundle.** Build this checkout as `pb-run` does, then package it as the notes README says: computer use cannot see a window of a bare program.
5. **Machines.** `<notes>/automation/app-walk/setup.sh <new work folder> <program> <port> <port>` with two free ports that are not a real Pod Bay's port; then start the two services and windows as the README says. Place the windows side by side. Then run `pb-walk-safety.sh check <work>.safety` at once: opening a window is when the real app was replaced before.

## Walk

6. Go area by area through the README's table, in order, and run `pb-walk-safety.sh check <work>.safety` after each area (and each Update row); a `CHANGED` line stops the walk (step 9). For each row set the start state with the machines' CLI, then look and press in the app. Take a screenshot between clicks that change the page (walk.md, Traps). When something looks broken, check the stand-in first, then press Refresh, then call it a bug.
   - **Update rows** (updating another machine), in `full` mode only, need a second build that the app will take: make a throw-away signing key for this walk, build the old and a newer version with it, and serve them from a local update server on a free port, as the notes README's "Update test" says: never the team's signing key or the real update server, and never press **Restart to update** (walk.md, Not covered). Delete the key, the clone and the builds when done.
   - In `release` mode the Update to row stays `not run: Local build`, as `pb-release` step 3b says; `pb-release` step 9 checks it on the installed build, and the upgrade test with real accounts stays in Needs a person.
7. Record each row as you go: the row, what you did, pass / fail / not run (with the reason), and the screenshot file (under `.podbay/app-walk/<date>/`; mask private data as the contract says).

## After

8. **Clean up**: stop the two windows, services and leftover CLI calls by PID (only the PIDs you started), `kill-server` on the two private tmux sockets, unregister the `.app` (`lsregister -u`), delete the work folder. Delete `<work>.safety` after step 9, and `<work>.safety.clip` too if the walk stopped before `restore-clipboard`.
9. **Safety check**: `bash ${CLAUDE_PLUGIN_ROOT}/scripts/pb-walk-safety.sh check <work>.safety`, then `pb-walk-safety.sh restore-clipboard <work>.safety`. A `CHANGED` line is a failure of the walk: stop and tell the user at once, with the line.
10. **Report.**
    - `full`: `.podbay/app-walk/<date>-app-walk.md`: TL;DR (rows seen in the app, from the CLI, from code only; suspected bugs), the app version and commit, the machine, how the walk ran (two throw-away machines with stand-ins, so it shows how Pod Bay behaves, not real Claude), then one row per feature: area, feature, where, what the user can do, CLI, platform, flag and default, picture, seen (`app`, `cli`, `code`). Then suspected bugs, each with steps and evidence.
    - `release`: one row per Feature Map row and per regression row into `.podbay/release/<x.y.z>/verify.md`, with pass / fail / not run and evidence; a row walked here says `app walk`. When a row is already there from `pb-release`, add the app-walk result beside it; a fail wins over an earlier pass, and the row is a fail. The walk writes no CHANGELOG or release-notes text: those come from the `changelog.d/` fragments in `pb-release` step 4.
    - Both end with **Needs a person** (walk.md) and **Not covered** (walk.md), plus every row marked not run. Never write that the walk covers everything or "all features".
