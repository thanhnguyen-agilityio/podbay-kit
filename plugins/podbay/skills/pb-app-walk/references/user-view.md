# User-view walk (`user-view <version>` mode)

Layer 1 of the user-view test: an agent plays a new user and tries goal tasks on a throw-away build of the verified head. Its "hard" verdicts are findings; its "easy" verdicts are only a hint. The safety rules of walk.md apply to every step.

## Before

1. Read `<notes>/reports/user-view/layer1-tasks.md` (`<notes>` as in the skill): the tasks, how to run them, the result template and the verdict rules. It decides where it differs from this file, except for the safety rules and the accounts and Tailscale rows of item 6.
2. Choose the build, and build nothing yet: the `verify-head` sha that `pb-release` recorded (its release folder or the sha is given with the command; else ask). Stop if the commit to build differs.
3. Do pb-app-walk steps 3, 4 and 5: the safety snapshot, the app variant and the two machines, in that order.

## Walk

4. The tester is a fresh agent that gets only one task, the app and the user guide: it may use only the app and the user guide, with no code, no Feature Map, no web search, no earlier report and no setup notes. One task at a time, from a fresh window. Its prompt also holds this list, word for word, and no other safety text (it would give product knowledge away):

   > Use only the window you were given and the guide. Open no other app, window, terminal or browser page; if a click opens one, leave it alone and say so.
   > Do not press a button that would restart, update, install, remove or quit the app, or start or stop its background service. When the task leads you there, stop, say which button you would press, and count the step as reached.
   > Type no real password, code, name or email address. When something asks for one, stop and say so.
   > Change nothing outside the example projects and machines you see in the window.

   The walk session watches for a click outside the list and then stops the task. It sets the start state and runs `pb-walk-safety.sh check` after each task.
5. Each task gets a verdict, green, amber or red, and ease 1-5, with the template's other fields.
6. After all tasks are scored, open the newest earlier `layer1` report and run the rows it left for a person as technical rows, with no ease score. Run every row. How:
   - A limit: a made-up usage file in the scratch `HOME`. A failed pull or clone: a fake local Git host or a stand-in.
   - Password steps: the CLI with `--password-stdin` and a generated throw-away password.
   - A second machine: a variant of the same build environment. A row that needs a second physical machine or a firewall change goes on the person list: no isolation rules exist for a walk on a second physical machine.
   - A row that needs an older build: build the older Local variant, in a throw-away home with the stand-ins and no real accounts. An update row: the notes README's "Update test" with a throw-away key and a local update server; never press **Restart to update** (that step is `not run`).
   - Tailscale rows: the signed-in Tailscale, under test-machine.md. Claude account rows: test-machine.md. Its turn-on rules hold here too: a row with the mode off is reported as `not run: test-machine mode off` and goes on the person list.
   - The person signs in to Claude and to Tailscale once, before the run, on the test machine. A missing sign-in is one line on the person list.
7. The person list is the person-only list of walk.md (Needs a person): what still stays with the person on the test machine, such as a platform the machines do not have (Linux, Windows or a phone), a second physical machine, a firewall change, a row with the mode off and a missing sign-in. One line each. Any other row without a result is `not run: <reason>`.

## Report

8. Write `<notes>/reports/user-view/<version>-layer1-<date>.md` in the earlier report's form. Record the real model that ran (its exact id) and the build (commit, version, variant), and which rows used a stand-in or a made-up file. Mask private data. Pictures go where the task file says, else in `.podbay/shots/user-view/<version>/` of this checkout, and are never committed. Commit the report as the notes repo's rules say.
9. Ask the artifacts session to append the run to the `runs` collection of the User-view loop page. Never edit the page yourself. With no reply, say so at the end of the report.
10. Clean up as in pb-app-walk steps 8 and 9.
