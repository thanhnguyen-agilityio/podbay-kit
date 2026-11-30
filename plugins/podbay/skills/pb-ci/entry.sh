#!/usr/bin/env bash
# Runs as root in the pb-ci container, then runs inner.sh as the unprivileged user pbci (Dockerfile, uid 1000).
# Pod Bay refuses on purpose to start Claude Code as root, so its tests must not run as root.
# Every run checks each cache volume for a file pbci does not own (an older pb-ci, or a docker run as root, wrote
# it) and gives the volume to pbci again. There is no stamp file: root never writes a file into a volume pbci controls.
# Every failure here prints a "PBCI setup fail" line and exits 1, so the summary says setup=fail(<reason>).
# PBCI_ENTRY_TEST=1 lets test-pb-ci.sh set the volumes (PBCI_VOLUMES) and the checkout (PBCI_SRC) without Docker.
set -u
u=pbci; vols="/target /usr/local/cargo/registry /usr/local/cargo/git"; src=/src
if [ "${PBCI_ENTRY_TEST:-}" = 1 ]; then vols="$PBCI_VOLUMES"; src="$PBCI_SRC"; fi
fail() { echo "PBCI setup fail 0 $1"; exit 1; }
{ uid="$(id -u "$u" 2>/dev/null)" && gid="$(id -g "$u" 2>/dev/null)"; } || fail "no-user:$u"
[ "$uid" != 0 ] && [ "$gid" != 0 ] || fail pbci-is-root
# setpriv comes from util-linux, which Debian marks Essential, so the base image has it (not named in the Dockerfile:
# any Dockerfile edit changes the image tag and rebuilds the image on every machine).
command -v setpriv >/dev/null || fail no-setpriv
# Trial runs with the same flags as the final exec, so a failure there is named here and not hidden as build=fail.
setpriv --reuid="$uid" --regid="$gid" --init-groups --no-new-privs true || fail setpriv
setpriv --reuid="$uid" --regid="$gid" --init-groups --no-new-privs test -r "$src/Cargo.toml" || fail "src-unreadable-by-uid-$uid"
setpriv --reuid="$uid" --regid="$gid" --init-groups --no-new-privs git -C "$src" rev-parse HEAD >/dev/null 2>&1 || fail "git-unreadable-by-uid-$uid"
n=0; t0=$SECONDS
for v in $vols; do
  [ -d "$v" ] || fail "no-volume:$v"
  # Walks the whole volume until the first file pbci does not own: a few seconds on a warm cache (time in the PBCI line).
  [ -n "$(find "$v" -xdev \( ! -uid "$uid" -o ! -gid "$gid" \) -print -quit)" ] || continue
  echo "=== volumes: $v has files pbci does not own (older pb-ci or a run as root); giving it to $u (a big cache takes a minute)"
  # -h with -R: symlinks are changed themselves and never followed.
  chown -R -h "$uid:$gid" "$v" || fail "chown:$v"
  n=$((n + 1))
done
echo "PBCI volumes info $((SECONDS - t0)) migrated=$n"
exec setpriv --reuid="$uid" --regid="$gid" --init-groups --no-new-privs env HOME="/home/$u" USER="$u" bash "$(dirname "$0")/inner.sh"
