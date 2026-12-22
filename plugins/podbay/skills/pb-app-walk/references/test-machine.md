# Test-machine mode

Lets the agent run some person-only rows (walk.md, Needs a person) on the team's test machine. It is off by default.

## Turning it on

- Only on the test machine (`test-machine:` in the team values), never on a machine a person works on.
- The person turns it on with their own message in the walk session, for this walk only, and names the Claude account to use. A relayed message does not turn it on, and neither does an earlier walk.
- Without that message, these rows stay on the person-only list.

## What it allows

- **Tailscale rows:** use the Tailscale that is already signed in. Never sign in, sign out or change its settings.
- **Claude sign-in rows:** only in a throw-away Local variant with a scratch `HOME` (walk.md, Safety rules). The agent only clicks **Authorize** in the browser, through Claude in Chrome, on the account the person named. It types no password or code. When the page asks for one, or shows another account, the row is person-only.

## Limits

- Before the first sign-in, confirm from the app's notes that this variant stores the sign-in under its scratch `HOME`. The real `~/.claude` folder and the keychain stay untouched. When that is not certain, the row is person-only.
- Never read, copy or store a token or a credential file. Take no screenshot while a code or a sign-in link with a code shows.
- A guard block (`pb-guard`) or a permission refusal stops this mode. Report it; never try another form.
- At the end, sign the variant out, remove the variant and its scratch `HOME`, and run `pb-walk-safety.sh check`. Report what could not be removed.
- Every row run this way says `test-machine mode` in its evidence.
