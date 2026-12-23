# App walk: rules, traps and limits

Read by `pb-app-walk`. The per-area table, the setup script and the stand-ins are in the notes repo (`<notes>/automation/app-walk/`).

## Safety rules

These rules are for the stand-in walk (`full`, `release` and `user-view`). `real` mode is the one exception: it uses the real app, the real service and real accounts, under its own rules in real.md.

These kept the real apps safe on the first walk. Keep them as they are.

1. **Never open the packaged app with the real home folder.** Opening it with the real home folder once replaced the installed Pod Bay-local: it relinks `~/.local/bin/podbay-local` and restarts the real service. It was undone, but only because it was noticed. Start every window with the throw-away machine's home (the notes README's `win`).
2. **Do not press Stop service, Start service or Start automatically** in a copy built as plain `local`: the login service name is shared by the whole Mac account.
3. **Do not use a build's own default port** (7881, or the port the build was made with): on that port the app installs a login service.
4. **Compare `shasum ~/.local/bin/podbay-local` and the PID on port 7881 before and after.** `pb-walk-safety.sh snapshot` and `check` do this.
5. **Copying replaces the clipboard:** save it first and put it back. `pb-walk-safety.sh` saves it at `snapshot` and puts it back with `restore-clipboard`, which then deletes the saved copy. It keeps text only: a picture or a file on the clipboard is lost, so ask the user to keep it elsewhere first.

## Starting the walk session

The orchestrator does this itself. The user only approves the prompts: Automation for iTerm or Terminal, Screen Recording, Accessibility, and computer use. Never answer a permission prompt in that window for the user. Do not copy the window's text into the repo, the report or an MR.

iTerm and Terminal both work; both were tried on a real window. Use whichever is installed, and the same app for every call.

Each call runs one script below as `osascript - <args> <<'OSA'`, then the script, then `OSA`. The path and the text go in as arguments (`argv`), so they need no quoting of their own. Example, step 1 in iTerm:

```sh
osascript - "<checkout>" <<'OSA'
on run argv
  tell application "iTerm"
    set w to (create window with default profile)
    tell current session of w to write text "cd " & quoted form of (item 1 of argv) & " && claude"
    return id of w
  end tell
end run
OSA
```

1. **Open** a window, start Claude Code in the checkout (`<checkout>`, an absolute path), and keep the window id the call prints. Every later call names that window by its id, never the current or front one: the user may click into another window. If the app was not running, it may also open its own window; leave that one alone. The iTerm script is the example above. Terminal, args `<checkout>`:

   ```applescript
   on run argv
     tell application "Terminal"
       set t to do script "cd " & quoted form of (item 1 of argv) & " && claude"
       delay 1
       repeat with w in windows
         if tabs of w contains t then return id of w
       end repeat
     end tell
   end run
   ```

2. **Wait for the Claude prompt.** Read the window's text (args `<id>`) every 5 seconds, for up to 60 seconds. If Claude's input prompt does not show by then, or a trust or permission question shows, tell the user and wait; never type an answer.

   ```applescript
   on run argv
     tell application "iTerm" to get contents of current session of window id ((item 1 of argv) as integer)
   end run
   ```

   Terminal: `tell application "Terminal" to get contents of selected tab of window id ((item 1 of argv) as integer)` in the same frame.

3. **Type the walk command** (args `<id> "<command>"`; `<release folder>` is the absolute path of `.podbay/release/<x.y.z>/` in the checkout where `pb-release` runs), `/podbay:pb-app-walk full`, `/podbay:pb-app-walk release <x.y.z> <release folder>` or `/podbay:pb-app-walk user-view <x.y.z> <release folder>`. Type it only at Claude's input prompt, never at a shell prompt.

   ```applescript
   on run argv
     tell application "iTerm" to tell current session of window id ((item 1 of argv) as integer) to write text (item 2 of argv)
   end run
   ```

   Terminal: `tell application "Terminal" to do script (item 2 of argv) in selected tab of window id ((item 1 of argv) as integer)` in the same frame.

   In iTerm a long `write text` lands as "[Pasted text]" and is not submitted: always send one more `write text ""` (the same call with an empty text) to press Enter. Then read the window again, as in step 2. If the command still sits on the input line and nothing else shows, press Return once more: the same call with an empty text (`""`). Send that Return, and any later `/exit`, only when no question or list of choices shows (Yes/No, a numbered list): on a question, Return gives the default answer. Go on only when the walk has started: the window shows "esc to interrupt".
4. **Watch** by reading the window, as in step 2, and report from the files the walk writes. If the window shows a prompt, or shows no change for 10 minutes, tell the user and wait; never type an answer. When the walk ends, type `/exit` (step 3, with no question on screen) and close that window only, by its id (args `<id>`):

   ```applescript
   on run argv
     tell application "iTerm" to close window id ((item 1 of argv) as integer)
   end run
   ```

   Terminal: `tell application "Terminal" to close window id ((item 1 of argv) as integer)` in the same frame.

## Traps

- Screenshots can come back smaller than the screen (about half, less on a wide screen): measure the scale (screen width / picture width) once and use it, and zoom for small text.
- Escape may not close a menu until the next input. Click an empty spot, look, then click the next thing. A batched click once opened a delete dialog.
- Lists move when a row appears: a second click hit Cancel. Take a screenshot between clicks that change the page.
- Text fields keep their old value: select all before typing.
- The window can lag behind the CLI by about a minute: press Refresh before calling something a bug.
- When something looks broken, check the stand-in first. On the first walk it was the stand-in three times.
- Both windows open in the same spot, and a drag onto the desktop is refused. Place them with System Events from the walking session's terminal (args: process name, x, y, width, height):

  ```applescript
  on run argv
    tell application "System Events" to tell process (item 1 of argv)
      set position of window 1 to {(item 2 of argv) as integer, (item 3 of argv) as integer}
      set size of window 1 to {(item 4 of argv) as integer, (item 5 of argv) as integer}
    end tell
  end run
  ```
- The terminal window can cover the walk windows, and clicks on a covered window are refused: bring the app to the front (computer use's open-app action) before clicking.
- A row with two paths is two rows: walk each path, or mark the one not walked `not run`.
- The README and a stand-in can disagree (a code format, a status line). The stand-in decides what the app sees: walk with the stand-in's form, and report the difference for the notes repo.

## Needs a person

Split every row the walk could not do into **agent-doable** and **person-only**. Run the agent-doable rows in the same walk, before clean-up, while its machines are up. A release report ends with two lists: `Agent-doable, real app` (rows that need the real built app; the real-app walk (real.md) takes them next) and the person-only list. Only the person-only list goes to the person. A `full` walk has no real-app walk after it: its `Agent-doable, real app` rows are reported as `not run: needs the real app`. In test-machine mode (test-machine.md, off by default) the agent also runs some person-only rows.

Agent-doable, with how:

- Two machines: two Local variants of the same build, each with a throw-away home and the stand-ins. Discovery is per build environment, so a variant built for another one never sees the first. One Mac cannot show discovery itself (a machine skips its own computer's addresses): join by the loopback address.
- Join, leave, remove and password change: the CLI with `--password-stdin` and a generated throw-away password, on a throw-away network only. Computer use cannot type into password fields. A typed CLI prompt can be answered in the walk's own tmux pane.
- What computer use cannot send or confirm (a field rule in a password box, keyboard focus, Shift+click): a headless UI test in the checkout that covers it. The row then says `UI test <name>, not the real window`; with no such test it is person-only.
- On the real built app: account switch (sign out and remove only on a spare account the person added for the walk), and the service rows of the plain `local` build (real.md). In the stand-in walk: usage and limit states from a made-up usage file in the throw-away home, long waits, clone and sign-in errors against a fake local Git host, the service of the walk's own variant (never the plain `local` one, rule 2). A Remote Control state only when the notes' stand-ins fake it; the row then says `faked by the stand-in`.

Person-only:

- Real Remote Control, when the notes' stand-ins do not fake the state.
- A real Claude sign-in and real sessions, or any other real sign-in (`gh`, `glab`, keychain, ssh), and whatever needs one, such as opening the signed-in Claude app.
- Real Tailscale.
- Two physical machines: finding machines on the LAN, its wrong-password notices, a firewall change.
- Another operating system (Windows and Linux) and a phone.
- The upgrade test from the previous version with real accounts.

On the test machine (`test-machine:` in `.podbay/release.md`) the agent also runs these: an upgrade row from the older Local variant, in a throw-away home with the stand-ins and no real accounts; Tailscale and Claude sign-in rows under test-machine.md. What still stays with the person there: a row that needs a second physical machine, a firewall change, the upgrade test with real accounts, another platform, a missing sign-in, a Tailscale or Claude row with the mode off, and real Remote Control.

Never read or copy real credentials to move a row to the agent side.

## Not covered

What the walk cannot show, besides the list above:

- How real Claude Code behaves: the stand-in answers with fixed text and fixed delays. A message between accounts that is held at the receiver may be held because of the stand-in, not the app.
- The real update server and release key, and **Restart to update** (it could reopen the copy with the real home folder; do not press it).
- Real GitHub and real networks: `gh` is a stand-in, and the machines meet over this Mac's own address.
- More than two machines, and machines on different Macs.
- Rows the notes README marks as not covered or still being tested.
- Any row the walk marked not run.
- Real Remote Control: a stand-in can at most fake its states.
- What `pb-walk-safety.sh path-check` cannot see: path-check sees only the PATH it is given, not the PATH of the app's login service or a tool the app calls by its absolute path; a stand-in folder first on PATH is the real guard.
- The usage limits and a full account: the `claude` stand-in has no status line, so a limits reading needs a hand-made usage file.
- Pictures of a machine that reached a real service hold real names and addresses: keep them local, never commit an unmasked picture, and mask before any upload.
