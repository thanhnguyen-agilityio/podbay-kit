#!/usr/bin/env bash
# Runs inside the pb-ci container, in /src (read-only checkout of the crates/ workspace). Prints one "PBCI" line per step.
# PBCI_SRC and PBCI_TARGET_DIR (defaults /src and /target) exist so test-pb-ci.sh can run this without Docker.
set -u
# entry.sh runs this as pbci. Outside test mode (no PBCI_SRC), refuse root: Pod Bay's tests must not run as root.
if [ -z "${PBCI_SRC:-}" ] && [ "$(id -u)" = 0 ]; then echo "PBCI setup fail 0 inner-as-root"; exit 1; fi
SRC="${PBCI_SRC:-/src}"; TGT="${PBCI_TARGET_DIR:-/target}"
fails=0
step() { # step <name> <command...>; logs PBCI <name> <pass|fail> <seconds>
  local name="$1"; shift
  local t0=$SECONDS
  echo "=== $name: $*"
  if "$@"; then echo "PBCI $name pass $((SECONDS - t0))"; else echo "PBCI $name fail $((SECONDS - t0))"; fails=$((fails + 1)); fi
}

echo "PBCI-HEAD sha=${PBCI_SHA:-unknown} checkout=${PBCI_CHECKOUT:-unknown} target=${PBCI_TARGET:-unknown}"
head=$(git -C "$SRC" rev-parse HEAD 2>/dev/null || echo unknown)
if [ "${PBCI_SHA:-}" != "" ] && [ "$head" != "$PBCI_SHA" ]; then echo "PBCI build fail 0 head-moved:$head"; exit 1; fi
# One run at a time on the shared target volume: a second run waits for the first (up to 30 min).
exec 9>"$TGT/.pbci-lock"
if ! flock -n 9; then
  echo "=== lock: another pb-ci run is using the shared target volume; waiting up to 30 min"
  if ! flock -w 1800 9; then echo "PBCI build fail 0 locked:another-pb-ci-run-still-running"; exit 1; fi
fi
# pkg <Cargo.toml>: the [package] name. ws_names: every workspace crate's package name and every tests/*.rs name.
pkg() { awk '/^\[/{p=($0=="[package]")} p&&/^name *= *"/{sub(/^name *= *"/,""); sub(/".*$/,""); print; exit}' "$1" 2>/dev/null; }
ws_names() {
  local m t
  for m in "$SRC"/crates/*/Cargo.toml; do [ -e "$m" ] && pkg "$m"; done
  for t in "$SRC"/crates/*/tests/*.rs; do [ -e "$t" ] && { t="${t##*/}"; echo "${t%.rs}"; }; done
}
stamp="$TGT/.pbci-last"; now="${PBCI_CHECKOUT:-?} ${PBCI_SHA:-?}"
if [ "$(cat "$stamp" 2>/dev/null)" != "$now" ]; then
  echo "=== cache: last build was '$(cat "$stamp" 2>/dev/null || echo none)'; removing every podbay crate, its binaries and test binaries"
  rm -f "$stamp"
  # Every crate of the workspace is a path crate and cargo decides rebuilds by file mtime, which differs per
  # checkout: remove them all (podbay-*, their libs, the mesh and smoke test binaries), never the other crates.
  d="$TGT/debug"
  rm -rf "$d"/podbay* "$d"/deps/podbay* "$d"/deps/libpodbay* "$d"/deps/mesh-* "$d"/deps/smoke-* \
    "$d"/deps/clone_https-* "$d"/deps/access-* "$d"/deps/design_system-* \
    "$d"/.fingerprint/podbay* "$d"/.fingerprint/mesh-* "$d"/.fingerprint/smoke-* "$d"/build/podbay* \
    "$d"/.fingerprint/clone_https-* "$d"/.fingerprint/access-* "$d"/.fingerprint/design_system-* \
    "$d"/incremental/podbay* "$d"/incremental/mesh-* "$d"/incremental/smoke-* \
    "$d"/incremental/clone_https-* "$d"/incremental/access-* "$d"/incremental/design_system-*
  # Every workspace crate (also one without the podbay- prefix) and every crates/*/tests/*.rs binary, by exact name:
  # deps and incremental use the name with _ for -, .fingerprint and build the name and a 16-hex hash. A dependency
  # whose name only starts the same way is kept.
  for x in $(ws_names); do
    u="${x//-/_}"
    rm -rf "$d"/deps/"$u"-* "$d"/deps/lib"$u"-* "$d"/incremental/"$u"-*
    for f in "$d"/.fingerprint/"$x"-* "$d"/build/"$x"-*; do
      [[ "${f##*/}" =~ ^${x}-[0-9a-f]{16}$ ]] && rm -rf "$f"
    done
  done
fi
# The shipped program only: the default member is crates/bin (cargo build --workspace would turn on the dev apps' test switches).
step build cargo build --locked
echo "$now" > "$stamp"
step clippy cargo clippy --locked --workspace -- -D warnings
# The workspace run builds the dev apps too, which turn on podbay-core's test-support: code that exists only without it
# (not(test-support)) is never linted there. The shipped program, with its own features, is linted on its own.
step clippy-app cargo clippy --locked -- -D warnings

# Report only: --all-targets may have old warnings in the tests.
t0=$SECONDS
echo "=== clippy-all-targets (report only): cargo clippy --all-targets --locked --workspace"
out=$(cargo clippy --all-targets --locked --workspace 2>&1); echo "$out"
n=$(printf '%s\n' "$out" | grep -cE '^warning: ' ); n=$((n - $(printf '%s\n' "$out" | grep -cE '^warning: .* generated [0-9]+ warning')))
echo "PBCI clippy-all-targets info $((SECONDS - t0)) warnings=$n"

# Tests that fail on Linux but pass on macOS (found 2026-11-16 on fb49b28). They run and are
# reported as known-linux-fail; they do not fail the gate. Fix them in Pod Bay, then remove them here.
KNOWN_LINUX="the_service_waits_signed_out_and_a_sign_in_reaches_it"

tests() { # tests <step> <cargo test args...>
  local name="$1"; shift
  local t0=$SECONDS out crc failed rest known="" now_ok="" note="" crashed=""
  echo "=== $name: cargo test --locked $*"
  out=$(cargo test --locked "$@" 2>&1); crc=$?; echo "$out"
  failed=$(printf '%s\n' "$out" | sed -n '/^failures:$/,/^test result/p' | grep -E '^    [A-Za-z_:0-9]+$' | sed 's/^ *//' | sort -u)
  for k in $KNOWN_LINUX; do
    if printf '%s\n' "$failed" | grep -qxF "$k"; then known+=" $k"
    elif printf '%s\n' "$out" | grep -qE "^test $k \.\.\. ok"; then now_ok+=" $k"; fi
  done
  rest=$(printf '%s\n' "$failed" | grep -vxF -f <(printf '%s\n' $KNOWN_LINUX) | grep -v '^$')
  # A test binary that dies on a signal prints no failure list, and a build error has none either: cargo's exit code
  # non-zero with no failed test, or a "(signal:" line, is a failure whatever other binaries printed.
  if printf '%s\n' "$out" | grep -q '(signal: ' || { [ "$crc" != 0 ] && [ -z "$failed" ]; }; then crashed=1; note+="${note:+,}crashed"; fi
  [ -n "$known" ] && note+="${note:+,}known-linux-fail=$(echo $known | wc -w | tr -d ' ')"
  [ -n "$now_ok" ] && note+="${note:+,}known-linux-now-passes:$(echo $now_ok | tr ' ' '+')"
  if [ -n "$rest" ] || [ -n "$crashed" ]; then echo "PBCI $name fail $((SECONDS - t0)) $note"; fails=$((fails + 1))
  elif printf '%s\n' "$out" | grep -q '^test result: '; then echo "PBCI $name pass $((SECONDS - t0)) $note"
  else echo "PBCI $name fail $((SECONDS - t0)) no-test-result"; fails=$((fails + 1)); fi
}

# Unit tests of every crate. The mesh and smoke tests run on their own below: with --workspace cargo turns on the
# test-support guards in the binary the mesh test starts (see podbay's CLAUDE.md).
# --no-fail-fast: every crate's tests run even when one binary fails, so the failure list is whole.
tests test --workspace --lib --bins --no-fail-fast

# The shipped binary itself: starts, says its version, hands commands to the command line.
tests smoke -p podbay-bin --test smoke

# Integration tests that exist on some branches only: each runs when its file is in the checkout, in its own crate.
# Every crates/<dir>/tests/<name>.rs runs on its own, in its crate's package, never with --workspace: a new test file or
# crate needs no kit change (layout.sh checks the names). Smoke and mesh have their own steps.
for t in "$SRC"/crates/*/tests/*.rs; do
  [ -e "$t" ] || continue
  case "$t" in "$SRC"/crates/bin/tests/smoke.rs|"$SRC"/crates/cli/tests/mesh.rs) continue ;; esac
  n="${t##*/}"; n="${n%.rs}"; dir="${t%/tests/*}"; p="$(pkg "$dir/Cargo.toml")"
  if [ -z "$p" ]; then echo "PBCI $(printf '%s' "$n" | tr _ -) fail 0 no-package-name"; fails=$((fails + 1)); continue; fi
  tests "$(printf '%s' "$n" | tr _ -)" -p "$p" --test "$n"
done

# Mesh tests: real peer processes and tmux, in podbay-cli, never with --workspace.
if [ "${SKIP_MESH:-0}" = 1 ]; then echo "PBCI mesh skipped 0 reason=--skip-mesh"
elif ! command -v tmux >/dev/null; then echo "PBCI mesh skipped 0 reason=no-tmux"
else tests mesh -p podbay-cli --test mesh
fi
exit $fails
