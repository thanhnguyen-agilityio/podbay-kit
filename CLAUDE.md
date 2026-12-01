# podbay-claude-kit

Claude Code plugin marketplace (`podbay-kit`) with one plugin, `podbay`: skills, a PreToolUse guard hook and reference docs for working on the Pod Bay repo. `README.md` has install and usage.

## Commands
- `claude plugin validate .` and `claude plugin validate plugins/podbay` : both must pass. Only the missing-icon/LICENSE warning is expected.
- `bash plugins/podbay/scripts/test-pb-guard.sh` : the guard's tests; 265 pass, 0 fail.
- `bash plugins/podbay/scripts/test-kit-text.sh` : rules in skill and reference text; 426 pass, 0 fail (427 with `PB_PRIVATE_NAMES` set to a local list of private names).
- `bash plugins/podbay/scripts/test-pb-ci.sh` : pb-ci's layout check (`skills/pb-ci/layout.sh`) on a fake `crates/` workspace and its in-container steps (`inner.sh`) with a fake `cargo`, and `entry.sh` with a fake `setpriv`; no Docker; 76 pass, 0 fail.
- `bash plugins/podbay/scripts/test-pb-helpers.sh` : pb-ci's Docker start (`skills/pb-ci/docker-up.sh`), the window screenshot helper (`scripts/pb-shot.sh`) the tier 3 real-window check (`skills/pb-verify/ui-window-check.sh`) and the review round setting (`scripts/pb-review-rounds.sh`); 46 pass, 0 fail.
- `bash plugins/podbay/scripts/test-merge-check.sh` : merge check and risk tiers; 36 pass, 0 fail.
- `bash plugins/podbay/scripts/test-pb-project-setup.sh` : `pb-project-setup.py` with fake `podbay-dev`, `gh`, `glab`, `claude` in a temp HOME; 143 pass, 0 fail.
- `bash plugins/podbay/scripts/test-pb-role.sh` : the SessionStart role hook; 35 pass, 0 fail.
- `claude plugin eval plugins/podbay --no-publish --ablation none --judge-model sonnet` : 13 behaviour evals in `plugins/podbay/evals/` (paid, about $6; use `-j 1` when memory or disk is low). Run before each release that changes a skill; every case should score 1.00. Use the Sonnet judge: the default Haiku judge failed correct answers.
- `claude plugin marketplace add <path to this repo>` then `claude plugin install podbay@podbay-kit` and `claude plugin install tools@podbay-kit` (required: pb-triage and pb-fix call `tools:grilling`) : try it locally. Edits apply on the next session or `/reload-plugins`.

## Verifying your work
- Before you say a task is done, run both validate commands and the guard tests, and paste the result lines.
- Changed `pb-guard.sh` or a scanner: add a case to `test-pb-guard.sh` first, see it fail, then make it pass. A rule that lives in skill text gets a case in `test-kit-text.sh` the same way.
- Keep a line per version in `CHANGELOG.md`.
- Changed a skill: run it once with `--dry-run` or on a throwaway checkout. Nothing here has an end-to-end test.
- There is no CI. These local runs are the only gate.

## Conventions
- Layout: `.claude-plugin/marketplace.json` at the root; the plugin in `plugins/podbay/` with `skills/<name>/SKILL.md`, `hooks/hooks.json`, `scripts/`, `reference/`, `templates/`. Component folders go at the plugin root, never inside `.claude-plugin/`.
- Marketplace `source` starts with `./` and has no `..`. The marketplace entry name equals `plugin.json` `name`.
- Skills reach plugin files with `${CLAUDE_PLUGIN_ROOT}`. Never hard-code a machine path, home folder or username.
- Skills write state to `.podbay/` in the target checkout, never into the plugin.
- Skills that change things outside the checkout (GitLab issues) set `disable-model-invocation: true` and ask for one approval first. Exceptions: `pb-mr` and `pb-release` may be started by a session; they still ask for approval before each outward step, except that `pb-mr` pushes and opens a Draft MR into any target (epic, `develop`, `main`) without asking; MRs open as Drafts, and a skill never marks one ready.
- Skill text stays terse; long rules go to `reference/`.
- Commit messages are one plain sentence. Push only when asked.
- Bump `version` in the changed plugin's `plugin.json` in every commit that should reach installed machines (fix 0.x.y+1, new or removed skill 0.x+1.0); `claude plugin update` ignores changes without a new version.

## Layout
- One flow, one skill per step: `pb-triage` (tickets; `--verified` and `--file` modes, files in `skills/pb-triage/references/`), `pb-fix` (one ticket, or a batch through `skills/pb-fix/references/batch.md`), `pb-review`: isolated review in a fresh agent; a worker runs it itself, up to `review.max_rounds` rounds (env `PB_REVIEW_MAX_ROUNDS`, default 2, read by `scripts/pb-review-rounds.sh`). `pb-review-sweep`: one review round on open MRs whose head has no review; read-only, logs to `.podbay/review-sweep/`. `pb-ci`: local CI in Docker (`Dockerfile`, `layout.sh`, `inner.sh`, `pb-ci.sh`, `docker-up.sh` (starts Docker when it is not running) in the skill folder; update the Rust pin, `layout.sh` and `inner.sh` together; `entry.sh` runs `inner.sh` as the non-root user pbci). `pb-mr`: checklist and Draft MR for a hand-made branch. `pb-orchestrator`: drives Pod Bay sessions (`podbay-dev`); `pb-kickoff`: restarts the standing sessions after a break and checks each one's role read-back; team-specific session names live in `.podbay/orchestrator.md`, never here. `pb-release`: weekly release with its host, from the merged list on `develop` to the Draft release MR from `develop` into `main` and the tag hand-off, with one release-prep MR into `develop` for the CHANGELOG, user guide and website (step 4c); checklist in `reference/release-checklist.md` (with the required release verify checklist: Feature Map, one row per delivered MR, the regression set, the `Release Verify <x.y.z>` page made by the artifacts session), templates in `templates/release/` (not copied by bootstrap), team values in `.podbay/release.md`. `pb-run`: Local builds (the build script and patch stay in the private notes repo; never copy them here). `pb-verify` (`--installed` through `skills/pb-verify/references/installed.md`; the four unattended UI test tiers in `skills/pb-verify/references/ui-tiers.md`, the tier 3 real-window check in `skills/pb-verify/ui-window-check.sh`). `pb-project-setup`: one project on this Mac from `podbay-project.json` in the notes repo (`scripts/pb-project-setup.py`, `reference/project-manifest.md`, `templates/podbay-project.example.json`); the manifest is team data, never here. `pb-explain-mr`, `bootstrap` (copies `templates/` into a repo).
- `scripts/pb-guard.sh`: asks the person before any upload to GitLab; blocks `cargo fmt`, force-push, push to main/master/develop, MR approve, merge into main/master/develop or into anything but feat/*, feature/* (a skill merge needs --sha <head>) (target read from `glab mr view`; unsure -> block) and unscanned GitLab publishing. `pb-targets.sh`: the one list of protected branches (person-merge and no-push), sourced by the guard and the merge check. `pb-merge-check.sh`: reviewed sha = pb-ci sha = MR head before an orchestrator merge. `pb-tier.sh`: the one list of light and sensitive paths. `pb-role.py`: SessionStart hook that adds the checkout's role file (role map from `PB_ROLE_MAP`, else a `role-map:` line in the checkout's `.podbay/roles.md`; a map line ending in `@<machine>` applies only on the machine `podbay-dev setup` names, and is ignored when the name is unknown); the map and role files are team data and live in the team's notes repo, never here. `pb-shot.sh`: screenshot of one process's window (`screencapture -l <window id>`); sessions take their own screenshots. `publish-check.sh` is the secret scan, `private-ref-check.sh` the private-reference scan.
- `reference/`: `contract.md` (rules all skills share), `ticket-format.md`, `mr-checklist.md`, `reviewer-prompt.md` (the one isolated-review prompt), `release-checklist.md`, `review-checklist.md` and `review-checklist-rust.md` (isolated reviewer), `preflight.md`, `lessons.md`, `rust-glossary.md`, `outside-reports.md` (lifecycle of a report from outside), `idle-sessions.md` (when the orchestrator stops a worker).

## Things Claude gets wrong
- Putting client or private notes in this repo (journal, comms log, people, decisions, backlog, review artifacts, tokens). This repo is meant to be shareable.
- Editing a copied skill here and forgetting the source in `my-i-togepi/automation/`, or the reverse. Decide which copy is the master.
- Letting `pb-guard.sh` allow pushes to `main`. Only a checkout whose origin URL equals that of the repo at `PB_KIT_REPO` may, and never `podbay` or the kit.
- Using `${CLAUDE_PLUGIN_ROOT}` in a Bash command. It exists only in hook/MCP fields and in skill text.
- Copying text from third-party sources (for example the aihero.dev grill-me page) without a license.
