# Real-app walk (`real` mode)

After the stand-in `release` walk, its agent-doable rows that need the real built app are tested with computer use on the real built app: the plain Local build of the release head, which replaces the person's own Pod Bay-local for the walk, on an idle test machine, with real account actions. Only the person-only list (walk.md, Needs a person) stays with people. `real` mode is the one exception to the stand-in walk's rules (walk.md, Safety rules): it uses the real app, the real service and real accounts, under the rules below.

## Hard rules

These hold at every step. A step that would break one stops the walk (When the walk stops, below).

1. **No secrets.** Never type a password, a 2FA code or a token. A row that needs a real sign-in goes to the person-only list (walk.md, Needs a person). When a step that is not itself a sign-in row still asks for a password or a code, the person types it, and the walk waits: write one line in the walk's own window and send the orchestrator "type the code in the app window, then tell me done". Do not act while the person types, and take no screenshot or picture while the person types. With no "done" within 15 minutes, the walk stops. Never copy, read out, picture or report a secret the app shows (a token, a sign-in code, a sign-in link with a code); take no screenshot while one shows.
2. **No credentials.** Never read, copy or store Claude credentials, or any file or keychain item that holds a token. pb-guard blocks the commands that name them.
3. **Its own session.** The walk runs in a separate worker session, never the orchestrator. The orchestrator starts it in a plain terminal window, as pb-app-walk step 1 says. Before it starts, the worker checks in `podbay-dev ls` that its own session is not the orchestrator (a different session name and window).
4. **An idle machine.** `podbay-dev ls` shows only the orchestrator and this worker. Any other session, even an idle one, means the machine is busy: ask the person, and do not start. The app's account actions can change the machine's default Claude login folder, which the orchestrator also uses: the walk never switches the account of the default Claude login folder while any session other than the orchestrator uses it. The orchestrator uses that folder too, so the login check (rule 5) is the only guard for it: no reply or a sign-in error stops the walk at once.
5. **The login check.** After each account action (sign in, add, switch, sign out), send the orchestrator a SendMessage that asks for a one-line reply. A reply within 2 minutes means its login still works. No reply, or a reply that says its session shows a sign-in error, stops the walk at once. The walk also stops at once when its own session shows a sign-in error. Nobody starts the `claude` CLI for this check, and the walk never signs in or out of Claude itself.
6. **The starting account.** Before the first account action, note the starting account: the name the app shows, not a file. When the account rows are done, switch back to the starting account, read the name, and record it, before the service rows. Check the name again at the end. A different name is a fail that goes to the person.
7. **The service as it was.** The state before the release head was installed is the one the walk restores and checks (Before, step 4; After, step 11). That includes the program's form: when the app installs its program in `~/.local/bin`, it makes a link to the program in its bundle, while `pb-release` step 3b makes a byte-identical copy (and the first window start may put the link back). The walk puts back the same form the person had, a link to the same target or a file with the same hash; `check` compares the form and the target or hash, and a copy in place of a link is a change. Not installed is a state too: when the plain Local build or its service is not installed at all, the snapshot records them as missing, the walk installs them for the run, and at the end it uninstalls it and removes what it added, so `check` finds them missing again.
8. **Accounts as they were.** Before the first account row, record the account list the app shows (names only). An account the walk adds is removed at the end with the app's own Remove. A row that signs out or removes an account uses only one the walk added itself, or the spare account: one the person added for this walk and named in the walk session; never one of the person's other accounts. At the end the app's list must match the starting list, without the spare account when a row removed it; a difference is a fail that goes to the person. The extra accounts' folders are never read, copied or listed by path.
9. **Pictures.** Real account names and emails show on screen. Mask them before anything leaves the machine, keep the pictures in `<release folder>/app-walk/real/`, and never commit an unmasked picture.

## Before

1. Tell the person that the test machine is busy for about 1 to 2 hours (`pb-release` step 1 already asked them to keep it free).
2. Check rules 3 and 4. If either fails, ask the person and do not start.
3. Ask the person: "the real-app walk replaces the installed Pod Bay-local with the release head, and puts it back after: yes?" Say that the app's data and settings are backed up and put back too. Wait for a yes; without one, do not start.
4. Use the snapshot from `pb-release` step 3b: `<release folder>/real.safety`, taken before that step installed the release head, so it records the person's own build. It records whether the service is installed (the plist), running (the PID on its port) and which program (path and hash), with one clipboard copy. Without that file, the person's own build is no longer known: stop and ask the person.
5. Use the backup from `pb-release` step 3b of the person's own build. Also back up the app's data and settings folders (the paths from the notes README) before the release head first runs on them, if step 3b did not; a newer build may change them. The backup never includes a `.claude` folder or a file that holds credentials or tokens: the README's paths must not name the Claude login folder, and the walk leaves out any such file it finds by name, without reading it. If step 3b did not install the release head, back up and install it as step 3b and the notes README say.
6. Note the starting account (rule 6) and the account list (rule 8).

## Walk

7. Take the stand-in walk's `Agent-doable, real app` rows from `verify.md`. Run the account rows that need no real sign-in (switch) first. Sign-in and add rows go to the person-only list. So do sign out and remove, unless the person added a spare account for this walk: never sign out or remove an account of the person, because only a real sign-in brings it back. Then switch back to the starting account and check its name (rule 6). Run the service rows last (stop, start, restart, remove or reinstall the service).
8. After each account action, run the login check (rule 5).
9. Record each row as pb-app-walk step 7 says, with `real app walk` in its evidence.

## After

10. Check the starting account again (rule 6), remove the accounts the walk added, and check that the app's account list matches the starting list, without the spare account when a row removed it (rule 8).
11. Put back the person's own build from the step 5 backup, then the app's data and settings, then restore the service to the state of step 4 with the app's own commands, as the notes README says, in the same form (rule 7). After the service is uninstalled and installed again, the status line setting is expected to come back when the service runs: check it with the app's own status, never by reading files under the home `.claude` folder. Then run `bash ${CLAUDE_PLUGIN_ROOT}/scripts/pb-walk-safety.sh check <release folder>/real.safety --restarted-ok`: the program and the plist must be as before, the service must run again if it ran before (a new PID is fine), and must not run if it did not. A `CHANGED` or `not running` line is a failure of the walk: stop and tell the person at once, with the line.
12. `pb-walk-safety.sh restore-clipboard <release folder>/real.safety`, then delete `real.safety` and the backups.
13. Report into `verify.md` under `## Manual tier (pb-app-walk)`. A row that passed here leaves Needs a person. End with the rows that stay with people and every row marked not run.

## When the walk stops

A stop (rules 1 to 8, a `CHANGED` line, or the person's word) ends the rows at once. Then:

- Make no account switch while a Claude login shows an error, the orchestrator's or the worker's own. Remove the accounts the walk added only when no login shows an error.
- Restore what can safely be restored, in step 11's order: the person's own build, the app's data and settings, the service. Run `check --restarted-ok` and `restore-clipboard`.
- Keep `real.safety` and the backups. Give the person the exact list of what is still changed: the account the app shows, the accounts the walk added, the build that runs and its form, the service's state, and anything step 11 could not restore.
