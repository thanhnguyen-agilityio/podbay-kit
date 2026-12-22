# User-view walk (`user-view <version>` mode)

Layer 1 of the user-view test: an agent plays a new user and tries goal tasks on a throw-away build of the release head. Its "hard" verdicts are findings; its "easy" verdicts are only a hint. The safety rules of walk.md apply to every step.

## Before

1. Read `<notes>/reports/user-view/layer1-tasks.md` (`<notes>` as in the skill): the tasks, how to run them, the result template and the verdict rules. It decides where it differs from this file.
2. Read the newest earlier `layer1` report there, and add every task and row it left for a person to this run.
3. Build the release head as in pb-app-walk step 4, with two machines as in step 5.

## Walk

4. Play a new user who may use only the app and the user guide: no code, no Feature Map, no web search. Read neither the earlier findings nor the setup notes while playing. One task at a time, from a fresh window.
5. Give each task a verdict, green, amber or red, and ease 1-5, with the template's other fields.
6. Run every row. How:
   - A limit: a made-up usage file in the scratch `HOME`. A failed pull or clone: a fake local Git host or a stand-in.
   - Password steps: the CLI with `--password-stdin` and a generated throw-away password.
   - A second machine: a variant of the same build environment. A row that needs a second physical machine: ask the coding machine's orchestrator for a same-env variant, drive it, and ask it to remove the variant after.
   - A row that needs an older build: build the older Local variant.
   - Tailscale rows: the signed-in Tailscale, under test-machine.md. Claude account rows: test-machine.md. Its turn-on rules hold here too: a row with the mode off is reported as `not run: test-machine mode off`.
   - The person signs in to Claude and to Tailscale once, before the run, on the test machine. A missing sign-in is one line on the person list.
7. The person list holds only rows that need a platform the machines do not have (Linux, Windows or a phone), one line each, and a missing sign-in. Any other row without a result is `not run: <reason>`.

## Report

8. Write `<notes>/reports/user-view/<version>-layer1-<date>.md` in the earlier report's form. Record the real model that ran (its exact id) and the build (commit, version, variant), and which rows used a stand-in or a made-up file. Mask private data. Commit it as the notes repo's rules say.
9. Ask the artifacts session to append the run to the `runs` collection of the User-view loop page. Never edit the page yourself. With no reply, say so at the end of the report.
10. Clean up as in pb-app-walk steps 8 and 9.
