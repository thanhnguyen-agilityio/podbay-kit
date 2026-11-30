# Project manifest

`podbay-project.json` sits at the root of the team's notes repo. It is team data: never commit one to this kit. `scripts/pb-project-setup.py` reads it; `templates/podbay-project.example.json` is a generic example.

| Key | Required | Meaning |
| --- | --- | --- |
| `project` | yes | Project name, as in `podbay-dev clone <forge> <source> <project>`. |
| `role_map` | no | Path of the role map inside the notes repo (relative, no `..`). Needs one repo with `notes: true`. Required when a session uses `ws: auto`. |
| `repos[]` | yes | `name` (checkout folder), `forge` (`gh`, `glab` or `url`), `source` (what `podbay-dev clone` takes), `branch`, optional `notes`, `kit` (true), `on`. |
| `claude.modelSettings` | no | `{"<model id>": {"autoCompactWindow": <integer >= 100000 or "auto">}}`. Model id: letters, digits, `.`, `_`, `[`, `]`, `-`. Only `autoCompactWindow` for now. |
| `plugins[]` | no | `<plugin>@<marketplace>`; missing ones are printed, never installed. |
| `sessions[]` | no | `repo`, `ws` (`src`, `auto` or `src-NN`), `role` (lowercase, digits, hyphens), optional `on`, optional `describe` (one line, at most 120 characters, no backtick: what the session is about). |
| `roles.on_demand[]` | no | Role names with no standing session. Needs `role_map`. |

`on` is a list of machine names (exact case, as `podbay-dev setup` shows). No `on` means every machine. At most one repo has `notes: true`.

## Layout and machine
Checkout path: `<checkouts>/<project>/<ws>/<repo>`. The checkouts folder is `--checkouts-dir`, else the one `podbay-dev setup` shows, else `~/myprojects`. The machine name is `--machine`, else env `PB_MACHINE`, else `podbay-dev setup`; unknown means the script stops.

## What each step does
1. Tools: `gh`, `glab` (only when a repo uses it), git `user.name` and `user.email`, `podbay-dev`. A missing sign-in prints the command.
2. Repos: missing `src/<repo>` is cloned with `podbay-dev clone`. A clean checkout not on `branch` is switched. A dirty one is never touched ("needs you").
3. Sessions: `src` is the repo checkout. `auto` reuses the `src-NN/<repo>` the role map already gives this role on this machine; else it clones the `src` checkout's origin into the lowest free `src-NN` (01, 02, ...). `src-NN` must exist.
4. Role map: only this machine's lines change. Lines ending ` @<other machine>` stay. Plain lines and `@<this machine>` lines of the roles set up here are replaced by `` - `~/<path>` = <role> @<this machine> ``. Only lines for this project's checkouts (`<checkouts>/<project>/`) on this machine change: those of the roles set up here, and those whose checkout is gone. Plain lines, lines of other machines or projects, and other text stay; a plain line on a path that gets a new `@<this machine>` line is kept (the `@` line wins on this machine) and the note says so. Nothing is committed; the diff is printed.
5. Kit env: for repos with `kit` or `notes`, `.podbay/` goes into `.git/info/exclude`; for the repo with `notes`, `.claude/settings.local.json` also gets env `PB_KIT_REPO` (real path, merged with existing JSON). The kit checkout gets no `PB_KIT_REPO`: `pb-guard.sh` never allows a push to main there. Uncommitted-work checks ignore these two files.
6. Role files: `<roles dir>/<role>.md` (the folder of `role_map`, in the notes repo) must exist for every session role and every on-demand role; a missing one is "needs you".
7. Plugins: compared with `claude plugin list`.
8. Claude settings: each listed model and key is compared with `modelSettings` in `~/.claude/settings.json`. Equal is `ok`; missing or different is "needs you" with the exact JSON to merge. The script never edits that file.
9. `PB_ROLE_MAP`: if `~/.claude/settings.json` env does not point at the role map, the line to add is printed.

An existing `src/<repo>` whose `origin` does not name the manifest `source` (owner/repo, ssh and https forms count as equal) is "needs you" and its branch is not switched. A role map that cannot be read makes `auto` sessions "needs you" (nothing is cloned). A role line of this project and machine for a role that the manifest names is replaced even when its repo is not in this machine's slice. Repo `name` must equal the folder `podbay-dev clone` creates in `src/` (the last part of `source`, without `.git`); otherwise the repo step says "needs you" and names the real folder. Machine names follow the role map rule (letters, digits, `.`, `_`, `-`); a checkouts folder with a backtick or newline is refused. `source` and `branch` have no whitespace or control character; `describe` has no control character (U+0000-U+001F, U+007F, U+0085, U+2028, U+2029) and does not start with `-`; each `role` is used by one session only (use `on` to share it over machines). A checkout in detached HEAD, or whose `origin` does not match, is never switched, cloned from, or written to (kit env, role map). Files are written through a temp file and renamed. Git runs with `GIT_TERMINAL_PROMPT=0`.

On-demand roles get no checkout and no role-map line. The orchestrator creates their sessions when there is a task (`podbay-dev ws-new`, `start`, `describe`), and the idle rule stops them (`reference/idle-sessions.md`).

The script never starts a session. Its summary lists, per session of this machine, `podbay-dev start <project> <repo> --ws <ws>` (`auto` shown as the chosen `src-NN`) and, for a session with `describe`, `podbay-dev describe <session id> '<text>'`. The skill runs them after the user's yes; `<session id>` is what `start` prints.

Each step prints `ok`, `fixed`, `needs you` or `would fix` (`--check`, which changes nothing). Exit 0 when nothing needs you, 1 otherwise, 2 for a bad manifest or an unknown machine. Running again is safe.

## Known limits
- A role map keeps its line endings: a CRLF file stays CRLF (a file with mixed endings becomes all CRLF) and a missing final newline stays missing.
- Paths in the role map are compared with exact case, also on a case-insensitive disk.
- `--checkouts-dir` is not passed on to `podbay-dev`; `podbay-dev clone` puts checkouts where `podbay-dev setup` says, and the script then looks in `--checkouts-dir`.
- A hand-added `@<this machine>` line under this project's checkouts for a role the manifest names is replaced, not kept.
- Map-like lines inside a fenced code block of the role map are treated as map lines (the role hook does the same).
- A crash between a clone and the role map write leaves an unmapped `src-NN`; run again, and it picks the next free one (remove the unused folder with `podbay-dev ws-rm`).
- `podbay-dev start --root` is not supported: the printed start lines use the default (`projects`).
