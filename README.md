# podbay-claude-kit

A Claude Code plugin marketplace (`podbay-kit`) with one plugin, `podbay`: the Pod Bay workflow for GitLab (triage findings into tickets, file issues, run issues into merge requests, explain Rust in MRs) plus a guard hook.

## Install

```sh
claude plugin marketplace add <path-or-git-url>
claude plugin install podbay@podbay-kit
claude plugin install tools@podbay-kit   # required: pb-triage and pb-fix run its grill-me engine (tools:grilling); see plugins/tools/README.md
```

## Update

```sh
claude plugin marketplace update podbay-kit
claude plugin update podbay@podbay-kit
```

## Share with a repo

Commit this to the repo's `.claude/settings.json` so teammates are prompted to install it:

```json
{
  "extraKnownMarketplaces": {
    "podbay-kit": { "source": { "source": "git", "url": "<git-url-of-this-repo>" } }
  },
  "enabledPlugins": { "podbay@podbay-kit": true }
}
```

For a local checkout use `{ "source": "directory", "path": "<path>" }` instead.

## Use

Run `/podbay:bootstrap` once in the target repo. It copies `CLAUDE.md` and `.gitlab/issue_templates/{Bug,Story}.md` if missing (never overwrites; shows a diff for existing files) and creates `.podbay/` (git-excluded) for triage files and run reports.

Every task starts with `/tools:grill-me` (scope, acceptance criteria, edge cases) before any code; pb-triage and pb-fix do it as their first step.

Standard flow: idea or finding -> `pb-triage` -> `pb-fix` (runs `pb-ci`, `pb-review`, `pb-mr`) -> merged into `develop` by a person (an epic's child MRs go into its `feat/<epic-name>` branch first, which the orchestrator or the worker may merge) -> `pb-release` (release MR into `main`, a person merges) -> `pb-verify`.

| I want to... | Skill |
| --- | --- |
| Turn findings or GitLab issues into tickets: reproduce as failing tests, grill, approve, file | `/podbay:pb-triage` (`--verified` for BA/QA-checked findings, `--file <triage file>` to file an approved batch later) |
| Fix an approved ticket and open a Draft MR | `/podbay:pb-fix <issue>` (several issues or `open [filters]`: batch, one worker per issue, no approval stops) |
| Get an isolated review of a branch or MR | `/podbay:pb-review` |
| Review open MRs whose head has no review (one round, posts nothing; for a schedule) | `/podbay:pb-review-sweep` (`--dry-run`, `--max <n>`) |
| Open a Draft MR for a branch made by hand | `/podbay:pb-mr` (targets `develop` by default; always a Draft, into any target, without asking) |
| Run CI locally (Docker, Linux) | `/podbay:pb-ci` |
| Run a Local build of the app from this branch | `/podbay:pb-run` |
| Check in the app that an MR does what its ticket asks | `/podbay:pb-verify` (`--installed`: build a .dmg and record video) |
| Ship the weekly release | `/podbay:pb-release` |
| Understand the Rust in an MR | `/podbay:pb-explain-mr` |
| Drive other Pod Bay sessions | `/podbay:pb-orchestrator` |
| Run a whole bug batch with sessions, one batch branch and one group MR (experimental) | `/podbay:pb-bug-batch` |
| Run the weekly verify loop: verify develop, triage, fix through a bug batch, re-verify once, log the results | `/podbay:pb-verify-loop` |
| Status report across all machines (7 sections, read-only; also on "status?") | `/podbay:pb-status` |
| Restart the standing sessions after a break and check each one knows its role | `/podbay:pb-kickoff` (`--dry-run`) |
| Set up a project on this Mac from the team's manifest (new machine, after a reset) | `/podbay:pb-project-setup <manifest or gh:owner/notes-repo>` (`--check`; manifest schema in `reference/project-manifest.md`) |
| Set up a repo for the kit | `/podbay:bootstrap` |

## Role hook

`scripts/pb-role.py` runs when a session starts, resumes, compacts or clears. It adds the role file for the current checkout to the session's context, so a fresh session knows what it owns and its top rules. Set it up once per Mac with one line in the `env` block of `~/.claude/settings.json`: `"PB_ROLE_MAP": "<path to the team's roles/map.md>"` (or put `role-map: <path>` in a checkout's `.podbay/roles.md`). Map lines look like `` - `~/path/to/checkout` = role ``; the role file is `<role>.md` next to the map. Without a map, or for a checkout not in it, the hook does nothing. Paths in the map, in `PB_ROLE_MAP` and in `role-map:` must be absolute or start with `~`. A `role-map:` inside the git checkout is ignored, so a repo cannot bring its own role. Role names are lowercase letters, digits and hyphens. Paths match with exact case, also on macOS. Limit: a `role-map:` line can still name a map in another checkout on the same Mac, so prefer `PB_ROLE_MAP`, which a repo cannot change. The hook needs `python3` (the Command Line Tools on a Mac); without it the session starts with no role. Tests: `plugins/podbay/scripts/test-pb-role.sh`. A map line may end in ` @<machine>` (for example `- `~/work/app` = design-system @M2`): it then applies only on the machine that `podbay-dev setup` names, and wins over a plain line for the same path. When that name cannot be read, such lines are ignored (no role); set `PB_MACHINE` in the settings `env` to name the machine yourself.

## Guard hook

`scripts/pb-guard.sh` runs before every Bash call and blocks: `cargo fmt`, force-push, push to `main`/`master`/`develop`, `glab mr approve`, a merge into `main`/`master`/`develop` (or any merge whose target it cannot read; the lists are in `scripts/pb-targets.sh`; a skill merges only into `feat/*` or `feature/*`, pinned with `--sha`), GitLab writes whose text has a secret or a private reference, and cargo builds or pb-ci when free disk is under 10 GB (env `PB_DISK_FLOOR_GB`). Pushing to `main` is allowed only in a checkout whose origin URL equals the origin URL of the repo at the env var `PB_KIT_REPO` (unset by default: never allowed; a repo named `podbay`, `podbay-kit` or `podbay-claude-kit` is always denied; one `PB_KIT_REPO` value covers one repo URL; the push must go to `origin`; the checkout that `PB_KIT_REPO` names, and any repo inside its folder, is allowed by path unless its origin is denied; the guard reads command text, so script files are not covered, and for the GitLab rules `sh -c`, aliases and similar wrappers are not covered either, see `CHANGELOG.md` 0.12.0). For GitHub (`scripts/pb-gh-check.py`, every repository) it blocks `gh pr merge`, `gh pr ready`, an approving review, `gh pr create` without `--draft`, and writes to branches, protection, secrets, labels or settings, also through `gh api`; it scans the text of pull requests, issues and comments; and it asks the person before `gh release`, `gh gist`, `gh workflow run` and uploads. It blocks tag pushes on every host. Before an orchestrator merges into an integration branch, `scripts/pb-merge-check.sh <iid> -R <repo>` checks that the reviewed commit, the pb-ci commit and the MR head are the same; `scripts/pb-tier.sh` sorts a change into light, full or full-and-sensitive from its paths. Self-tests: `plugins/podbay/scripts/test-pb-guard.sh` (guard), `plugins/podbay/scripts/test-pb-guard-gh.sh` (the guard's GitHub and tag-push rules, with a fake `gh`), `plugins/podbay/scripts/test-pb-ci.sh` (pb-ci layout check and steps, no Docker), `plugins/podbay/scripts/test-merge-check.sh` (merge check and tiers), `claude plugin eval plugins/podbay --no-publish --ablation none --judge-model sonnet` (13 behaviour evals; costs about $6), `plugins/podbay/scripts/test-pb-helpers.sh` (Docker start, window screenshot and real-window check helpers) and `plugins/podbay/scripts/test-kit-text.sh` (rules in skill and reference text).

## Picture uploads (`pb-upload.sh`)

`scripts/pb-upload.sh <file> [project]` uploads one picture to GitLab and prints only the markdown to embed. Sessions use it so no MR waits for a person to upload pictures. It takes `.png`, `.jpg`, `.jpeg` and `.gif` files of at most 5 MB, whose bytes match the type and which sit (no symlinks) under `<git toplevel>/.podbay/`. The project defaults to the checkout's `origin`; the remote's host must equal the configured host. Mask personal data (machine names, emails, user names) before you upload, and say in the MR text that you did.

Set up once per Mac, in your own shell (never in a session, and never in a repo):
1. Create a GitLab personal access token with the `api` scope, one per machine. Save it as one line in `~/.config/pb-upload-token`.
2. Save the GitLab host name (for example `gitlab.example.com`, no scheme, no port) as one line in `~/.config/pb-upload-host`.
3. `chmod 600` both files. The script refuses a file that is not mode 600 and owned by you, and its error names the missing or wrong file without printing what is in it.

The token goes to `curl` through its config on stdin: never argv, environment, a temp file, or output.

`pb-guard.sh` lets exactly one command through without a prompt: `bash <script> <file> [project]`, single spaces, plain unquoted characters, the file accepted by `pb-upload.sh --check`. `<script>` is the plugin's own `scripts/pb-upload.sh`, a `~/` path to it, or a real (not linked) `pb-upload.sh` in another version folder of the same plugin cache that is byte-identical to it, so a session whose skill text names an older version still passes. Any other command that runs `pb-upload.sh` (a copy, quotes, a comment or redirect, extra words, `sh -c`, a picture outside the checkout's `.podbay/` or one that fails the check) is blocked, never asked, because in auto mode nobody may be at the prompt: the message says which condition failed, gives a copy or re-save step when the picture needs one, and prints the exact command to run. A command that names it with `;`, `&&`, `||`, `|`, a loop, or a `$` or backtick is always blocked, and the message names the reason and prints the exact form to copy: one file per command, literal path. A plain read of the script (`cat`, `head`, `tail`, `wc` or `shasum`, with plain options and paths, no `-f`) passes. Any command that names the token file or the host file is blocked (a rewritten host would receive the token); only you change them, in your own shell. Every other upload route (`glab api` or `curl` to `/uploads`, `glab ... --attach`, `glab release upload`, the Chrome upload tools) still asks the person. The guard never answers "allow" itself. Claude Code's own permission check may still ask before it runs the script. To stop that, add one allow rule to your own `~/.claude/settings.json` (version-independent form; use your home folder for `<home>`):

```
Bash(bash <home>/.claude/plugins/cache/podbay-kit/podbay/*/scripts/pb-upload.sh *)
```

The script pins `PATH` to the system folders and runs `curl -q` (no `~/.curlrc`), checks the picture's header and trailer (so text appended to a picture is refused), and uploads a private copy, not the original. It cannot see what a crafted picture carries inside its own chunks. `bash` in the exact form comes from the session's `PATH`; a planted `bash` is outside what this guard can cover. The script also runs with the environment the session's shell already has: a session that can write a shell start-up file (for example `~/.zshenv`) can export a bash function, `HOME`, a proxy or a CA bundle that captures the token without naming the token file. Closing that needs an exact form that clears the environment (`env -i ... bash --norc ...`); it is left out on purpose, as it needs a decision (see the pull request). Limit: the guard reads command text. A session can still write its own script that reads the token file through a path it builds from pieces, and no text check stops that. The real boundary is the token (api scope, one per machine, revocable), the file modes, and Claude Code's permission check. Revoke a machine's token at once if a session is suspected. Tests: `plugins/podbay/scripts/test-pb-upload.sh` (fake `curl`, fake token; never a real token).

Reference docs (contract, preflight, ticket format, lessons, Rust glossary) are in `plugins/podbay/reference/`.
