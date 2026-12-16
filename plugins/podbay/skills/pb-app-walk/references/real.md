# Real-app walk (`real` mode)

After the stand-in `release` walk, the rows it marked **Needs a person** are tested with computer use on the real built app: the plain Local build of the release head, the person's own Pod Bay-local, on an idle test machine, with real account actions. Only Tailscale with two machines, Windows, older machines and Update stay with people.

## Hard rules

These hold at every step. A step that would break one stops the walk; the walk goes to the person.

1. **No secrets.** Never type a password, a 2FA code or a token. When a step needs a password or a code, the person types it, and the walk waits: write one line in the walk's own window and send the orchestrator "type the code in the app window, then tell me done". Take no screenshot while a password field has focus.
2. **No credentials.** Never read, copy or store Claude credentials, or any file or keychain item that holds a token. pb-guard blocks the commands that name them.
3. **Its own session.** The walk runs in a separate worker session, never the orchestrator. The orchestrator starts it in a plain terminal window, as pb-app-walk step 1 says.
4. **An idle machine.** `podbay-dev ls` shows only the orchestrator and this worker. Any other session, even an idle one, means the machine is busy: ask the person, and do not start. The walk never switches the account of the machine's default Claude login folder while another session uses it.
5. **The login check.** After each account switch, send the orchestrator a SendMessage that asks for a one-line reply. A reply within 2 minutes means its login still works. No reply, or a reply that says its session shows a sign-in error, stops the walk at once. The walk also stops at once when its own session shows a sign-in error. Nobody starts the `claude` CLI for this check, and the walk never signs in or out of Claude itself.
6. **The starting account.** Before the first account action, note the starting account: the name the app shows, not a file. At the end, switch back to the starting account, read the name again, and record it. A different name is a fail that goes to the person.
7. **The service as it was.** Record the service's state at the start, and restore it at the end (After, below).
8. **Pictures.** Real account names and emails show on screen. Mask them before anything leaves the machine, keep the pictures in `<release folder>/app-walk/real/`, and never commit an unmasked picture.

## Before

1. Tell the person, before the walk, that the test machine is busy for about 1 to 2 hours (`pb-release` step 1 already asked them to keep it free).
2. Check that the machine is idle (rule 4). If it is not, ask the person and do not start.
3. Ask the person: "the real-app walk replaces the installed Pod Bay-local with the release head, and puts it back after: yes?" Wait for a yes; without one, do not start.
4. Record the service: `bash ${CLAUDE_PLUGIN_ROOT}/scripts/pb-walk-safety.sh snapshot <work>.safety <installed program> <service port> <login service plist>` (the paths and the port from the notes README). It records whether the service is installed (the plist), running (the PID on its port) and which program (path and hash), with one clipboard copy.
5. Keep the person's own build: back it up, then build the plain Local build of the release head and install it, as `pb-release` step 3b and the notes README say.
6. Note the starting account (rule 6).

## Walk

7. Take the Needs a person rows of the stand-in walk from `verify.md`, without the ones that stay with people. Run the account rows (sign in, switch, add, sign out) before the service rows; run the service rows last (stop, start, restart, remove or reinstall the service).
8. After each account switch, run the login check (rule 5).
9. Record each row as pb-app-walk step 7 says, with `real app walk` in its evidence.

## After

10. Switch back to the starting account and check its name (rule 6).
11. Put the person's own build back (step 5's backup) and restore the service to the state of step 4 with the app's own commands, as the notes README says. Then run `bash ${CLAUDE_PLUGIN_ROOT}/scripts/pb-walk-safety.sh check <work>.safety --restarted-ok`: the program and the plist must be as before, and the service must run again (a new PID is fine). A `CHANGED` or `not running` line is a failure of the walk: stop and tell the person at once, with the line.
12. `pb-walk-safety.sh restore-clipboard <work>.safety`, then delete `<work>.safety`.
13. Report into `verify.md` under `## Manual tier (pb-app-walk)`. A row that passed here leaves Needs a person. End with the rows that stay with people and every row marked not run.
