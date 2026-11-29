---
name: pb-project-setup
description: Set up one Pod Bay project on this Mac from the team's manifest (podbay-project.json in the notes repo) - tools, checkouts, parallel workspaces, role map lines, kit settings, plugins. Use on a new machine, after a reset, or for a new project. Safe to run again. Run as /podbay:pb-project-setup.
argument-hint: <manifest path | gh:owner/notes-repo | glab:group/notes-repo> [--check]
disable-model-invocation: true
---
Details and manifest schema: `${CLAUDE_PLUGIN_ROOT}/reference/project-manifest.md`. Never log in for the user, never edit `~/.claude/settings.json`, never install a plugin, never touch a checkout with uncommitted work.

1. **Manifest.** A file path: use it. `gh:<owner/repo>` or `glab:<group/repo>`: the notes repo. If it is not checked out (look in `podbay-dev checkouts`), ask once, then `podbay-dev clone <gh|glab> <repo> <project>`; use its `podbay-project.json`. Project name unknown: ask.
2. **Check.** Run `python3 ${CLAUDE_PLUGIN_ROOT}/scripts/pb-project-setup.py <manifest> --check` and show the table. `--check` in the argument: stop here.
3. **Apply.** Ask once. On yes, run the same command without `--check`.
4. **Needs you.** For each "needs you" line give the exact command. Sign-ins go to the user as `! <cmd>` (for example `! gh auth login`). After they are done, run step 3 again.
5. **Role map.** Show the diff the script printed. Ask before committing it in the notes repo. Never push.
6. **Sessions.** Ask, then run the start lines the script listed, each exactly as printed and in order (`podbay-dev start ...`, then `podbay-dev describe <session id> '<text>'` for a session with `describe`). The script already quoted them: never re-quote or rebuild a line. Replace only `<session id>` with the id `start` prints. On-demand roles get no session now. Then suggest `/podbay:pb-kickoff --dry-run` from the orchestrator.
