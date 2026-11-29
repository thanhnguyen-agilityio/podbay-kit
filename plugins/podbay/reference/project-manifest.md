# Project manifest

`podbay-project.json` sits at the root of the team's notes repo. It is team data: never commit one to this kit. `scripts/pb-project-setup.py` reads it; `templates/podbay-project.example.json` is a generic example.

| Key | Required | Meaning |
| --- | --- | --- |
| `project` | yes | Project name, as in `podbay-dev clone <forge> <source> <project>`. |
| `root` | no | Free text for people (where the project's notes live). The script ignores it. |
| `role_map` | no | Path of the role map inside the notes repo (relative, no `..`). Needs one repo with `notes: true`. |
| `repos[]` | yes | `name` (checkout folder), `forge` (`gh`, `glab` or `url`), `source` (what `podbay-dev clone` takes), `branch`, optional `notes`, `kit` (true), `on`. |
| `plugins[]` | no | `<plugin>@<marketplace>`; missing ones are printed, never installed. |
| `sessions[]` | no | `repo`, `ws` (`src`, `auto` or `src-NN`), `role` (lowercase, digits, hyphens), optional `on`. |

`on` is a list of machine names (exact case, as `podbay-dev setup` shows). No `on` means every machine. At most one repo has `notes: true`.

## Layout and machine
Checkout path: `<checkouts>/<project>/<ws>/<repo>`. The checkouts folder is `--checkouts-dir`, else the one `podbay-dev setup` shows, else `~/myprojects`. The machine name is `--machine`, else env `PB_MACHINE`, else `podbay-dev setup`; unknown means the script stops.

## What each step does
1. Tools: `gh`, `glab` (only when a repo uses it), git `user.name` and `user.email`, `podbay-dev`. A missing sign-in prints the command.
2. Repos: missing `src/<repo>` is cloned with `podbay-dev clone`. A clean checkout not on `branch` is switched. A dirty one is never touched ("needs you").
3. Sessions: `src` is the repo checkout. `auto` reuses the `src-NN/<repo>` the role map already gives this role on this machine; else it clones the `src` checkout's origin into the lowest free `src-NN` (01, 02, ...). `src-NN` must exist.
4. Role map: only this machine's lines change. Lines ending ` @<other machine>` stay. Plain lines and `@<this machine>` lines of the roles set up here are replaced by `` - `~/<path>` = <role> @<this machine> ``. Other text stays. Nothing is committed; the diff is printed.
5. Kit env: for repos with `kit` or `notes`, `.claude/settings.local.json` gets env `PB_KIT_REPO` (real path, merged with existing JSON) and `.podbay/` goes into `.git/info/exclude`. Uncommitted-work checks ignore these two files.
6. Plugins: compared with `claude plugin list`.
7. `PB_ROLE_MAP`: if `~/.claude/settings.json` env does not point at the role map, the line to add is printed.

Each step prints `ok`, `fixed`, `needs you` or `would fix` (`--check`, which changes nothing). Exit 0 when nothing needs you, 1 otherwise, 2 for a bad manifest or an unknown machine. Running again is safe.
