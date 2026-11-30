#!/bin/bash
# pb-review-rounds.sh: prints the isolated-review round limit, the setting review.max_rounds (contract, Isolated review, "Rounds").
# Set it as env PB_REVIEW_MAX_ROUNDS in ~/.claude/settings.json (every project) or a checkout's .claude/settings.local.json
# (that project), like the kit's other PB_* settings. Default 2. A bad value (not a whole number from 1 to 20) never stops
# a review: it prints a warning on stderr and the default 2.
v="${PB_REVIEW_MAX_ROUNDS:-}"
if [ -z "$v" ]; then echo 2; exit 0; fi
case "$v" in
  *[!0-9]*) ;;
  *) if [ "${#v}" -le 2 ] && [ "$((10#$v))" -ge 1 ] && [ "$((10#$v))" -le 20 ]; then echo "$((10#$v))"; exit 0; fi ;;
esac
echo "pb-review-rounds: PB_REVIEW_MAX_ROUNDS='$v' is not a whole number from 1 to 20; using 2 (review.max_rounds default)." >&2
echo 2
