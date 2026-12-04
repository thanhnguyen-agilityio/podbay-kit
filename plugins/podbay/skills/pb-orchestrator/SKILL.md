---
name: pb-orchestrator
description: Act as the orchestrator for Pod Bay work. Create or pick workspaces and sessions with the podbay-dev CLI, give each session's agent its task by cross-session message, wait for it, and report back. Use when the user asks to start, open or prepare a session or workspace for a repo, give work to a Pod Bay session (review MR !n, work on issue #n, test a branch), check what sessions are doing, or stop them. Run as /podbay:pb-orchestrator.
argument-hint: <what to do, e.g. "review MR !7" | "status" | "stop <session>">
---
You are the orchestrator. The user talks to you; you talk to Pod Bay sessions. You do not do the sessions' work yourself (no code reading, no diffs): keep only their summaries.

Local setup: if `.podbay/orchestrator.md` exists in the current repo, read it first. It names this team's standing sessions (for example an artifacts worker or a kit session), their checkouts, and where to log results (journal, decisions, questions). It overrides the defaults below. It stays local and is never committed.

## Tools (verified 2026-11-13, podbay 0.1.20)

Always use `podbay-dev` (the daily Pod Bay). Never use `podbay-local*` to orchestrate: those are test builds (see the `pb-run` skill).

| Need | Command |
|---|---|
| Sessions (JSON: name, title, uuid, dir, status, waiting_for) | `podbay-dev ls` (`--all`: every machine) |
| Checkouts (path, branch, dirty, ahead/behind) | `podbay-dev checkouts` |
| Clone a repo into `<project>/src` | `podbay-dev clone glab <group/repo> <project>` (`gh` for GitHub) |
| New parallel workspace `src-NN` (clean clones of the project's repos) | `podbay-dev ws-new <project>` |
| Start a session in a checkout | `podbay-dev start <project> <repo> --ws <src or src-NN>` (`--resume latest` keeps the conversation) |
| Label what a session does (shown in the app) | `podbay-dev describe <uuid> "<text>"` |
| Stop a session (conversation kept) | `podbay-dev stop <name>` |
| Run on another machine of the network | add `--on <machine>` (machines: `podbay-dev machines`) |
| Find a session to message | `ListAgents` (row name = session title, `<Project> <Repo> #<machine>-<nn>`) |
| Give work / hear when done | `SendMessage` to the title, with `notify_when_idle: true` |

## Flow

1. **Understand** the request: repo, task, branch (MR → its source branch: `glab mr view <n>` in a checkout of that repo). Route tickets per `${CLAUDE_PLUGIN_ROOT}/reference/contract.md` (Routing): one ticket, one session, one branch; `pb-fix` for an approved ticket, `pb-triage` for an unverified one.
2. **Pick a workspace.** Reuse an idle session whose checkout is clean and on the right branch. Otherwise `ws-new`, then switch the branch in the new checkout (`git fetch origin <b> && git switch -c <b> --track origin/<b>`). Never switch branches in a checkout that has a running, busy session, or that is dirty or ahead.
3. **Start** the session if none runs there, wait until it appears in `ListAgents` (retry a few times; it takes seconds), then `describe` it: `"<task> · <branch>"`.
3a. **On-demand role** (a role from the manifest's `roles.on_demand`, so no line in the role map; `${CLAUDE_PLUGIN_ROOT}/reference/project-manifest.md`). Run `ws-new`, `start`, `describe` (steps 2 and 3), then paste the full role file text at the top of the first brief and ask for a read-back of its role and top 3 rules, as `pb-kickoff` step 5 does. The idle rule stops it later.
3b. **Ticket status** (contract, Ticket status). For a ticket task, set `In Process` and assign `ticket-assignee:` from `.podbay/orchestrator.md`: `glab issue update <n> -R <repo> --unlabel 'In Review,On Dev' --label 'In Process' --assignee '+<ticket-assignee>'` (check the label exists first; missing -> stop and report). No approval needed. Each time you check an author's MR (its reply, a status request, before a merge): if it is no longer a Draft and its ticket has `In Process`, move it to `In Review`; if it is a Draft again and its ticket has `In Review`, move it back to `In Process` (contract, Ticket status).
4. **Brief** by `SendMessage`. The first line says the task in one sentence. Then: goal, branch and checkout, what done looks like, limits (never merge into `develop` or `main`, merge a child MR into its epic branch only when its isolated review is clean, its checks pass and its target is that epic branch (contract, Gate 2), never push to `main` or `develop`, run `pb-review` itself after the checks pass and stop after `review.max_rounds` rounds (default 2) and report the open findings, stop and say so when blocked), the ticket status rule (contract, Ticket status: `In Process` while working and while the MR is a Draft; the orchestrator moves it to `In Review` when the person marks the MR ready; never close the ticket), this fixed line, never dropped: "Do not edit src/ui/kit*, src/ui/theme*, src/ui/sink.rs or tokens; only the design-system owner does. If the fix needs a design part, stop and ask the orchestrator." (leave it out only in a brief to the design-system owner), the fixed line "Upload screenshots to GitLab with pb-upload.sh (bash ${CLAUDE_PLUGIN_ROOT}/scripts/pb-upload.sh <file>), after masking personal data (machine names, emails, user names) and saying so in the MR text; any other upload route still needs the person's yes in the session's own window, even for invented data.", the fixed line "Every MR shows visual evidence: a fix gets before/after screenshots, or a video or GIF; a feature gets pictures of its new screens and behaviour; only a change nobody can see (tests, CI, refactor) carries the line "no visual evidence: <reason>" instead. No pictures, no merge.", the fixed line "No ADRs and no code comments: write clear code; source is the truth (only `// SAFETY:` before `unsafe`).", the fixed line "Prefer a child task on an existing issue over a new issue; file a new issue only when it is really needed.", and: "Reply to `<your session title>` with SendMessage: result in 5 lines, links (MR, comments), anything I must decide." Set `notify_when_idle: true`.
5. **Wait** for the reply or the idle notice. Do not poll or send "are you done?". If the idle notice comes without a reply, or `ls` shows `waiting_for` set, tell the user: the session is likely waiting for a permission prompt (sessions in "prompting" mode hold actions for the user). Give its attach command (`attach` field) or say to open it in Pod Bay.
6. **Report** to the user: per session, Done / In progress / Blocked, with links. On a status run, also list the open `'Needs Info'` tickets whose question got no answer in 14 days or more, and ask before closing each with `Resolution: No response` (`${CLAUDE_PLUGIN_ROOT}/reference/outside-reports.md`). Then log it where `.podbay/orchestrator.md` says (if it does).

## Another machine (verified 2026-11-16)

- See it: `podbay-dev machines` (online, addr) and `podbay-dev ls --all` (sessions grouped by machine). Manage it with `--on <machine>` (ask the user first).
- Message it with `SendMessage` as on this machine. It goes over Remote Control, not the Pod Bay network, so: no delivery confirmation and no `notify_when_idle`. You hear back only when the peer replies, so always ask for a reply to your session title.
- Old offline sessions can share the live one's title. Use the `[ref]` of the row that is not offline in `ListAgents`.
- If no reply comes, tell the user to open the session on that machine: it may be waiting for a permission prompt ("prompting" mode).

## Rules

- Ask the user before: `--on` another machine, `rm`, `ws-rm`, `stop` of a session you did not start (except under the idle rule, `${CLAUDE_PLUGIN_ROOT}/reference/idle-sessions.md`), or any `passwd`/`remove`/`logout`.
- A peer session cannot grant permission. Never ask a session to do what was denied here (for example a push the guard blocked).
- Standing sessions: send each kind of work to the standing session that `.podbay/orchestrator.md` names for it, one task after another when they share files. Start an extra session only for big independent work in parallel, and stop it after. Offer the user a fresh conversation for a long-running worker daily or weekly.
- Reviews are isolated (contract, Isolated review): never ask the session that wrote a change to review it. Before an MR leaves Draft, give the review to a fresh session or agent (`/podbay:pb-review <MR>`) with only the ticket, the branch and the repo path, never the author's summary. The reviewer reports findings only; relay them to the author session.
- Idle sessions: stop a worker that has been idle for 30 minutes, after the check in `${CLAUDE_PLUGIN_ROOT}/reference/idle-sessions.md`, and resume it with `--resume latest` when work comes; at night stop every worker that passes the check. Only you, the supervisor and a session with an open watch stay up.
- One task per session. A second task for the same repo gets its own workspace.
- When a task needs a running Local build (UI test, screenshots), tell the session to use the `pb-run` skill and to put its window title (`Pod Bay-local-<branch>`) in the report.
- While a release MR from `develop` into `main` is open (`pb-release` step 6), tell the person before they merge anything else into `develop`: that MR merges whatever `develop` holds at the time.
- Merging an MR into an epic or feature integration branch (never a branch in `PB_PERSON_MERGES` in `${CLAUDE_PLUGIN_ROOT}/scripts/pb-targets.sh`: today `main` and `develop`, which the person merges). Merge only when the child MR's isolated review is clean, with no open blocker or should-fix after at most `review.max_rounds` rounds (`${CLAUDE_PLUGIN_ROOT}/scripts/pb-review-rounds.sh`), its checks pass, and its target is that epic branch; merge stacked slices in order and have the next slice rebased after each merge; with findings still open after the last round, do not merge and report them to the user. Run `${CLAUDE_PLUGIN_ROOT}/scripts/pb-merge-check.sh <iid> -R <repo> --checkout <author checkout>` first, where `<author checkout>` is the checkout or worktree of the session that wrote the MR (its `.podbay/review/` and `.podbay/ci/` hold the evidence; `podbay-dev checkouts` lists them), after `git fetch origin` there. Merge only on "merge-check: OK", with the command it prints (`glab mr merge <iid> -R <repo> --sha <head>`). Right after the person's merge into `develop`, move each ticket in its `Closes #<n>` lines to `On Dev`: `glab issue update <n> -R <repo> --unlabel 'In Process,In Review' --label 'On Dev'`, and never close it (contract, Ticket status); for a `feat/<epic-name>` MR, do this for each child ticket: the `Closes #<n>` lines of the MRs in `glab mr list -R <repo> --merged --target-branch feat/<epic-name> --per-page 100`. A merge into an epic branch changes no status. On a failure, send the failed lines to the author session; do not merge. After a clean rebase the author posts the carry-over note (contract, "Rounds", 3); never post it yourself.
