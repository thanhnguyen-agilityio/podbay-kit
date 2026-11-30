#!/usr/bin/env bash
# Runs as root in the pb-ci container, then runs inner.sh as the unprivileged user pbci (Dockerfile, uid 1000).
# Pod Bay refuses on purpose to start Claude Code as root, so its tests must not run as root.
# Volumes written by root (pb-ci before 0.12.3) are given to pbci once; a stamp file marks a volume as done.
# PBCI_VOLUMES exists so test-pb-ci.sh can run this without Docker.
set -u
u=pbci
uid="$(id -u "$u")" gid="$(id -g "$u")" || { echo "PBCI build fail 0 no-user:$u"; exit 1; }
for v in ${PBCI_VOLUMES:-/target /usr/local/cargo/registry /usr/local/cargo/git}; do
  [ -e "$v/.pbci-owner" ] && continue
  echo "=== volumes: $v was written by root (older pb-ci) or is new; giving it to $u once (a big cache takes a minute)"
  chown -R "$uid:$gid" "$v" || { echo "PBCI build fail 0 chown:$v"; exit 1; }
  : > "$v/.pbci-owner"; chown "$uid:$gid" "$v/.pbci-owner"
done
exec setpriv --reuid="$uid" --regid="$gid" --init-groups env HOME="/home/$u" USER="$u" bash "$(dirname "$0")/inner.sh"
