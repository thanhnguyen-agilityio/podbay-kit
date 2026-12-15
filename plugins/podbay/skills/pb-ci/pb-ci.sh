#!/usr/bin/env bash
# Local CI for Pod Bay in Docker (GitLab has no runner). Linux only: macOS-only code is not covered.
# Usage: pb-ci.sh <podbay checkout> [--skip-mesh | --mesh | --full] [--base <ref>]   (base default: origin/develop)
# Exit: 0 all gates pass, 1 a gate failed or the setup before the gates failed (setup=fail(<reason>), entry.sh), 2 dirty checkout, 3 layout changed, 4 no Docker or the image build failed or timed out.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
usage() { echo "usage: pb-ci.sh <podbay checkout> [--skip-mesh | --mesh | --full] [--base <ref>]"; exit 64; }
[ $# -ge 1 ] || usage
checkout="$(git -C "$1" rev-parse --show-toplevel)"; shift
skip_mesh=0; force_mesh=0; full=0; base_ref=origin/develop; base_given=0
while [ $# -gt 0 ]; do
  case "$1" in
    --skip-mesh) skip_mesh=1 ;;
    --mesh) force_mesh=1 ;;
    --full) full=1 ;;
    --base) [ $# -ge 2 ] || usage; base_ref="$2"; base_given=1; shift ;;
    *) usage ;;
  esac
  shift
done
[ $((skip_mesh + force_mesh + full)) -le 1 ] || usage

if [ -n "$(git -C "$checkout" status --porcelain -- . ':(exclude).podbay')" ]; then
  echo "pb-ci: $checkout has uncommitted changes. Commit or stash them, so the result matches a commit."
  exit 2
fi
sha="$(git -C "$checkout" rev-parse --short=12 HEAD)"
full_sha="$(git -C "$checkout" rev-parse HEAD)"
# One shared target volume. Every checkout is mounted at /src and cargo decides rebuilds by
# file mtime, so inner.sh cleans the podbay crate when the checkout or commit changes.
target_vol="pb-ci-target"
. "$here/scope.sh"
if [ "$full" = 1 ] && [ "$base_given" = 0 ]; then
  tag="$(release_tag "$checkout")"
  if [ -n "$tag" ]; then base_ref="$tag"; echo "pb-ci: --full: the waits check and the loop compare with the last release tag $tag"; fi
fi
base="$(merge_base "$checkout" "$base_ref")"
[ -n "$base" ] || echo "pb-ci: no merge base with $base_ref (fetch it, or pass --base <ref>); mesh runs, the waits check and the loop are skipped"
bash "$here/layout.sh" "$checkout" || exit 3
bash "$here/docker-up.sh" || exit 4

image="pb-ci:$(shasum -a 256 "$here/Dockerfile" | cut -c1-12)"
if ! docker image inspect "$image" >/dev/null 2>&1; then
  # Build with a docker-driver builder: a selected docker-container builder can be inactive (build
  # hangs) and does not load the image into the local store. Prefer desktop-linux, else default.
  builder=default
  docker buildx inspect desktop-linux >/dev/null 2>&1 && builder=desktop-linux
  limit="${PBCI_BUILD_TIMEOUT:-1200}"
  # The base image is public, so build without the credential helper: docker-credential-desktop
  # hangs when the macOS keychain is locked (ssh or tmux sessions), and the build waits forever.
  cfg="$(mktemp -d)"; trap 'rm -rf "$cfg"' EXIT
  for d in contexts cli-plugins buildx; do [ -e "$HOME/.docker/$d" ] && ln -s "$HOME/.docker/$d" "$cfg/$d"; done
  printf '{"currentContext":"%s"}\n' "$(docker context show 2>/dev/null || echo default)" > "$cfg/config.json"
  echo "pb-ci: building image $image with builder $builder (first run or Dockerfile changed; up to ${limit}s)"
  DOCKER_CONFIG="$cfg" BUILDX_BUILDER="$builder" docker build -q -t "$image" "$here" >/dev/null &
  bpid=$!; waited=0
  while kill -0 "$bpid" 2>/dev/null; do
    if [ "$waited" -ge "$limit" ]; then
      kill "$bpid" 2>/dev/null
      echo "pb-ci: the image build did not finish in ${limit}s (builder $builder). Check Docker Desktop, 'docker buildx ls' and the network to Docker Hub, then rerun. PBCI_BUILD_TIMEOUT=<seconds> changes the limit."
      exit 4
    fi
    sleep 5; waited=$((waited + 5))
  done
  wait "$bpid" || { echo "pb-ci: the image build failed (builder $builder). Run: BUILDX_BUILDER=$builder docker build -t $image <pb-ci skill folder> to see why."; exit 4; }
fi

# A git worktree's .git is a file that points into the main repo's git folder. Mount that folder
# read-only at the same path, so git inside the container (inner.sh, build.rs) can read the commit.
git_mount=()
common="$(git -C "$checkout" rev-parse --path-format=absolute --git-common-dir)"
if [ "$common" != "$checkout/.git" ]; then
  [ -d "$common" ] || { echo "pb-ci: cannot find the git folder $common for this worktree."; exit 2; }
  git_mount=(-v "$common":"$common":ro)
fi

mkdir -p "$checkout/.podbay/ci"
log="$checkout/.podbay/ci/$sha.log"
t0=$SECONDS
set +e
# The container starts as root only for entry.sh, which hands the cache volumes to the user pbci and
# runs inner.sh as pbci: Pod Bay refuses to start Claude Code as root, so tests must not run as root.
docker run --rm \
  -v "$checkout":/src:ro -v "$here":/ci:ro ${git_mount[@]+"${git_mount[@]}"} \
  -v "$target_vol":/target -v pb-ci-cargo-registry:/usr/local/cargo/registry -v pb-ci-cargo-git:/usr/local/cargo/git \
  -e SKIP_MESH="$skip_mesh" -e PBCI_MESH="$force_mesh" -e PBCI_FULL="$full" -e PBCI_BASE="$base" \
  -e PBCI_LOOP_RUNS="${PBCI_LOOP_RUNS:-10}" -e PBCI_LOOP_SECONDS="${PBCI_LOOP_SECONDS:-1200}" -e PBCI_SHA="$full_sha" -e PBCI_CHECKOUT="$checkout" -e PBCI_TARGET="$target_vol" "$image" bash /ci/entry.sh >"$log" 2>&1
rc=$?
set -e

summary="pb-ci $sha"
while read -r _ name result secs rest; do summary+=" $name=$result${rest:+($rest)}"; done < <(grep '^PBCI ' "$log")
summary+=" total=$((SECONDS - t0))s log=.podbay/ci/$sha.log"
echo "$summary" | tee -a "$log"
[ $rc -eq 0 ] || exit 1
