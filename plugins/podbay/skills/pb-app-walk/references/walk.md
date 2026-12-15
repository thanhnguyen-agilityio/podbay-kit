# App walk: rules, traps and limits

Read by `pb-app-walk`. The per-area table, the setup script and the stand-ins are in the notes repo (`<notes>/automation/app-walk/`).

## Safety rules

These kept the real apps safe on the first walk. Keep them as they are.

1. **Never open the packaged app with the real home folder.** Opening it with the real home folder once replaced the installed Pod Bay-local: it relinks `~/.local/bin/podbay-local` and restarts the real service. It was undone, but only because it was noticed. Start every window with the throw-away machine's home (the notes README's `win`).
2. **Do not press Stop service, Start service or Start automatically** in a copy built as plain `local`: the login service name is shared by the whole Mac account.
3. **Do not use a build's own default port** (7881, or the port the build was made with): on that port the app installs a login service.
4. **Compare `shasum ~/.local/bin/podbay-local` and the PID on port 7881 before and after.** `pb-walk-safety.sh snapshot` and `check` do this.
5. **Copying replaces the clipboard:** save it first and put it back. `pb-walk-safety.sh` saves it at `snapshot` and puts it back with `restore-clipboard`, which then deletes the saved copy. It keeps text only: a picture or a file on the clipboard is lost, so ask the user to keep it elsewhere first.

## Starting the walk session

The orchestrator does this itself. The user only approves the prompts: Automation for iTerm or Terminal, Screen Recording, Accessibility, and computer use. Never answer a permission prompt in that window for the user. Each call is `osascript - <args> <<'OSA'` with the script below as the heredoc, so the path and the text go in as arguments and need no quoting of their own. Use iTerm's scripts or Terminal's, not both.

1. **Open** a window, start Claude Code in the checkout (`<checkout>`, an absolute path), and keep the window id the call prints. Every later call names that window, never the current or front one: the user may click into another window, or the app may already have one open.
   - iTerm, args `<checkout>`:
     `on run argv` / `tell application "iTerm"` / `set w to (create window with default profile)` / `tell current session of w to write text "cd " & quoted form of (item 1 of argv) & " && claude"` / `return id of w` / `end tell` / `end run`
   - Terminal, args `<checkout>`:
     `on run argv` / `tell application "Terminal"` / `set t to do script "cd " & quoted form of (item 1 of argv) & " && claude"` / `delay 1` / `return id of (first window whose selected tab is t)` / `end tell` / `end run`
2. **Wait for the Claude prompt** by reading the window's text (args `<id>`). If a trust or permission question shows, tell the user and wait; never type an answer.
   - iTerm: `on run argv` / `tell application "iTerm" to get contents of current session of window id ((item 1 of argv) as integer)` / `end run`
   - Terminal: `on run argv` / `tell application "Terminal" to get contents of selected tab of window id ((item 1 of argv) as integer)` / `end run`
3. **Type the walk command**, `/podbay:pb-app-walk full` or `/podbay:pb-app-walk release <x.y.z>` (args `<id> "<command>"`).
   - iTerm: `on run argv` / `tell application "iTerm" to tell current session of window id ((item 1 of argv) as integer) to write text (item 2 of argv)` / `end run`
   - Terminal: `on run argv` / `tell application "Terminal" to do script (item 2 of argv) in selected tab of window id ((item 1 of argv) as integer)` / `end run`
   Then read the window again (step 2). If the command still sits on the input line, or a suggestion menu shows, press Return once more: the same call with an empty text (`""`). Go on only when the walk has started.
4. **Watch** by reading the window, as in step 2, and report from the files the walk writes. If the window shows a prompt, or shows no change for 10 minutes, tell the user and wait; never type an answer. When the walk ends, type `/exit` (step 3) and close that window only.

Write the lines of a script one per line in the heredoc; the ` / ` above marks a new line.

## Traps

- Screenshots come back at half size: multiply coordinates by 2.
- Escape may not close a menu until the next input. Click an empty spot, look, then click the next thing. A batched click once opened a delete dialog.
- Lists move when a row appears: a second click hit Cancel. Take a screenshot between clicks that change the page.
- Text fields keep their old value: select all before typing.
- The window can lag behind the CLI by about a minute: press Refresh before calling something a bug.
- When something looks broken, check the stand-in first. On the first walk it was the stand-in three times.
- Both windows open in the same spot. A drag must start and end on your own windows, or it is refused.

## Needs a person

Every report ends with this list, as rows a person checks:

- A real Claude sign-in and real sessions (the walk uses a stand-in; a person types the password and the code).
- Windows and Linux (the walk runs on one Mac).
- Finding machines on the LAN (discovery is off on the throw-away machines).
- The Stop service and Start service buttons (rule 2).
- The upgrade test from the previous version with real accounts.

## Not covered

What the walk cannot show, besides the list above:

- How real Claude Code behaves: the stand-in answers with fixed text and fixed delays. A message between accounts that is held at the receiver may be held because of the stand-in, not the app.
- The real update server and release key, and **Restart to update** (it could reopen the copy with the real home folder; do not press it).
- Real GitHub and real networks: `gh` is a stand-in, and the machines meet over this Mac's own address.
- More than two machines, and machines on different Macs.
- Rows the notes README marks as not covered or still being tested.
- Any row the walk marked not run.
