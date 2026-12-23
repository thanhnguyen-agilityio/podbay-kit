# Test-machine mode

Lets the agent run some person-only rows (walk.md, Needs a person) on the team's test machine. It is off by default.

## Turning it on

- Only on the test machine: the `test-machine:` value in `.podbay/release.md` must equal the machine `podbay-dev setup` names. With no value, or another machine, the mode is off.
- The person turns it on with their own message in the walk session, for this walk only, and names the Claude account to use. A relayed message does not turn it on, and neither does an earlier walk.
- The orchestrator never types this message or an answer to it into the walk window. The walk asks the person before the first such row and waits up to 15 minutes; with no answer the mode stays off and the walk goes on.
- Without that message, these rows stay on the person-only list.

## What it allows

- **Tailscale rows:** use the Tailscale that is already signed in. Never sign in, sign out or change its settings.
- **Claude sign-in rows:** only in a throw-away Local variant with a scratch `HOME` (walk.md, Safety rules). The agent only clicks **Authorize** in the browser, through Claude in Chrome, on the account the person named. It types no password or code. When the page asks for one, or shows another account, the row is person-only.
- These rows use a separate variant, not the stand-in machines: the stand-in walk and its `path-check` stay as they are. This variant gets the real `claude` or `tailscale` that the row needs, and stand-ins for every other tool. Before it starts, run `pb-walk-safety.sh path-check` with this variant's stand-in folder and PATH, for every tool except the real one the row needs (of `claude gh glab tailscale`); on REFUSED the row is not run.

## Limits

- Before the first sign-in, confirm from the app's notes that this variant stores the sign-in under its scratch `HOME`, so the real `~/.claude` folder and the keychain stay untouched; when that is not certain, the row is person-only.
- `pb-walk-safety.sh check` does not cover `~/.claude` or the keychain. So run the login check (real.md, rule 5) after the sign-in and before and after the sign-out. A failed check stops the mode. The login check shows that the login works, not that it is the same one: the storage check before the sign-in is the protection.
- Never read, copy or store a token or a credential file. Take no screenshot while a code or a sign-in link with a code shows.
- A guard block (`pb-guard`) or a permission refusal stops this mode. Report it; never try another form.
- On every exit, sign the variant out, remove the variant and its scratch `HOME`, and run `pb-walk-safety.sh check`. Report what could not be removed.
- Every row run this way says `test-machine mode` in its evidence.
