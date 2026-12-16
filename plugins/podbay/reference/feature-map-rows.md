# Feature Map rows for a release

The one place that defines which Feature Map rows a release touches, and the file that lists them. `pb-release` step 3a writes the file. `pb-app-walk release` reads it. Both use `${CLAUDE_PLUGIN_ROOT}/scripts/pb-feature-rows.py`.

## The data file

The source is the project's feature data file, which holds every row. It is never the page text: a Feature Map page can show only part of the rows, and its rows no longer cite MRs. The path is team data: `features: <absolute path>` in `.podbay/release.md`, never in the kit. Without that line, stop and ask the user for the path.

The file is JSON with a `rows` list (and optionally `base`, the commit it was made from). Each row has these text fields:

- `id`, `area`, `title`: required.
- `src`: required. The source files that make the row, separated by `;`, each optionally followed by its symbols in brackets: `path/to/file.rs (fn_name, Type::method); other/file.rs`.
- `what`, `where`, `expect`, `check`: optional text that a user sees or does; the string match reads them.
- `mr`: optional list of MR numbers, when the project records them.

## Matching

A row is in the release when one of these holds between the previous release tag and the release head:

1. **File:** a file named in its `src` changed, and one of the symbols named for that file shows in the changed lines (or the file names no symbols).
2. **String:** a quoted string of 8 or more characters with a space was added outside test files, was not there before, and appears in the row's text. A string that appears in more than 5 rows is too common and is left out (`--max-rows-per-string` changes the limit).
3. **MR:** the row's `mr` list names an MR in `--mrs` (the MRs merged since the tag, from `pb-release` step 1).

With `--mrs <n,n>`, the script reads only the changes of those MRs: the merge commits on the first-parent line whose message names `!<n>` (each against its first parent), not the whole range; an MR with no such merge commit is an error (with `--since-verify`, a note: it was merged before the verify head). Only the `See merge request …!<n>` line names an MR, so `--mrs` needs a merge-commit workflow; with squash or fast-forward merges, leave `--mrs` out and use the tag range. With `--since-verify <release folder>` in place of the tag, the range starts at the `verify-head:` line of `state.md`, so a re-run after a fix walks only what changed since the last verified head.

Each row in the file says which of these matched, so the release host can check it. The file has two tables. `## Walk` holds the rows matched by a string or an MR: the walk takes these by default. `## File matches only` holds the rows matched only by a changed file: the host adds rows from `File matches only` to `## Walk` when the reason shows a user-visible change. The host may also remove a row, with a reason in `verify.md`.

## feature-map.md format

`.podbay/release/<x.y.z>/feature-map.md`, as printed by `pb-feature-rows.py rows <data file> <checkout> <previous tag> <head> --release <x.y.z> [--mrs <n,n>]`:

```
# Feature Map rows: release <x.y.z>

release: <x.y.z>
head: <full sha of the release head>
tag: <previous release tag>
source: <data file> (<its base>)
rows: <found> of <all> (walk <n>, file matches only <n>)

## Walk

| id | area | title | why |
|---|---|---|---|
| <id> | <area> | <title> | string "<text>"; mr !<n>; file <path> |

## File matches only

| id | area | title | why |
|---|---|---|---|
| <id> | <area> | <title> | file <path> |
```

## One release folder

The release folder is `.podbay/release/<x.y.z>/` in the checkout where `pb-release` runs. It is never copied to another checkout. `state.md` in it starts with `release: <x.y.z>` and `head: <sha>`, and gets `verify-head: <sha>` when step 3 passes. `verify.md` also starts with `release:` and `head:` lines, and the walk writes under its `## Manual tier (pb-app-walk)` heading; `pb-feature-rows.py pending <folder>` lists the Walk rows with no result there yet; the first column of each row under that heading is the bare row id (`F12`, not `F12 (app walk)`). A session that runs from another checkout gets the folder's absolute path, and first runs `pb-feature-rows.py check <folder> <x.y.z> <head>`. That check refuses a folder whose `state.md`, `feature-map.md` or `verify.md` (when there is one) names another release or head, or lacks those lines.
