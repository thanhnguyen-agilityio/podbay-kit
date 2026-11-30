#!/usr/bin/env bash
# Runs as root in the pb-ci container, then runs inner.sh as the unprivileged user pbci (Dockerfile, uid 1000).
# Pod Bay refuses on purpose to start Claude Code as root, so its tests must not run as root.
# Every run checks each cache volume for a file pbci does not own (an older pb-ci, or a docker run as root, wrote
# it) and gives the volume to pbci again. There is no stamp file: root never writes a file into a volume pbci controls.
# PBCI_VOLUMES exists so test-pb-ci.sh can run this without Docker.
set -u
u=pbci
{ uid="$(id -u "$u" 2>/dev/null)" && gid="$(id -g "$u" 2>/dev/null)"; } || { echo "PBCI setup fail 0 no-user:$u"; exit 1; }
command -v setpriv >/dev/null || { echo "PBCI setup fail 0 no-setpriv"; exit 1; }
n=0
for v in ${PBCI_VOLUMES:-/target /usr/local/cargo/registry /usr/local/cargo/git}; do
  [ -n "$(find "$v" -xdev ! -uid "$uid" -print -quit 2>/dev/null)" ] || continue
  echo "=== volumes: $v has files pbci does not own (older pb-ci or a run as root); giving it to $u (a big cache takes a minute)"
  # -h with -R: symlinks are changed themselves and never followed.
  chown -R -h "$uid:$gid" "$v" || { echo "PBCI setup fail 0 chown:$v"; exit 1; }
  n=$((n + 1))
done
echo "PBCI volumes info 0 migrated=$n"
exec setpriv --reuid="$uid" --regid="$gid" --init-groups --no-new-privs env HOME="/home/$u" USER="$u" bash "$(dirname "$0")/inner.sh"
