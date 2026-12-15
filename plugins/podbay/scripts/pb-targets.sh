#!/bin/bash
# pb-targets.sh: the one list of protected branches. Sourced by pb-guard.sh and pb-merge-check.sh; contract.md, Gate 2.
# Patterns are shell case patterns, separated by spaces.

# Only a person merges into these (T30, 2026-11-30). A skill may merge into any other branch, such as an epic's
# feat/<name>, after a clean isolated review and passing checks (contract, Gate 2).
PB_PERSON_MERGES="main master develop"
# A skill merges only into these: epic and feature integration branches, and only pinned with --sha <head> from
# pb-merge-check.sh. The other conditions (a clean review within review.max_rounds, passing checks) are in the docs.
PB_MERGE_OK="feat/* feature/* int/*"
PB_INTEGRATION="int/*"
# Ticket branches (<fix|feat>/issue-<n>-<slug>, mr-checklist.md) look like feat/* but are never an epic: no merge into them.
PB_MERGE_DENY="*/issue-*"

# No session pushes to these directly; changes reach them only by MR.
PB_NO_PUSH="main master develop"

# pb_merge_ok <branch>: true when a skill may merge into it (in PB_MERGE_OK and not in PB_MERGE_DENY).
pb_merge_ok() { pb_in_list "$1" "${PB_MERGE_OK:-}" && ! pb_in_list "$1" "${PB_MERGE_DENY:-}"; }

# pb_in_list <branch> "<patterns>": true when the branch matches one of the patterns.
pb_in_list() {
  local b="$1" p hit=1 noglob=0
  case "$-" in *f*) noglob=1 ;; esac
  set -f
  for p in $2; do
    # shellcheck disable=SC2254
    case "$b" in $p) hit=0; break ;; esac
  done
  [ "$noglob" = 1 ] || set +f
  return $hit
}
