---
name: pb-run
description: Build and run a Local (test) build of the Pod Bay app from the current podbay checkout, side by side with Pod Bay-dev and other Local builds, each with its own service, port, settings and window title Pod Bay-local-<branch>. Use when a session needs to run, test, or screenshot Pod Bay from its branch, or when the user asks which Local build runs where or to stop one. Run as /podbay:pb-run.
argument-hint: [run | status | stop <suffix>]
---
Pod Bay-dev is the daily app: never stop, rebuild or reconfigure it. Every Local build here is a "variant" made by `automation/local-variants/pb-local-build.sh` in the team's notes repo (`<kit>` below; find it with `podbay-dev checkouts`, or the `variants:` line in `.podbay/run.md`). The build script and its patch stay in that private repo: they hold Pod Bay source lines, so they never go into this kit. If neither is found, say so and stop. Read `<kit>/automation/local-variants/README.md` once.

## Why variants

A plain Local build shares one service (`com.podbay-local.service`), settings folder and port 7881 with every other Local build: the last window opened restarts the service with its own binary, so windows and branches get mixed up. A variant `local-<suffix>` has its own service, settings (`~/.config/podbay-local-<suffix>`), port, discovery name, machine name (`<machine>-Local<SUFFIX>`) and title. The patch is applied only during the build and reversed after, so the checkout stays clean. Never commit it.

## Sessions warning

Until the app tags each tmux session with the environment that started it, a Local build lists, renames and resumes the tmux sessions of every other Pod Bay app on the machine, Pod Bay-dev's worker sessions included. Do not start a Local build while worker sessions run on this machine: run `podbay-dev ls` first (and `--on <machine>` for the machine you build on); if a worker session is running, stop and ask the user. Remove this section when the app keeps sessions per environment.

## Run

1. Status first: `ps -axo pid,command | grep podbay | grep -v grep` and `lsof -nP -iTCP -sTCP:LISTEN | grep podbay`. Each variant's binary path shows its checkout.
2. Pick a suffix and port for this checkout. Reuse the one already used for this checkout (look for `target-local-*` in it). Otherwise take a free pair: 1-2 lowercase letters/digits, port 7882 and up, and a new suffix with no leftovers (no `~/.config/podbay-local-<suffix>` and no `~/.local/bin/podbay-local-<suffix>` from an earlier build; if there are leftovers, take another suffix or ask the user). 7880 (dev) and 7881 (plain local) are taken.
3. If a variant with this suffix is running, stop its window first: `kill <pid>` of the `target-local-<suffix>/debug/podbay` process without `--headless`.
4. The checkout must be clean (commit first). Run `<kit>/automation/local-variants/pb-local-build.sh <checkout> <suffix> <port> --run`.
5. A new variant starts signed out. Tell the user to sign in in its window, or to run `podbay-local-<suffix> login`. Never type the password yourself.
6. Report: window title `Pod Bay-local-<branch>`, branch, commit, port, machine name. Check the About box matches before screenshots.
7. **Screenshots**: take them yourself, never ask the user to. Bring the window to the front, then `bash ${CLAUDE_PLUGIN_ROOT}/scripts/pb-shot.sh <pid of the window process> <out.png>` (it runs `screencapture -l <window id>`). Open each image and check it for private data (email addresses, user names, machine or network names); blur or crop that data (contract, Screenshots), then save it under `.podbay/` or the scratchpad. Run pb-upload.sh alone, one file per command, with the literal path (no loop, chain, pipe or $ variable); mask emails, names and machine names before upload. The picture sits in this checkout's `.podbay/` with a plain name (letters, digits, `.`, `_`, `-`); copy any other picture into `.podbay/shots/` first. No quotes, `cd`, comment or redirect; when pb-guard blocks the command, run the command its message gives. If it fails with "could not create image from window" (or "from display"), the tmux server this session runs under has no Screen Recording grant (contract, Screen Recording caveat): report the exact command pb-shot.sh prints for the user to run, and try no workarounds.

## Limits (tell the user when they matter)

- Not isolated. A variant still lists the machine's checkouts and all tmux sessions on the machine. While testing, only press Pull, Stop or Delete on checkouts and sessions created in the variant's own sandbox folder (`podbay-sandbox/local-<suffix>` under the home folder).
- Each variant is its own network. Machines meet only if they run the same suffix and port with the same password.
- The Dock shows `podbay`, not the title (no `.app` bundle). Use the window title or the About box.
- Variants do not self-update. The patch may stop applying after upstream changes `build.rs` or `src/environment.rs`. Then regenerate it.

## Stop

Stop every variant you started when your task ends (or the user asks); never leave one installed overnight.

1. `kill` the window process of `target-local-<suffix>` (the one without `--headless`).
2. `~/.local/bin/podbay-local-<suffix> service uninstall`. This removes the login agent. `launchctl bootout` alone is not enough: the plist stays in `~/Library/LaunchAgents` and the service starts again at the next login (variant r came back after a reboot on 2026-11-18).
3. Check: `launchctl list | grep podbay-local-<suffix>` prints nothing, and `~/Library/LaunchAgents/com.podbay-local-<suffix>.service.plist` is gone. Report both.

Ask the user before deleting `~/.config/podbay-local-<suffix>` or `~/.local/bin/podbay-local-<suffix>`. Never build or run a plain Local build (no suffix, `com.podbay-local.service`) here, except `pb-release` step 3b, which installs the release head as the plain Local build with the user's yes; if one is installed outside that step, tell the user.

Windows titled plain "Pod Bay" with `target/debug/podbay --peer-port <n>` come from `cargo test` mesh tests, not from a variant; they close when the tests end.
