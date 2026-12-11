#!/usr/bin/env bash
# Tests pb-ci's layout check (skills/pb-ci/layout.sh) and its in-container steps (skills/pb-ci/inner.sh)
# against a small fake Pod Bay workspace. No Docker, no real cargo: inner.sh runs with a fake `cargo`
# that records its command lines, and fake `flock` and `tmux`.
# Usage: test-pb-ci.sh [scratch-dir]   (default: a fresh mktemp dir, removed afterwards)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SK="$HERE/../skills/pb-ci"
if [ -n "${1:-}" ]; then D="$1"; mkdir -p "$D"; else D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT; fi
pass=0; fail=0
ok()  { pass=$((pass+1)); printf 'ok    %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL  %s\n' "$1"; }

# ---- the fake checkout: the crates/ workspace layout --------------------------------------------------------
mkfix() { # mkfix <dir>
  local d="$1"; rm -rf "$d"; mkdir -p "$d/crates/bin/src" "$d/crates/bin/tests" "$d/crates/cli/tests" "$d/crates/core" "$d/crates/ui/src/ui"
  cat > "$d/Cargo.toml" <<'EOF'
[workspace]
members = ["crates/*"]
default-members = ["crates/bin"]
resolver = "3"

[workspace.package]
edition = "2024"

[workspace.dependencies]
eframe = { version = "0.37.0", default-features = false, features = ["glow", "default_fonts", "accesskit", "x11", "wayland", "clipboard", "links"] }
egui_kittest = { version = "0.37.0", features = ["wgpu", "snapshot"] }
EOF
  : > "$d/Cargo.lock"
  printf '[package]\nname = "podbay-core"\n' > "$d/crates/core/Cargo.toml"
  printf '[package]\nname = "podbay-bin"\n[[bin]]\nname = "podbay"\npath = "src/main.rs"\n' > "$d/crates/bin/Cargo.toml"
  printf '[package]\nname = "podbay-cli"\n' > "$d/crates/cli/Cargo.toml"
  printf 'fn main() {}\n' > "$d/crates/bin/src/main.rs"
  printf 'fn main() {}\n' > "$d/crates/bin/build.rs"
  printf '#[test] fn s() {}\n' > "$d/crates/bin/tests/smoke.rs"
  printf '#[test] fn m() {}\n' > "$d/crates/cli/tests/mesh.rs"
  printf 'fn main() { let _ = std::env::var("PODBAY_ENV"); }\n' > "$d/crates/core/build.rs"
  printf '// ui tests\n' > "$d/crates/ui/src/ui/tests.rs"
}
layout() { bash "$SK/layout.sh" "$1" >"$D/lo" 2>&1; echo $?; }
# expect <label> <want exit> <fixture dir> [regex the output must match]
expect() {
  local label="$1" want="$2" dir="$3" re="${4:-}" got
  got="$(layout "$dir")"
  if [ "$got" = "$want" ] && { [ -z "$re" ] || grep -Eq -- "$re" "$D/lo"; }; then ok "$label"; else bad "$label (exit $got, want $want; $(head -c 200 "$D/lo" | tr '\n' ' '))"; fi
}

F="$D/fix"
mkfix "$F";                                   expect "layout: the crates/ workspace passes" 0 "$F"
mkfix "$F"; rm -rf "$F/crates" "$F/Cargo.toml"
mkdir -p "$F/src/ui" "$F/tests"; printf '[package]\nname = "podbay"\nedition = "2024"\n' > "$F/Cargo.toml"
printf 'fn main() {}\n' > "$F/src/main.rs"; : > "$F/build.rs"; : > "$F/tests/mesh.rs"; : > "$F/src/ui/tests.rs"
expect "layout: the old single-crate layout exits 3 and says so" 3 "$F" 'single.crate|\[workspace\]'
[ "$(wc -l < "$D/lo" | tr -d ' ')" -le 3 ] && ok "layout: the old layout gets a short message, not a list of missing files" || bad "layout: the old layout message is $(wc -l < "$D/lo") lines"
mkfix "$F"; rm "$F/crates/cli/tests/mesh.rs";            expect "layout: mesh test moved away" 3 "$F" 'missing crates/cli/tests/mesh\.rs'
mkfix "$F"; rm "$F/crates/bin/tests/smoke.rs";           expect "layout: smoke test gone" 3 "$F" 'missing crates/bin/tests/smoke\.rs'
mkfix "$F"; rm "$F/crates/core/build.rs";                expect "layout: core build.rs gone" 3 "$F" 'missing crates/core/build\.rs'
mkfix "$F"; : > "$F/rust-toolchain.toml";                expect "layout: a rust-toolchain file appears" 3 "$F" 'rust-toolchain'
mkfix "$F"; printf 'rust-version = "1.90"\n' >> "$F/Cargo.toml"; expect "layout: rust-version appears" 3 "$F" 'rust-version'
mkfix "$F"; sed -i.bak 's#default-members = \["crates/bin"\]#default-members = ["crates/bin", "crates/ui"]#' "$F/Cargo.toml"; expect "layout: default-members changed" 3 "$F" 'default-members'
mkfix "$F"; sed -i.bak 's#members = \["crates/\*"\]#members = ["crates/bin", "crates/cli"]#' "$F/Cargo.toml"; expect "layout: members no longer crates/*" 3 "$F" 'members'
mkfix "$F"; sed -i.bak 's/podbay-cli/podbay-commandline/' "$F/crates/cli/Cargo.toml"; expect "layout: podbay-cli renamed" 3 "$F" 'podbay-cli'
mkfix "$F"; sed -i.bak 's/podbay-bin/podbay-app/' "$F/crates/bin/Cargo.toml";     expect "layout: podbay-bin renamed" 3 "$F" 'podbay-bin'
mkfix "$F"; sed -i.bak 's/"glow", //' "$F/Cargo.toml";   expect "layout: eframe features changed" 3 "$F" 'eframe|glow'
mkfix "$F"; sed -i.bak 's/edition = "2024"/edition = "2021"/' "$F/Cargo.toml"; expect "layout: edition changed" 3 "$F" 'edition'
mkfix "$F"; mkdir -p "$F/src"; : > "$F/src/lib.rs"; expect "layout: a root src/ crate comes back" 3 "$F" 'src'

crate() { # crate <fixture> <dir> <package name>: a crate folder with its Cargo.toml
  mkdir -p "$1/crates/$2/tests"; printf '[package]\nname = "%s"\nversion = "0.1.0"\n' "$3" > "$1/crates/$2/Cargo.toml"; }
mkfix "$F"; mkdir -p "$F/crates/core/tests"; : > "$F/crates/core/tests/new_one.rs"
expect "layout: a new core integration test file is allowed (inner.sh runs every crates/*/tests/*.rs)" 0 "$F"
mkfix "$F"; crate "$F" harness podbay-harness; : > "$F/crates/harness/tests/new_one.rs"
expect "layout: a new integration test file in another crate is allowed" 0 "$F"
mkfix "$F"; crate "$F" craftpad craftpad; : > "$F/crates/craftpad/tests/launch.rs"
expect "layout: a new crate with its own package name and a test is allowed (develop's craftpad)" 0 "$F"
# The known-crate list: a crate folder not on it stops pb-ci (its system libraries may be missing from the image).
mkfix "$F"; crate "$F" newbie podbay-newbie
expect "layout: an unknown new crate stops pb-ci" 3 "$F" 'new crate crates/newbie'
mkfix "$F"; crate "$F" newbie podbay-newbie; : > "$F/crates/newbie/tests/t.rs"
expect "layout: the message says to add it to the known-crate list and check the Dockerfile" 3 "$F" 'KNOWN_CRATES.*Dockerfile'
mkfix "$F"; for c in console craftpad design egui-ext gallery harness model prototype service sink; do crate "$F" "$c" "podbay-$c"; done
expect "layout: every crate on main and develop today is known" 0 "$F"
mkfix "$F"; mkdir -p "$F/crates/net/tests"; : > "$F/crates/net/tests/peer.rs"
expect "layout: a test in a crate folder with no Cargo.toml (moved or missing)" 3 "$F" 'crates/net'
mkfix "$F"; crate "$F" net podbay-net; printf '[lib]\nname = "x"\n' > "$F/crates/net/Cargo.toml"; : > "$F/crates/net/tests/peer.rs"
expect "layout: a test in a crate whose Cargo.toml has no [package] name" 3 "$F" 'crates/net'
mkfix "$F"; crate "$F" harness podbay-harness; crate "$F" ui podbay-ui; : > "$F/crates/harness/tests/launch.rs"; : > "$F/crates/ui/tests/launch.rs"
expect "layout: the same test name in two crates (one step name each)" 3 "$F" 'launch'
mkfix "$F"; mkdir -p "$F/crates/core/tests"; : > "$F/crates/core/tests/bad-name.rs"
expect "layout: a test file whose name is not a test target name" 3 "$F" 'bad-name\.rs'
mkfix "$F"; mkdir -p "$F/crates/core/tests"; : > "$F/crates/core/tests/log.rs"; printf '[[package]]\nname = "log"\nversion = "0.4.0"\n' > "$F/Cargo.lock"
expect "layout: a test named like a Cargo.lock package (its cleanup would hit that crate)" 3 "$F" 'log\.rs'
mkfix "$F"; mkdir -p "$F/crates/core/tests"; : > "$F/crates/core/tests/tokio_util.rs"; printf '[[package]]\nname = "tokio-util"\n' > "$F/Cargo.lock"
expect "layout: a test named like a hyphenated package" 3 "$F" 'tokio_util\.rs'
mkfix "$F"; mkdir -p "$F/crates/core/tests"; : > "$F/crates/core/tests/smoke.rs"
expect "layout: a test named like a pb-ci step" 3 "$F" 'smoke\.rs'
mkfix "$F"; mkdir -p "$F/crates/core/tests"; : > "$F/crates/core/tests/setup.rs"
expect "layout: a test named setup (the PBCI setup marker)" 3 "$F" 'setup\.rs'
mkfix "$F"; mkdir -p "$F/crates/core/tests"; : > "$F/crates/core/tests/foo.rs"; printf '[[package]]\nname = "foo-bar"\n' > "$F/Cargo.lock"
expect "layout: a test whose name only starts a package name is allowed (the cleanup matches exact names)" 0 "$F"
mkfix "$F"; mkdir -p "$F/crates/core/tests"; : > "$F/crates/core/tests/pull_https.rs"; printf '[[package]]\nname = "pull"\n[[package]]\nname = "https-x"\n' > "$F/Cargo.lock"
expect "layout: other package names do not block a test" 0 "$F"
mkfix "$F"; mkdir -p "$F/crates/core/tests/peer"; : > "$F/crates/core/tests/peer/main.rs"
expect "layout: a directory test (tests/<name>/main.rs) nobody runs" 3 "$F" 'test folder crates/core/tests/peer'
mkfix "$F"; crate "$F" harness podbay-harness; crate "$F" ui podbay-ui; for f in core/tests/clone_https harness/tests/access ui/tests/design_system; do mkdir -p "$F/crates/${f%/*}"; : > "$F/crates/$f.rs"; done
expect "layout: the clone_https, access and design_system test files are allowed" 0 "$F"
mkfix "$F"; mkdir -p "$F/crates/core/tests/fixtures"; : > "$F/crates/core/tests/fixtures/x.txt"; expect "layout: test fixtures are not test files" 0 "$F"
mkfix "$F"; rm "$F/crates/bin/build.rs";       expect "layout: bin build.rs gone" 3 "$F" 'missing crates/bin/build\.rs'
mkfix "$F"; rm "$F/Cargo.lock";                expect "layout: Cargo.lock gone" 3 "$F" 'missing Cargo\.lock'
mkfix "$F"; sed -i.bak 's/name = "podbay"/name = "pod"/' "$F/crates/bin/Cargo.toml"; expect "layout: the binary is no longer called podbay" 3 "$F" 'name = "podbay"'

# ---- inner.sh with a fake cargo -----------------------------------------------------------------------------
BIN="$D/bin"; mkdir -p "$BIN"
cat > "$BIN/cargo" <<'EOF'
#!/bin/bash
# Records every call. FAKE_FAIL=<substring of the command> makes a test call fail with a failure list.
echo "cargo $*" >> "$FAKE_LOG"
case "$1" in
  test)
    if [ -n "${FAKE_FAIL:-}" ] && [[ "$*" == *"$FAKE_FAIL"* ]]; then
      printf 'running 2 tests\ntest %s ... FAILED\n\nfailures:\n    %s\n\ntest result: FAILED. 1 passed; 1 failed\n' "$FAKE_FAIL_TEST" "$FAKE_FAIL_TEST"
      exit 101
    fi
    if [ -n "${FAKE_CRASH:-}" ] && [[ "$*" == *"$FAKE_CRASH"* ]]; then
      printf 'test result: ok. 5 passed; 0 failed\nerror: test failed, to rerun pass `-p podbay-design --lib`\n\nCaused by:\n  process didn'"'"'t exit successfully: `/target/debug/deps/podbay_design-abc` (signal: 11, SIGSEGV: invalid memory reference)\n'
      exit 101
    fi
    if [ -n "${FAKE_EXIT:-}" ] && [[ "$*" == *"$FAKE_EXIT"* ]]; then printf 'test result: ok. 5 passed; 0 failed\nerror: could not compile `podbay-ui` (lib test)\n'; exit 101; fi
    echo "test result: ok. 3 passed; 0 failed" ;;
esac
exit 0
EOF
printf '#!/bin/bash\nexit 0\n' > "$BIN/flock"; printf '#!/bin/bash\nexit 0\n' > "$BIN/tmux"
chmod +x "$BIN/cargo" "$BIN/flock" "$BIN/tmux"

gitfix() { # gitfix <dir>: the fixture as a one-commit git repo (inner.sh checks that HEAD is PBCI_SHA)
  mkfix "$1"; git -C "$1" init -q && git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@t.invalid commit -q -m fixture
  git -C "$1" rev-parse HEAD
}
run_inner() { # run_inner [VAR=value ...]; fresh /src and /target stand-ins; output in $D/io, calls in $D/calls
  rm -rf "$D/src" "$D/tgt"; SHA="$(gitfix "$D/src")"; mkdir -p "$D/tgt/debug/deps" "$D/tgt/debug/.fingerprint" "$D/tgt/debug/build" "$D/tgt/debug/incremental"
  : > "$D/calls"
  ( cd "$D/src" && env PATH="$BIN:$PATH" FAKE_LOG="$D/calls" PBCI_SRC="$D/src" PBCI_TARGET_DIR="$D/tgt" PBCI_CHECKOUT=/co PBCI_SHA="$SHA" "$@" bash "$SK/inner.sh" ) >"$D/io" 2>&1
  echo $?
}
calls_have() { grep -qxF -- "cargo $1" "$D/calls"; }
want_call() { if calls_have "$2"; then ok "$1"; else bad "$1 (calls: $(tr '\n' '|' < "$D/calls"))"; fi; }
want_line() { if grep -Eq -- "$2" "$D/io"; then ok "$1"; else bad "$1 ($(grep '^PBCI' "$D/io" | tr '\n' '|'))"; fi; }

rc="$(run_inner)"
[ "$rc" = 0 ] && ok "inner: a clean run exits 0" || bad "inner: a clean run exits 0 (rc=$rc; $(tail -3 "$D/io" | tr '\n' '|'))"
want_call "inner: build is the shipped program (default member), no --workspace" "build --locked"
want_call "inner: clippy gate runs over the whole workspace" "clippy --locked --workspace -- -D warnings"
want_call "inner: clippy all-targets (report only) over the whole workspace" "clippy --all-targets --locked --workspace"
want_call "inner: unit tests across the workspace, every binary even after a failure" "test --locked --workspace --lib --bins --no-fail-fast"
want_call "inner: clippy of the shipped program with its own features (gate)" "clippy --locked -- -D warnings"
want_call "inner: the shipped binary's smoke test" "test --locked -p podbay-bin --test smoke"
want_call "inner: the mesh test alone, in podbay-cli" "test --locked -p podbay-cli --test mesh"
! grep -E 'mesh' "$D/calls" | grep -q -- '--workspace' && ok "inner: the mesh test never runs with --workspace" || bad "inner: the mesh test never runs with --workspace"
! grep -qE -- '^cargo test --locked --bins$|-p podbay( |$)|clean -p podbay ' "$D/calls" && ok "inner: no call of the old single-crate form" || bad "inner: old single-crate form still used"
for s in build clippy clippy-app test smoke mesh; do want_line "inner: PBCI $s pass" "^PBCI $s pass"; done
want_line "inner: clippy all-targets is info" "^PBCI clippy-all-targets info"

! grep -qE -- '--test (clone_https|access|design_system)$' "$D/calls" && ok "inner: no step for an integration test file the checkout lacks" || bad "inner: ran a test file the checkout lacks"
withint() { # withint <name...>: the fixture gets these files, in git; run_inner uses it as /src
  rm -rf "$D/src" "$D/tgt"; SHA="$(gitfix "$D/src")"; for f in "$@"; do mkdir -p "$D/src/crates/${f%/*}"; : > "$D/src/crates/$f.rs"
    c="${f%%/*}"; [ -e "$D/src/crates/$c/Cargo.toml" ] || { pk="podbay-$c"; [ "$c" = craftpad ] && pk=craftpad; printf '[package]\nname = "%s"\n' "$pk" > "$D/src/crates/$c/Cargo.toml"; }; done
  git -C "$D/src" add -A; git -C "$D/src" -c user.name=t -c user.email=t@t.invalid commit -q -m ints; SHA="$(git -C "$D/src" rev-parse HEAD)"
  mkdir -p "$D/tgt/debug/deps" "$D/tgt/debug/.fingerprint" "$D/tgt/debug/build" "$D/tgt/debug/incremental"; : > "$D/calls"
  ( cd "$D/src" && env PATH="$BIN:$PATH" FAKE_LOG="$D/calls" PBCI_SRC="$D/src" PBCI_TARGET_DIR="$D/tgt" PBCI_CHECKOUT=/co PBCI_SHA="$SHA" bash "$SK/inner.sh" ) >"$D/io" 2>&1
}
withint core/tests/clone_https harness/tests/access ui/tests/design_system >/dev/null 2>&1
want_call "inner: clone_https runs in podbay-core when the file exists" "test --locked -p podbay-core --test clone_https"
withint core/tests/clone_https core/tests/pull_https >/dev/null 2>&1
want_call "inner: every crates/core/tests/*.rs runs in podbay-core (pull_https, no kit change)" "test --locked -p podbay-core --test pull_https"
want_call "inner: clone_https still runs next to pull_https" "test --locked -p podbay-core --test clone_https"
want_line "inner: PBCI pull-https pass" "^PBCI pull-https pass"
! grep -E -- '--test (clone_https|pull_https)' "$D/calls" | grep -q -- '--workspace' && ok "inner: core test files never run with --workspace" || bad "inner: a core test file runs with --workspace"
withint craftpad/tests/launch >/dev/null 2>&1
want_call "inner: a new crate's test runs under its own package (-p craftpad)" "test --locked -p craftpad --test launch"
want_line "inner: PBCI launch pass" "^PBCI launch pass"
[ "$(grep -c -- '--test smoke$' "$D/calls")" = 1 ] && [ "$(grep -c -- '--test mesh$' "$D/calls")" = 1 ] && ok "inner: smoke and mesh run once each, in their own steps" || bad "inner: smoke or mesh ran more than once"
withint core/tests/clone_https harness/tests/access ui/tests/design_system >/dev/null 2>&1
want_call "inner: access runs in podbay-harness when the file exists" "test --locked -p podbay-harness --test access"
want_call "inner: design_system runs in podbay-ui when the file exists" "test --locked -p podbay-ui --test design_system"
for s in clone-https access design-system; do want_line "inner: PBCI $s pass" "^PBCI $s pass"; done
! grep -E -- '--test (clone_https|access|design_system)' "$D/calls" | grep -q -- '--workspace' && ok "inner: the new test files never run with --workspace" || bad "inner: a new test file runs with --workspace"

rc="$(run_inner FAKE_FAIL='clippy' FAKE_FAIL_TEST=x)"
[ "$rc" = 0 ] && ok "inner: a failing test name does not touch clippy" || bad "inner: clippy affected (rc=$rc)"
rc="$(run_inner SKIP_MESH=1)"
{ [ "$rc" = 0 ] && grep -q '^PBCI mesh skipped 0 reason=--skip-mesh' "$D/io" && ! grep -q 'mesh' "$D/calls"; } && ok "inner: --skip-mesh skips the mesh test" || bad "inner: --skip-mesh (rc=$rc)"

rc="$(run_inner FAKE_FAIL='--workspace --lib' FAKE_FAIL_TEST=ui::tests::broken)"
{ [ "$rc" != 0 ] && grep -q '^PBCI test fail' "$D/io"; } && ok "inner: a failing unit test fails the gate" || bad "inner: a failing unit test fails the gate (rc=$rc)"

rc="$(run_inner FAKE_FAIL='--test mesh' FAKE_FAIL_TEST=the_service_waits_signed_out_and_a_sign_in_reaches_it)"
{ [ "$rc" != 0 ] && grep -q '^PBCI mesh fail' "$D/io" && ! grep -q 'known-linux' "$D/io"; } && ok "inner: the sign-in mesh test passes on Linux now, so its failure fails the gate" || bad "inner: sign-in mesh test failure (rc=$rc; $(grep '^PBCI mesh' "$D/io"))"

rc="$(run_inner FAKE_FAIL='--test mesh' FAKE_FAIL_TEST=some_other_mesh_test)"
{ [ "$rc" != 0 ] && grep -q '^PBCI mesh fail' "$D/io"; } && ok "inner: another mesh failure fails the gate" || bad "inner: another mesh failure (rc=$rc)"

rc="$(run_inner FAKE_CRASH='--workspace --lib')"
{ [ "$rc" != 0 ] && grep -Eq '^PBCI test fail [0-9]+ .*crashed' "$D/io"; } && ok "inner: a test binary that crashes after others passed fails the gate" || bad "inner: a crashed test binary (rc=$rc; $(grep '^PBCI test' "$D/io"))"
rc="$(run_inner FAKE_EXIT='--workspace --lib')"
{ [ "$rc" != 0 ] && grep -q '^PBCI test fail' "$D/io"; } && ok "inner: a non-zero cargo exit with no failed test fails the gate" || bad "inner: non-zero cargo exit with no failed test (rc=$rc)"
rc="$(run_inner FAKE_CRASH='--test smoke')"
{ [ "$rc" != 0 ] && grep -q '^PBCI smoke fail' "$D/io"; } && ok "inner: a crashed smoke test fails the gate" || bad "inner: a crashed smoke test (rc=$rc)"

rc="$(run_inner FAKE_FAIL='--test mesh' FAKE_FAIL_TEST=an_answer_to_an_old_search_x)"
! grep -q 'rerunning it once' "$D/io" && ok "inner: the retired flaky-test retry is gone" || bad "inner: the flaky-test retry is still there"

# cache: when the checkout or commit differs from the last build, every podbay crate and test binary is removed
rm -rf "$D/src" "$D/tgt"; SHA="$(gitfix "$D/src")"; T="$D/tgt/debug"; mkdir -p "$T/deps" "$T/.fingerprint" "$T/build" "$T/incremental"
for f in podbay podbay.d deps/podbay_core-abc deps/libpodbay_ui-abc.rlib deps/mesh-abc deps/smoke-abc .fingerprint/podbay-core-1 build/podbay-core-2 incremental/podbay_ui-3 incremental/mesh-4; do mkdir -p "$(dirname "$T/$f")"; : > "$T/$f"; done
: > "$T/deps/serde-keep"; : > "$T/.fingerprint/serde-keep"; echo "/other oldsha" > "$D/tgt/.pbci-last"
( cd "$D/src" && env PATH="$BIN:$PATH" FAKE_LOG="$D/calls" PBCI_SRC="$D/src" PBCI_TARGET_DIR="$D/tgt" PBCI_CHECKOUT=/co PBCI_SHA="$SHA" SKIP_MESH=1 bash "$SK/inner.sh" ) >"$D/io" 2>&1
gone=1; for f in podbay podbay.d deps/podbay_core-abc deps/libpodbay_ui-abc.rlib deps/mesh-abc deps/smoke-abc .fingerprint/podbay-core-1 build/podbay-core-2 incremental/podbay_ui-3 incremental/mesh-4; do [ -e "$T/$f" ] && { gone=0; echo "  still there: $f"; }; done
[ $gone = 1 ] && ok "inner: a new checkout or commit removes every podbay crate, the binary and the test binaries" || bad "inner: stale podbay artifacts are kept"
{ [ -e "$T/deps/serde-keep" ] && [ -e "$T/.fingerprint/serde-keep" ]; } && ok "inner: other crates' artifacts are kept" || bad "inner: other crates' artifacts were removed"
[ "$(cat "$D/tgt/.pbci-last")" = "/co $SHA" ] && ok "inner: the last-build stamp is updated" || bad "inner: the last-build stamp is not updated"
# Every core test file's binaries are removed too, also one the kit does not name (pull_https).
rm -rf "$D/src" "$D/tgt"; SHA="$(gitfix "$D/src")"; mkdir -p "$D/src/crates/core/tests"; : > "$D/src/crates/core/tests/pull_https.rs"
git -C "$D/src" add -A; git -C "$D/src" -c user.name=t -c user.email=t@t.invalid commit -q -m pull; SHA="$(git -C "$D/src" rev-parse HEAD)"
T="$D/tgt/debug"; for f in deps/pull_https-0123456789abcdef .fingerprint/pull_https-0123456789abcdef incremental/pull_https-2; do mkdir -p "$(dirname "$T/$f")"; : > "$T/$f"; done
mkdir -p "$T/build"; echo "/other oldsha" > "$D/tgt/.pbci-last"
( cd "$D/src" && env PATH="$BIN:$PATH" FAKE_LOG="$D/calls" PBCI_SRC="$D/src" PBCI_TARGET_DIR="$D/tgt" PBCI_CHECKOUT=/co PBCI_SHA="$SHA" SKIP_MESH=1 bash "$SK/inner.sh" ) >"$D/io" 2>&1
gone=1; for f in deps/pull_https-0123456789abcdef .fingerprint/pull_https-0123456789abcdef incremental/pull_https-2; do [ -e "$T/$f" ] && { gone=0; echo "  still there: $f"; }; done
[ $gone = 1 ] && ok "inner: a new checkout removes the binaries of every core test file (pull_https)" || bad "inner: stale core test binaries are kept"
# A workspace crate without the podbay- prefix (craftpad) and its test binaries are removed too; a dependency whose name
# only starts the same way (craftpad-x) is kept.
rm -rf "$D/src" "$D/tgt"; SHA="$(gitfix "$D/src")"; mkdir -p "$D/src/crates/craftpad/tests"; printf '[package]\nname = "craftpad"\n' > "$D/src/crates/craftpad/Cargo.toml"; : > "$D/src/crates/craftpad/tests/launch.rs"
git -C "$D/src" add -A; git -C "$D/src" -c user.name=t -c user.email=t@t.invalid commit -q -m craftpad; SHA="$(git -C "$D/src" rev-parse HEAD)"
T="$D/tgt/debug"; H=0123456789abcdef
GONE="deps/libcraftpad-$H.rlib deps/craftpad-$H deps/launch-$H .fingerprint/craftpad-$H .fingerprint/launch-$H build/craftpad-$H incremental/craftpad-x1 incremental/launch-x2"
KEEP="deps/craftpad_x-$H deps/libcraftpad_x-$H.rlib .fingerprint/craftpad-x-$H build/craftpad-x-$H"
for f in $GONE $KEEP; do mkdir -p "$(dirname "$T/$f")"; : > "$T/$f"; done; echo "/other oldsha" > "$D/tgt/.pbci-last"
( cd "$D/src" && env PATH="$BIN:$PATH" FAKE_LOG="$D/calls" PBCI_SRC="$D/src" PBCI_TARGET_DIR="$D/tgt" PBCI_CHECKOUT=/co PBCI_SHA="$SHA" SKIP_MESH=1 bash "$SK/inner.sh" ) >"$D/io" 2>&1
gone=1; for f in $GONE; do [ -e "$T/$f" ] && { gone=0; echo "  still there: $f"; }; done
[ $gone = 1 ] && ok "inner: a new checkout removes a non-podbay workspace crate (craftpad) and its test binaries" || bad "inner: stale craftpad artifacts are kept"
kept=1; for f in $KEEP; do [ -e "$T/$f" ] || { kept=0; echo "  removed: $f"; }; done
[ $kept = 1 ] && ok "inner: a dependency whose name starts like a workspace crate (craftpad-x) is kept" || bad "inner: a dependency's artifacts were removed"

# the same checkout and commit again: nothing is removed
: > "$T/deps/podbay_core-abc"; : > "$T/deps/mesh-abc"
( cd "$D/src" && env PATH="$BIN:$PATH" FAKE_LOG="$D/calls" PBCI_SRC="$D/src" PBCI_TARGET_DIR="$D/tgt" PBCI_CHECKOUT=/co PBCI_SHA="$SHA" SKIP_MESH=1 bash "$SK/inner.sh" ) >"$D/io" 2>&1
{ [ -e "$T/deps/podbay_core-abc" ] && [ -e "$T/deps/mesh-abc" ]; } && ok "inner: the same checkout and commit keep the cache" || bad "inner: the cache was cleaned for the same checkout and commit"

# ---- entry.sh: root only to hand the cache volumes to pbci, then inner.sh as pbci -------------------------------
# Pod Bay refuses to start Claude Code as root, so the tests must never run as root.
# The fake `id` says pbci has uid FAKE_UID and gid FAKE_GID (default 1000, which owns nothing here); the real find checks owners.
E="$D/entry"; rm -rf "$E"; mkdir -p "$E/bin" "$E/nosetpriv" "$E/v1" "$E/v2" "$E/ci" "$E/src"
: > "$E/v1/file"; : > "$E/v2/file"; : > "$E/src/Cargo.toml"; git -C "$E/src" init -q; git -C "$E/src" -c user.name=t -c user.email=t@t commit -q --allow-empty -m t
cat > "$E/bin/id" <<'EOF'
#!/usr/bin/env bash
[ -n "${FAKE_ID_FAIL:-}" ] && exit 1
case "$1" in -u) echo "${FAKE_UID:-1000}";; -g) echo "${FAKE_GID:-${FAKE_UID:-1000}}";; *) echo "uid=0";; esac
EOF
cat > "$E/bin/chown" <<'EOF'
#!/usr/bin/env bash
echo "chown $*" >> "$FAKE_LOG"
case " $* " in *" -L "*|*" -H "*) exit 1;; esac
case " $* " in *" -h "*) ;; *) exit 1;; esac
[ -z "${FAKE_CHOWN_FAIL:-}" ]
EOF
cat > "$E/bin/setpriv" <<'EOF'
#!/usr/bin/env bash
echo "setpriv $*" >> "$FAKE_LOG"
[ -n "${FAKE_SETPRIV_FAIL:-}" ] && exit 1
while [ "${1#--}" != "$1" ]; do shift; done; exec "$@"
EOF
chmod +x "$E/bin/"*; cp "$E/bin/id" "$E/bin/chown" "$E/nosetpriv/"
printf 'echo "INNER HOME=$HOME USER=$USER"\n' > "$E/ci/inner.sh"; cp "$SK/entry.sh" "$E/ci/entry.sh" 2>/dev/null
me="$(id -u)"; mygid="$(id -g)"
erun() { : > "$E/log"; env PATH="${EPATH:-$E/bin}:$PATH" FAKE_LOG="$E/log" PBCI_ENTRY_TEST="${ETEST-1}" PBCI_VOLUMES="${EVOLS:-$E/v1 $E/v2}" PBCI_SRC="${ESRC:-$E/src}" "$@" bash "$E/ci/entry.sh" >"$E/out" 2>&1; echo $? > "$E/rc"; }
stopped() { # stopped <reason regex>: a PBCI setup fail line, exit 1, inner.sh never ran
  grep -Eq "^PBCI setup fail 0 $1\$" "$E/out" && [ "$(cat "$E/rc")" = 1 ] && ! grep -q INNER "$E/out"; }
erun
{ grep -qxF "chown -R -h 1000:1000 $E/v1" "$E/log" && grep -qxF "chown -R -h 1000:1000 $E/v2" "$E/log" && [ "$(cat "$E/rc")" = 0 ]; } && ok "entry: volumes with files of another owner are given to pbci with chown -R -h (a chown that follows symlinks fails the fake)" || bad "entry: no chown -R -h of old volumes ($(tr '\n' ' ' < "$E/log"))"
grep -q 'pbci does not own' "$E/out" && grep -Eq '^PBCI volumes info [0-9]+ migrated=2$' "$E/out" && ok "entry: the migration prints a log line and volumes=migrated:N with the walk time" || bad "entry: the migration is silent ($(tr '\n' ' ' < "$E/out"))"
grep -q '^setpriv --reuid=1000 --regid=1000 --init-groups --no-new-privs env HOME=' "$E/log" && ok "entry: inner.sh runs through setpriv as uid 1000 with no-new-privs" || bad "entry: inner.sh is not run as pbci ($(tr '\n' ' ' < "$E/log"))"
grep -q 'INNER HOME=/home/pbci USER=pbci' "$E/out" && ok "entry: HOME and USER point at pbci" || bad "entry: HOME/USER not set ($(tr '\n' ' ' < "$E/out"))"
erun FAKE_UID="$me" FAKE_GID="$mygid"
! grep -q '^chown' "$E/log" && grep -q 'migrated=0' "$E/out" && ok "entry: volumes pbci already owns are not chowned" || bad "entry: chown although pbci owns everything"
erun FAKE_UID="$me" FAKE_GID=4242
grep -qxF "chown -R -h $me:4242 $E/v1" "$E/log" && ok "entry: a file with the right uid but another gid is chowned too" || bad "entry: the gid is not checked ($(tr '\n' ' ' < "$E/log"))"
mkdir -p "$E/v1/debug/.fingerprint/x"; : > "$E/v1/debug/.fingerprint/x/deep"; erun FAKE_UID="$me" FAKE_GID="$mygid"; erun
grep -qxF "chown -R -h 1000:1000 $E/v1" "$E/log" && ok "entry: a file of another owner written later, deep in a volume, is chowned again (no stamp is trusted)" || bad "entry: a later root-owned file is missed"
! grep -Eq '^[^#]*>[^&]*\$v' "$SK/entry.sh" && ok "entry: root never writes a file into a volume" || bad "entry: root writes into a volume pbci controls"
erun FAKE_CHOWN_FAIL=1;                           stopped 'chown:.*/v1' && ok "entry: a failed chown stops with setup=fail(chown:...)" || bad "entry: a failed chown is not stopped ($(tr '\n' ' ' < "$E/out"))"
erun FAKE_ID_FAIL=1
stopped 'no-user:pbci' && ! grep -q '^setpriv' "$E/log" && ok "entry: no pbci user stops with no-user:pbci and never reaches setpriv" || bad "entry: a missing pbci user is not stopped ($(tr '\n' ' ' < "$E/out"))"
EPATH="$E/nosetpriv" erun FAKE_UID="$me";       stopped 'no-setpriv' && ok "entry: no setpriv stops with no-setpriv" || bad "entry: a missing setpriv is not stopped ($(tr '\n' ' ' < "$E/out"))"
erun FAKE_SETPRIV_FAIL=1;                         stopped 'setpriv' && ok "entry: a setpriv that fails stops with setup=fail(setpriv), no inner.sh, exit 1" || bad "entry: a failing setpriv is not named ($(tr '\n' ' ' < "$E/out"); rc $(cat "$E/rc"))"
mkdir -p "$E/nosrc"; ESRC="$E/nosrc" erun;        stopped 'src-unreadable-by-uid-1000' && ok "entry: a checkout uid 1000 cannot read stops with src-unreadable-by-uid-1000" || bad "entry: an unreadable checkout is not named ($(tr '\n' ' ' < "$E/out"))"
EVOLS="$E/v1 $E/missing" erun FAKE_UID="$me" FAKE_GID="$mygid"; stopped "no-volume:$E/missing" && ok "entry: a missing volume folder stops with no-volume:<path>" || bad "entry: a missing volume is hidden ($(tr '\n' ' ' < "$E/out"))"
ETEST= erun FAKE_UID="$me" FAKE_GID="$mygid"
{ stopped '.*' && ! grep -q "$E/v1" "$E/out" && ! grep -q "$E/v1" "$E/log"; } && ok "entry: PBCI_VOLUMES and PBCI_SRC are ignored without PBCI_ENTRY_TEST=1" || bad "entry: PBCI_VOLUMES is read outside the test flag ($(tr '\n' ' ' < "$E/out"))"
erun FAKE_UID=0;                                   stopped 'pbci-is-root' && ! grep -q '^setpriv' "$E/log" && ok "entry: a pbci with uid 0 stops with pbci-is-root before setpriv" || bad "entry: uid 0 is not refused ($(tr '\n' ' ' < "$E/out"))"
erun FAKE_UID=1000 FAKE_GID=0;                     stopped 'pbci-is-root' && ok "entry: a pbci with gid 0 stops with pbci-is-root" || bad "entry: gid 0 is not refused ($(tr '\n' ' ' < "$E/out"))"
mkdir -p "$E/nogit"; : > "$E/nogit/Cargo.toml"; ESRC="$E/nogit" erun; stopped 'git-unreadable-by-uid-1000' && ok "entry: a checkout whose git uid 1000 cannot read stops with git-unreadable-by-uid-1000" || bad "entry: an unreadable git is not named ($(tr '\n' ' ' < "$E/out"))"
grep -q 'find "$v" -xdev ' "$SK/entry.sh" && ok "entry: the owner walk stays on one file system (-xdev)" || bad "entry: the owner walk lacks -xdev"
cat > "$E/bin/id0" <<'EOF'
#!/usr/bin/env bash
echo 0
EOF
mkdir -p "$E/root"; cp "$E/bin/id0" "$E/root/id"; chmod +x "$E/root/id"
( env -u PBCI_SRC PATH="$E/root:$PATH" bash "$SK/inner.sh" ) >"$E/out" 2>&1; rc=$?
{ grep -q '^PBCI setup fail 0 inner-as-root' "$E/out" && [ $rc = 1 ]; } && ok "inner: inner.sh refuses to run as root outside test mode" || bad "inner: inner.sh runs as root ($(head -c 200 "$E/out" | tr '\n' ' '))"
grep -q '^# Exit:.*setup' "$SK/pb-ci.sh" && ok "pb-ci.sh: the exit-code header names a setup failure" || bad "pb-ci.sh: the exit-code header does not name setup failures"
grep -q 'volumes=info(migrated=N)' "$SK/SKILL.md" && grep -q 'setup=fail' "$SK/SKILL.md" && grep -q '`pb-ci <sha> volumes=info' "$SK/SKILL.md" && ok "SKILL: the summary format in step 5 has volumes= and setup=" || bad "SKILL: step 5 summary format lacks volumes=/setup="
{ [ -f "$SK/entry.sh" ] && ! grep -E '^[^#]*inner\.sh' "$SK/entry.sh" | grep -v setpriv | grep -q . && grep -q '^exec setpriv .*inner\.sh' "$SK/entry.sh"; } && ok "entry: inner.sh runs only from the final exec setpriv line" || bad "entry: missing, or a line runs inner.sh without setpriv"
[ -x "$SK/entry.sh" ] && ok "entry: entry.sh is executable" || bad "entry: entry.sh is not executable"
grep -q 'bash /ci/entry.sh' "$SK/pb-ci.sh" && ! grep -q 'bash /ci/inner.sh' "$SK/pb-ci.sh" && ok "pb-ci.sh: the container starts entry.sh, not inner.sh" || bad "pb-ci.sh: the container still starts inner.sh directly"
{ grep -q 'useradd.*--uid 1000.*pbci' "$SK/Dockerfile" && grep -q "setpriv comes from util-linux" "$SK/entry.sh" && grep -q 'chown pbci:pbci /target /usr/local/cargo /usr/local/cargo/registry /usr/local/cargo/git' "$SK/Dockerfile"; } && ok "Dockerfile: user pbci (uid 1000) owns CARGO_HOME and the volume mount points, so new volumes start owned by pbci" || bad "Dockerfile: no pbci user or volume ownership"

# Develop's tests run `python3 tools/craftpad/hook.py` (craftpad) and `kill -INT` (mesh): the image needs both (podbay #272).
grep -Eq '^ +.*\bpython3\b' "$SK/Dockerfile" && ok "Dockerfile: python3 for the craftpad hook tests" || bad "Dockerfile: python3 missing"
grep -Eq '^ +.*\bprocps\b' "$SK/Dockerfile" && ok "Dockerfile: procps (kill) for the mesh test" || bad "Dockerfile: procps missing"

printf '%s pass, %s fail\n' "$pass" "$fail"
[ "$fail" = 0 ]
