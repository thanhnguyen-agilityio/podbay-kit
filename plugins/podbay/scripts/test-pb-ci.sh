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
  printf '[package]\nname = "podbay-ui"\n' > "$d/crates/ui/Cargo.toml"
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
# Records every call and prints cargo-nextest's human output for `cargo nextest run`.
# FAKE_FAIL=<substring of the command> FAKE_FAIL_TEST='<binary id> <test>': that test fails, on a retry too unless FAKE_FLAKY=1.
# FAKE_CRASH=<substring>: a test dies on SIGSEGV. FAKE_EXIT=<substring>: a build error and no summary.
# FAKE_LOOP_FAIL_AT=<n>: the n-th loop call (one with --test-threads) fails. FAKE_LOOP_ZERO=1: loop calls start no test.
echo "cargo $*" >> "$FAKE_LOG"
if [ "$1" = metadata ]; then
  [ -n "${FAKE_META_FAIL:-}" ] && { echo "error: no metadata" >&2; exit 101; }
  python3 "$(dirname "$0")/meta.py" "$PWD"; exit 0
fi
if [ "$1" = test ]; then
  t="${FAKE_FAIL_TEST#* }"
  case "$*" in *--list*) printf 'm: test\nm2: test\npeers::connect: test\nother::connect_more: test\n'; exit 0 ;; esac
  if [ -n "${FAKE_CRASH:-}" ] && [[ "$*" == *"$FAKE_CRASH"* ]]; then printf 'running 3 tests\nerror: test failed, to rerun pass `--test mesh`\n\nCaused by:\n  process didn'"'"'t exit successfully: `/t/mesh-1` (signal: 11, SIGSEGV: invalid memory reference)\n'; exit 101; fi
  if [ -n "${FAKE_FAIL:-}" ] && [[ "$*" == *"$FAKE_FAIL"* ]] && ! { [[ "$*" == *"--exact"* ]] && [ -n "${FAKE_FLAKY:-}" ]; }; then
    printf 'running 3 tests\ntest a ... ok\ntest %s ... FAILED\n\nfailures:\n\n---- %s stdout ----\nboom\n\nfailures:\n    %s\n\ntest result: FAILED. 2 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s\n\nerror: test failed, to rerun pass `--test mesh`\n' "$t" "$t" "$t"; exit 101
  fi
  printf 'running 3 tests\ntest a ... ok\ntest b ... ok\ntest c ... ok\n\ntest result: ok. 3 passed; 0 failed; 1 ignored; 0 measured; 0 filtered out; finished in 0.01s\n\n'; exit 0
fi
[ "$1 $2" = "nextest run" ] || exit 0
passed() { printf '    Starting %s tests across 1 binary\n        PASS [   0.004s] (1/%s) podbay-x t::a\n------------\n     Summary [   0.010s] %s tests run: %s passed, %s skipped\n' "$1" "$1" "$1" "$1" "${FAKE_SKIPPED:-0}"; exit 0; }
if [ -n "${FAKE_ZERO:-}" ] && [[ "$*" == *"$FAKE_ZERO"* ]]; then
  case "$*" in *--no-tests=fail*) printf '    Starting 0 tests across 1 binary\nerror: no tests to run\n'; exit 4 ;; esac
  printf '    Starting 0 tests across 1 binary\n------------\n     Summary [   0.000s] 0 tests run: 0 passed, 0 skipped\nwarning: no tests to run\n'; exit 0
fi
failed() { printf '    Starting 3 tests across 1 binary\n        PASS [   0.004s] (1/3) podbay-x t::a\n        %s [   0.005s] (2/3) %s\n------------\n     Summary [   0.010s] 3 tests run: 2 passed, 1 failed, 0 skipped\n        %s [   0.005s] (2/3) %s\nerror: test run failed\n' "$1" "$2" "$1" "$2"; exit 100; }
case "$*" in *--test-threads*)
  l=$(( $(cat "$FAKE_LOG.loop" 2>/dev/null || echo 0) + 1 )); echo "$l" > "$FAKE_LOG.loop"
  [ "${FAKE_LOOP_FAIL_AT:-}" = "$l" ] && failed FAIL 'podbay-ui ui::tests::changed'
  [ -n "${FAKE_LOOP_ZERO:-}" ] && passed 0
  passed 1 ;;
esac
if [ -n "${FAKE_FAIL:-}" ] && [[ "$*" == *"$FAKE_FAIL"* ]]; then
  [[ "$*" == *"-E binary_id("* ]] && [ -n "${FAKE_FLAKY:-}" ] && passed 1
  failed FAIL "$FAKE_FAIL_TEST"
fi
[ -n "${FAKE_CRASH:-}" ] && [[ "$*" == *"$FAKE_CRASH"* ]] && failed SIGSEGV 'podbay-design tests::boom'
if [ -n "${FAKE_EXIT:-}" ] && [[ "$*" == *"$FAKE_EXIT"* ]]; then printf 'error: could not compile `podbay-ui` (lib test)\n'; exit 101; fi
passed 3
EOF
cat > "$BIN/meta.py" <<'EOF'
import glob, json, re, sys
root = sys.argv[1]; pk = []
for m in sorted(glob.glob(root + "/crates/*/Cargo.toml")):
    t = open(m).read(); n = re.search(r'^name = "([^"]+)"', t, re.M)
    if not n: continue
    deps = [{"name": d, "path": "p"} for d in re.findall(r'^([a-z0-9-]+)\.workspace = true', t, re.M)]
    pk.append({"name": n.group(1), "id": n.group(1) + " 0.1.0", "manifest_path": m, "dependencies": deps})
print(json.dumps({"packages": pk, "workspace_members": [p["id"] for p in pk], "workspace_root": root}))
EOF
printf '#!/bin/bash\nexit 0\n' > "$BIN/flock"; printf '#!/bin/bash\nexit 0\n' > "$BIN/tmux"
chmod +x "$BIN/cargo" "$BIN/flock" "$BIN/tmux"
NX="nextest run --locked --no-fail-fast --no-tests=fail --final-status-level fail"
NXW="nextest run --locked --no-fail-fast --no-tests=warn --final-status-level fail"
MESH="test --locked -p podbay-cli --test mesh"

gitfix() { # gitfix <dir>: the fixture as a one-commit git repo (inner.sh checks that HEAD is PBCI_SHA)
  mkfix "$1"; git -C "$1" init -q && git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@t.invalid commit -q -m fixture
  git -C "$1" rev-parse HEAD
}
run_inner() { # run_inner [VAR=value ...]; fresh /src and /target stand-ins, no base; output in $D/io, calls in $D/calls
  rm -rf "$D/src" "$D/tgt" "$D/calls.loop"; SHA="$(gitfix "$D/src")"; mkdir -p "$D/tgt/debug/deps" "$D/tgt/debug/.fingerprint" "$D/tgt/debug/build" "$D/tgt/debug/incremental"
  : > "$D/calls"
  ( cd "$D/src" && env PATH="$BIN:$PATH" FAKE_LOG="$D/calls" PBCI_SRC="$D/src" PBCI_TARGET_DIR="$D/tgt" PBCI_CHECKOUT=/co PBCI_SHA="$SHA" PBCI_LOOP_LOAD=0 PBCI_TODAY=2026-12-15 "$@" bash "$SK/inner.sh" ) >"$D/io" 2>&1
  echo $?
}
# run_ci <head change> [VAR=value ...]: the fixture (plus $PRE, if set) is the base commit; <head change> runs in it
# and is committed as HEAD; PBCI_BASE is the base commit. Output in $D/io, calls in $D/calls.
commit() { git -C "$D/src" add -A; git -C "$D/src" -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty -m "$1"; }
run_ci() {
  local change="$1"; shift
  rm -rf "$D/src" "$D/tgt" "$D/calls.loop"; gitfix "$D/src" >/dev/null
  [ -n "${PRE:-}" ] && { ( cd "$D/src" && eval "$PRE" ) >/dev/null 2>&1; commit base; }
  BASE="$(git -C "$D/src" rev-parse HEAD)"
  ( cd "$D/src" && eval "$change" ) >/dev/null 2>&1; commit head; SHA="$(git -C "$D/src" rev-parse HEAD)"
  mkdir -p "$D/tgt/debug/deps" "$D/tgt/debug/.fingerprint" "$D/tgt/debug/build" "$D/tgt/debug/incremental"; : > "$D/calls"
  ( cd "$D/src" && env PATH="$BIN:$PATH" FAKE_LOG="$D/calls" PBCI_SRC="$D/src" PBCI_TARGET_DIR="$D/tgt" PBCI_CHECKOUT=/co PBCI_SHA="$SHA" PBCI_BASE="$BASE" PBCI_LOOP_LOAD=0 PBCI_TODAY=2026-12-15 "$@" bash "$SK/inner.sh" ) >"$D/io" 2>&1
  echo $?
}
calls_have() { grep -qxF -- "cargo $1" "$D/calls"; }
want_call() { if calls_have "$2"; then ok "$1"; else bad "$1 (calls: $(tr '\n' '|' < "$D/calls"))"; fi; }
want_line() { if grep -Eq -- "$2" "$D/io"; then ok "$1"; else bad "$1 ($(grep '^PBCI' "$D/io" | tr '\n' '|'))"; fi; }
no_line() { if grep -Eq -- "$2" "$D/io"; then bad "$1 ($(grep -E -- "$2" "$D/io" | head -2 | tr '\n' '|'))"; else ok "$1"; fi; }
rc_is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (rc=$2, want $3; $(grep '^PBCI' "$D/io" | tr '\n' '|'))"; fi; }
rc_not0() { if [ "$2" != 0 ]; then ok "$1"; else bad "$1 (rc=0; $(grep '^PBCI' "$D/io" | tr '\n' '|'))"; fi; }

rc="$(run_inner)"
[ "$rc" = 0 ] && ok "inner: a clean run exits 0" || bad "inner: a clean run exits 0 (rc=$rc; $(tail -3 "$D/io" | tr '\n' '|'))"
want_call "inner: build is the shipped program (default member), no --workspace" "build --locked"
want_call "inner: one clippy gate over the whole workspace and all targets" "clippy --locked --workspace --all-targets -- -D warnings"
[ "$(grep -c '^cargo clippy' "$D/calls")" = 1 ] && ok "inner: clippy runs once" || bad "inner: clippy runs $(grep -c '^cargo clippy' "$D/calls") times"
no_line "inner: no clippy-app or clippy-all-targets step" '^PBCI clippy-(app|all-targets) '
want_call "inner: unit tests with cargo-nextest across the workspace, every test even after a failure" "$NX --workspace --lib --bins"
want_call "inner: the shipped binary's smoke test" "$NX -p podbay-bin --test smoke"
want_call "inner: the mesh test alone, in podbay-cli, as one cargo test process (its tests share ports and a limit of 4 at once)" "$MESH"
! grep '^cargo test' "$D/calls" | grep -qv -- '-p podbay-cli --test mesh' && ok "inner: no plain cargo test but mesh (nextest: a process per test)" || bad "inner: plain cargo test used outside mesh"
want_line "inner: the unit step shows its test count" '^PBCI test pass [0-9]+ tests=3$'
want_line "inner: the mesh step shows its test count" '^PBCI mesh pass [0-9]+ tests=3,ignored=1$'
want_line "inner: an integration step shows its test count" '^PBCI smoke pass [0-9]+ tests=3$'
! grep -E 'mesh' "$D/calls" | grep -q -- '--workspace' && ok "inner: the mesh test never runs with --workspace" || bad "inner: the mesh test never runs with --workspace"
! grep -qE -- '^cargo test --locked --bins$|-p podbay( |$)|clean -p podbay ' "$D/calls" && ok "inner: no call of the old single-crate form" || bad "inner: old single-crate form still used"
for s in build clippy test smoke mesh; do want_line "inner: PBCI $s pass" "^PBCI $s pass"; done
want_line "inner: no base: the scope line says so" '^PBCI scope info 0 base=none'
want_line "inner: no base: the waits check is skipped with its reason" '^PBCI waits skipped 0 reason=no-base'
want_line "inner: no base: the loop is skipped with its reason" '^PBCI loop skipped 0 reason=no-base'
want_line "inner: no quarantine file: 0 entries" '^PBCI quarantine pass 0 entries=0'
! grep -q 'KNOWN_LINUX' "$SK/inner.sh" && ok "inner: the known-Linux-failure mask is gone" || bad "inner: KNOWN_LINUX is still in inner.sh"

! grep -qE -- '--test (clone_https|access|design_system)$' "$D/calls" && ok "inner: no step for an integration test file the checkout lacks" || bad "inner: ran a test file the checkout lacks"
withint() { # withint <name...>: the fixture gets these files, in git; run_inner uses it as /src
  rm -rf "$D/src" "$D/tgt"; SHA="$(gitfix "$D/src")"; for f in "$@"; do mkdir -p "$D/src/crates/${f%/*}"; : > "$D/src/crates/$f.rs"
    c="${f%%/*}"; [ -e "$D/src/crates/$c/Cargo.toml" ] || { pk="podbay-$c"; [ "$c" = craftpad ] && pk=craftpad; printf '[package]\nname = "%s"\n' "$pk" > "$D/src/crates/$c/Cargo.toml"; }; done
  git -C "$D/src" add -A; git -C "$D/src" -c user.name=t -c user.email=t@t.invalid commit -q -m ints; SHA="$(git -C "$D/src" rev-parse HEAD)"
  mkdir -p "$D/tgt/debug/deps" "$D/tgt/debug/.fingerprint" "$D/tgt/debug/build" "$D/tgt/debug/incremental"; : > "$D/calls"
  ( cd "$D/src" && env PATH="$BIN:$PATH" FAKE_LOG="$D/calls" PBCI_SRC="$D/src" PBCI_TARGET_DIR="$D/tgt" PBCI_CHECKOUT=/co PBCI_SHA="$SHA" PBCI_LOOP_LOAD=0 bash "$SK/inner.sh" ) >"$D/io" 2>&1
}
withint core/tests/clone_https harness/tests/access ui/tests/design_system >/dev/null 2>&1
want_call "inner: clone_https runs in podbay-core when the file exists" "$NXW -p podbay-core --test clone_https"
withint core/tests/clone_https core/tests/pull_https >/dev/null 2>&1
want_call "inner: every crates/core/tests/*.rs runs in podbay-core (pull_https, no kit change)" "$NXW -p podbay-core --test pull_https"
want_call "inner: clone_https still runs next to pull_https" "$NXW -p podbay-core --test clone_https"
want_line "inner: PBCI pull-https pass" "^PBCI pull-https pass"
! grep -E -- '--test (clone_https|pull_https)' "$D/calls" | grep -q -- '--workspace' && ok "inner: core test files never run with --workspace" || bad "inner: a core test file runs with --workspace"
withint craftpad/tests/launch >/dev/null 2>&1
want_call "inner: a new crate's test runs under its own package (-p craftpad)" "$NXW -p craftpad --test launch"
want_line "inner: PBCI launch pass" "^PBCI launch pass"
[ "$(grep -c -- '--test smoke$' "$D/calls")" = 1 ] && [ "$(grep -c -- '--test mesh$' "$D/calls")" = 1 ] && ok "inner: smoke and mesh run once each, in their own steps" || bad "inner: smoke or mesh ran more than once"
withint craftpad/tests/launch >/dev/null 2>&1; ( cd "$D/src" && env PATH="$BIN:$PATH" FAKE_LOG="$D/calls" PBCI_SRC="$D/src" PBCI_TARGET_DIR="$D/tgt" PBCI_CHECKOUT=/co PBCI_SHA="$SHA" PBCI_LOOP_LOAD=0 FAKE_ZERO='--test launch' bash "$SK/inner.sh" ) >"$D/io" 2>&1
want_line "inner: an integration test file with 0 tests on Linux is skipped, not crashed" '^PBCI launch skipped [0-9]+ reason=no-tests$'
no_line "inner: ... and it does not fail the run" '^PBCI launch fail'
withint core/tests/clone_https harness/tests/access ui/tests/design_system >/dev/null 2>&1
want_call "inner: access runs in podbay-harness when the file exists" "$NXW -p podbay-harness --test access"
want_call "inner: design_system runs in podbay-ui when the file exists" "$NXW -p podbay-ui --test design_system"
for s in clone-https access design-system; do want_line "inner: PBCI $s pass" "^PBCI $s pass"; done
! grep -E -- '--test (clone_https|access|design_system)' "$D/calls" | grep -q -- '--workspace' && ok "inner: the new test files never run with --workspace" || bad "inner: a new test file runs with --workspace"

rc="$(run_inner FAKE_FAIL='clippy' FAKE_FAIL_TEST='x y')"
[ "$rc" = 0 ] && ok "inner: a failing test name does not touch clippy" || bad "inner: clippy affected (rc=$rc)"
rc="$(run_inner SKIP_MESH=1)"
{ [ "$rc" = 0 ] && grep -q '^PBCI mesh skipped 0 reason=--skip-mesh' "$D/io" && ! grep -q 'mesh' "$D/calls"; } && ok "inner: --skip-mesh skips the mesh test" || bad "inner: --skip-mesh (rc=$rc)"

rc="$(run_inner FAKE_FAIL='--workspace --lib' FAKE_FAIL_TEST='podbay-ui ui::tests::broken')"
{ [ "$rc" != 0 ] && grep -q '^PBCI test fail' "$D/io"; } && ok "inner: a failing unit test fails the gate" || bad "inner: a failing unit test fails the gate (rc=$rc)"
want_line "inner: the failing test is named in the log" '^=== failed: podbay-ui ui::tests::broken'

rc="$(run_inner FAKE_FAIL='--test mesh' FAKE_FAIL_TEST='podbay-cli::mesh the_service_waits_signed_out_and_a_sign_in_reaches_it')"
{ [ "$rc" != 0 ] && grep -q '^PBCI mesh fail' "$D/io" && ! grep -q 'known-linux' "$D/io"; } && ok "inner: the sign-in mesh test passes on Linux now, so its failure fails the gate" || bad "inner: sign-in mesh test failure (rc=$rc; $(grep '^PBCI mesh' "$D/io"))"

rc="$(run_inner FAKE_FAIL='--test mesh' FAKE_FAIL_TEST='podbay-cli::mesh some_other_mesh_test')"
{ [ "$rc" != 0 ] && grep -q '^PBCI mesh fail' "$D/io"; } && ok "inner: another mesh failure fails the gate" || bad "inner: another mesh failure (rc=$rc)"
want_line "inner: a failing mesh test is named in the log, as a quarantine entry would name it" '^=== failed: podbay-cli::mesh some_other_mesh_test'
rc="$(run_inner FAKE_CRASH='--test mesh')"
{ [ "$rc" != 0 ] && grep -Eq '^PBCI mesh fail [0-9]+ .*crashed' "$D/io"; } && ok "inner: a mesh test binary that dies on a signal fails, shown as crashed" || bad "inner: crashed mesh (rc=$rc; $(grep '^PBCI mesh' "$D/io"))"

rc="$(run_inner FAKE_CRASH='--workspace --lib')"
{ [ "$rc" != 0 ] && grep -Eq '^PBCI test fail [0-9]+ .*crashed' "$D/io"; } && ok "inner: a test that dies on a signal fails the gate, shown as crashed" || bad "inner: a crashed test (rc=$rc; $(grep '^PBCI test' "$D/io"))"
rc="$(run_inner FAKE_EXIT='--workspace --lib')"
{ [ "$rc" != 0 ] && grep -q '^PBCI test fail' "$D/io"; } && ok "inner: a non-zero cargo exit with no summary fails the gate" || bad "inner: non-zero cargo exit with no summary (rc=$rc)"
rc="$(run_inner FAKE_CRASH='--test smoke')"
{ [ "$rc" != 0 ] && grep -q '^PBCI smoke fail' "$D/io"; } && ok "inner: a crashed smoke test fails the gate" || bad "inner: a crashed smoke test (rc=$rc)"

rc="$(run_inner FAKE_FAIL='--test mesh' FAKE_FAIL_TEST='podbay-cli::mesh an_answer_to_an_old_search_x')"
! grep -q 'rerunning it once' "$D/io" && ok "inner: the retired flaky-test retry is gone" || bad "inner: the flaky-test retry is still there"

# ---- mesh only when network code changes (mesh-paths.txt), against the merge base ---------------------------
rc="$(run_ci 'echo "pub fn x() {}" > crates/ui/src/ui/view.rs')"
rc_is "scope: a UI-only change passes" "$rc" 0
want_line "scope: the scope line names the base and the changed files" '^PBCI scope info 0 base=[0-9a-f]{12},files=1,run=crates:podbay-ui$'
want_line "scope: a UI-only change skips mesh with the reason" '^PBCI mesh skipped 0 reason=no-network-change$'
! grep -q -- '--test mesh' "$D/calls" && ok "scope: a UI-only change does not run the mesh test" || bad "scope: a UI-only change ran the mesh test"
for p in crates/core/src/net.rs crates/core/src/net/join.rs crates/core/src/secure.rs crates/service/src/lib.rs crates/cli/src/lib.rs crates/cli/tests/common.rs Cargo.lock; do
  rc="$(run_ci "mkdir -p \$(dirname $p) && echo '// x' >> $p")"
  { [ "$rc" = 0 ] && calls_have "$MESH"; } && ok "scope: a change in $p runs the mesh test" || bad "scope: a change in $p runs the mesh test (rc=$rc; $(grep '^PBCI mesh' "$D/io"))"
done
REL="mkdir -p crates/core/src && printf 'pub fn relay() {}\n\n#[cfg(test)]\nmod tests {\n    #[test]\n    fn a() {\n        assert_eq!(1, 1);\n    }\n}\n' > crates/core/src/relay.rs"
rc="$(PRE="$REL" run_ci "sed -i.bak 's/assert_eq!(1, 1);/assert_eq!(2, 2);/' crates/core/src/relay.rs && rm crates/core/src/relay.rs.bak")"
want_line "scope: a change only inside the test module of a network file skips mesh" '^PBCI mesh skipped 0 reason=network-tests-only$'
rc="$(PRE="$REL" run_ci "sed -i.bak 's/pub fn relay() {}/pub fn relay() { let _ = 1; }/' crates/core/src/relay.rs && rm crates/core/src/relay.rs.bak")"
calls_have "$MESH" && ok "scope: a change outside the test module of a network file runs mesh" || bad "scope: relay.rs code change did not run mesh ($(grep '^PBCI mesh' "$D/io"))"
rc="$(PRE="$REL" run_ci "sed -i.bak 's/pub fn relay() {}//' crates/core/src/relay.rs && rm crates/core/src/relay.rs.bak")"
calls_have "$MESH" && ok "scope: a deleted line outside the test module runs mesh" || bad "scope: relay.rs deletion did not run mesh ($(grep '^PBCI mesh' "$D/io"))"
rc="$(PRE="mkdir -p crates/core/src && printf '#[cfg(test)]\nmod tests;\n\npub fn relay() { x(); }\n' > crates/core/src/relay.rs" run_ci "sed -i.bak 's/x()/y()/' crates/core/src/relay.rs && rm crates/core/src/relay.rs.bak")"
calls_have "$MESH" && ok "scope: a code change below a '#[cfg(test)] mod tests;' line runs mesh" || bad "scope: change below 'mod tests;' skipped mesh ($(grep '^PBCI mesh' "$D/io"))"
rc="$(PRE="mkdir -p crates/core/src && printf '#[cfg(test)]\nmod helpers {\n    pub fn h() {}\n}\n\npub fn relay() { x(); }\n' > crates/core/src/relay.rs" run_ci "sed -i.bak 's/x()/y()/' crates/core/src/relay.rs && rm crates/core/src/relay.rs.bak")"
calls_have "$MESH" && ok "scope: a code change after a small test module in the middle of the file runs mesh" || bad "scope: change after a mid-file test module skipped mesh ($(grep '^PBCI mesh' "$D/io"))"
rc="$(PRE="$REL" run_ci "git rm -q crates/core/src/relay.rs")"
calls_have "$MESH" && ok "scope: a deleted network file runs mesh" || bad "scope: deleted relay.rs did not run mesh ($(grep '^PBCI mesh' "$D/io"))"
grep -qx 'crates/core/src/relay\*' "$SK/mesh-paths.txt" && ok "scope: relay.rs (the message relay between machines) is a network path" || bad "scope: relay.rs is not in mesh-paths.txt"
rc="$(run_ci 'echo "pub fn x() {}" > crates/ui/src/ui/view.rs' PBCI_MESH=1)"
{ [ "$rc" = 0 ] && calls_have "$MESH"; } && ok "scope: --mesh forces the mesh test" || bad "scope: --mesh forces the mesh test ($(grep '^PBCI mesh' "$D/io"))"
rc="$(run_ci ':')"
{ [ "$rc" = 0 ] && calls_have "$MESH"; } && ok "scope: no change against the base (an integration head) runs the mesh test" || bad "scope: an empty diff runs the mesh test ($(grep '^PBCI mesh' "$D/io"))"
rc="$(run_ci "echo '// x' >> crates/core/src/net.rs" SKIP_MESH=1)"
want_line "scope: --skip-mesh wins over a network change" '^PBCI mesh skipped 0 reason=--skip-mesh'
for f in mesh-paths.txt scope.sh; do [ -f "$SK/$f" ] && ok "pb-ci: $f exists" || bad "pb-ci: $f missing"; done

# ---- flaky quarantine: .config/pb-ci-quarantine.txt in the checkout, 1 retry, owner, ticket, 14-day expiry ---
Q='mkdir -p .config && printf "%s\n" "# expires owner ticket binary-id test" "" '
rc="$(run_ci "$Q '2026-12-20 test-owner #9001 podbay-ui ui::tests::flaky' > .config/pb-ci-quarantine.txt" FAKE_FAIL='--workspace --lib' FAKE_FAIL_TEST='podbay-ui ui::tests::flaky' FAKE_FLAKY=1)"
rc_is "quarantine: a listed test that passes on its one retry passes the gate" "$rc" 0
want_line "quarantine: the entry is counted" '^PBCI quarantine pass 0 entries=1$'
want_call "quarantine: the retry runs only that test, in the same step" "$NX --workspace --lib --bins -E binary_id(=podbay-ui) & test(=ui::tests::flaky)"
rc="$(run_ci "$Q '2026-12-20 test-owner #9001 podbay-cli::mesh joins_late' > .config/pb-ci-quarantine.txt" FAKE_FAIL='--test mesh' FAKE_FAIL_TEST='podbay-cli::mesh joins_late' FAKE_FLAKY=1 PBCI_MESH=1)"
want_call "quarantine: a quarantined mesh test is retried alone, as one cargo test" "$MESH -- --exact joins_late"
want_line "quarantine: ... and its pass on retry is noted on the mesh step" '^PBCI mesh pass [0-9]+ tests=3,quarantined-pass=1$'
rc="$(run_ci "$Q '2026-12-20 test-owner #9001 podbay-ui ui::tests::flaky' > .config/pb-ci-quarantine.txt" FAKE_FAIL='--workspace --lib' FAKE_FAIL_TEST='podbay-ui ui::tests::flaky' FAKE_FLAKY=1)"
want_line "quarantine: the step notes the quarantined pass" '^PBCI test pass [0-9]+ tests=3,quarantined-pass=1$'
want_line "quarantine: a quarantined pass is its own result" '^PBCI quarantined pass-on-retry 0 n=1,tests=podbay-ui:ui::tests::flaky$'
[ "$(grep -c -- '-E binary_id' "$D/calls")" = 1 ] && ok "quarantine: exactly 1 retry" || bad "quarantine: $(grep -c -- '-E binary_id' "$D/calls") retries"
rc="$(run_ci "$Q '2026-12-20 test-owner #9001 podbay-ui ui::tests::flaky' > .config/pb-ci-quarantine.txt" FAKE_FAIL='--workspace --lib' FAKE_FAIL_TEST='podbay-ui ui::tests::flaky')"
rc_not0 "quarantine: a listed test that fails its retry too fails the gate" "$rc"
want_line "quarantine: ... and the step says fail" '^PBCI test fail'
[ "$(grep -c -- '-E binary_id' "$D/calls")" = 1 ] && ok "quarantine: still only 1 retry" || bad "quarantine: $(grep -c -- '-E binary_id' "$D/calls") retries after a second fail"
rc="$(run_ci "$Q '2026-12-20 test-owner #9001 podbay-ui ui::tests::flaky' > .config/pb-ci-quarantine.txt" FAKE_FAIL='--workspace --lib' FAKE_FAIL_TEST='podbay-ui ui::tests::other' FAKE_FLAKY=1)"
rc_not0 "quarantine: a failing test that is not listed fails the gate" "$rc"
! grep -q -- '-E binary_id' "$D/calls" && ok "quarantine: a test that is not listed gets no retry" || bad "quarantine: an unlisted test was retried"
rc="$(run_ci "$Q '2026-12-20 test-owner #9001 podbay-core ui::tests::flaky' > .config/pb-ci-quarantine.txt" FAKE_FAIL='--workspace --lib' FAKE_FAIL_TEST='podbay-ui ui::tests::flaky' FAKE_FLAKY=1)"
rc_not0 "quarantine: the same test name in another binary is not quarantined" "$rc"
rc="$(run_ci "$Q '2026-12-14 test-owner #9001 podbay-ui ui::tests::flaky' > .config/pb-ci-quarantine.txt")"
rc_not0 "quarantine: an expired entry fails pb-ci" "$rc"
want_line "quarantine: ... and names it" '^PBCI quarantine fail 0 expired=podbay-ui:ui::tests::flaky$'
rc="$(run_ci "$Q '2026-12-14 test-owner #9001 podbay-ui ui::tests::flaky' > .config/pb-ci-quarantine.txt" FAKE_FAIL='--workspace --lib' FAKE_FAIL_TEST='podbay-ui ui::tests::flaky' FAKE_FLAKY=1)"
! grep -q -- '-E binary_id' "$D/calls" && ok "quarantine: an expired entry gives no retry" || bad "quarantine: an expired entry was retried"
rc="$(run_ci "$Q '2026-12-15 test-owner podbay#9001 podbay-ui ui::tests::flaky' > .config/pb-ci-quarantine.txt")"
rc_is "quarantine: an entry that expires today still holds (and podbay#N is a ticket)" "$rc" 0
rc="$(run_ci "$Q '2026-12-29 test-owner #9001 podbay-ui ui::tests::flaky' > .config/pb-ci-quarantine.txt")"
rc_is "quarantine: an expiry 14 days ahead is allowed" "$rc" 0
rc="$(run_ci "$Q '2026-12-30 test-owner #9001 podbay-ui ui::tests::flaky' > .config/pb-ci-quarantine.txt")"
rc_not0 "quarantine: an expiry more than 14 days ahead fails pb-ci" "$rc"
want_line "quarantine: ... and names it" '^PBCI quarantine fail 0 too-long=podbay-ui:ui::tests::flaky$'
rc="$(run_ci "$Q '2027-01-02 test-owner #9001 podbay-ui ui::tests::flaky' > .config/pb-ci-quarantine.txt" PBCI_TODAY=2026-12-20)"
rc_is "quarantine: the 14 days count across a year end" "$rc" 0
for l in '2026-12-20 test-owner podbay-ui ui::tests::flaky' '2026-12-20 test-owner 355 podbay-ui ui::tests::flaky' '20-12-2026 test-owner #9001 podbay-ui ui::tests::flaky' '2026-12-20 test-owner #9001 podbay-ui ui::tests::flaky extra'; do
  rc="$(run_ci "$Q '$l' > .config/pb-ci-quarantine.txt")"
  { [ "$rc" != 0 ] && grep -q '^PBCI quarantine fail 0 bad-line=3$' "$D/io"; } && ok "quarantine: a malformed entry fails pb-ci: $l" || bad "quarantine: malformed entry passes: $l ($(grep '^PBCI quarantine' "$D/io"))"
done

# ---- new sleeps and wall-clock asserts in test code (added lines only) --------------------------------------
TESTS_RS='printf "[package]\nname = \"podbay-ui\"\n" > crates/ui/Cargo.toml && printf "pub fn f() {}\n\n#[cfg(test)]\nmod tests {\n    #[test]\n    fn unchanged() {\n        assert!(true);\n    }\n\n    #[test]\n    fn changed() {\n        assert_eq!(1, 1);\n    }\n}\n" > crates/ui/src/ui/tests.rs'
rc="$(run_ci "printf '#[test] fn m() {}\n#[test] fn n() { std::thread::sleep(std::time::Duration::from_millis(50)); }\n' > crates/cli/tests/mesh.rs")"
rc_not0 "waits: a new thread::sleep in an integration test fails pb-ci" "$rc"
want_line "waits: ... the step says how many" '^PBCI waits fail 0 added=1$'
want_line "waits: ... and the log names the file and line" '^crates/cli/tests/mesh\.rs:2: sleep: '
rc="$(run_ci "mkdir -p crates/core/src && printf 'pub fn f() { std::thread::sleep(std::time::Duration::from_millis(5)); }\n' > crates/core/src/pace.rs")"
want_line "waits: a sleep in product code (no cfg(test) above it) is not flagged" '^PBCI waits pass 0 added=0$'
POLL="mkdir -p crates/core/tests && printf 'fn step_until(done: impl Fn() -> bool) {\n    let start = std::time::Instant::now();\n    while !done() {\n        assert!(start.elapsed() < LIMIT, \"timed out\");\n        std::thread::sleep(std::time::Duration::from_millis(10));\n    }\n}\n\nfn wait_for(done: impl Fn() -> bool) {\n    loop {\n        if done() { break; }\n        std::thread::sleep(std::time::Duration::from_millis(5));\n    }\n}\n' > crates/core/tests/poll.rs"
rc="$(run_ci "$POLL")"
want_line "waits: a sleep and a deadline inside a polling while or loop are allowed, and counted" '^PBCI waits pass 0 added=0,polling=3$'
rc="$(run_ci "$POLL && printf '#[test]\nfn t() {\n    std::thread::sleep(std::time::Duration::from_millis(50));\n}\n' >> crates/core/tests/poll.rs")"
want_line "waits: a new sleep outside a polling loop still fails" '^PBCI waits fail 0 added=1,polling=3$'
rc="$(run_ci "mkdir -p crates/core/tests && printf '#[test]\nfn t() {\n    for _ in 0..5 {\n        std::thread::sleep(std::time::Duration::from_millis(50));\n    }\n}\n' > crates/core/tests/fixed.rs")"
want_line "waits: a sleep in a fixed-count for loop is not polling and fails" '^PBCI waits fail 0 added=1$'
rc="$(run_ci "mkdir -p crates/core/src && printf 'pub fn g() {}\n\n#[cfg(test)]\n#[allow(clippy::unwrap_used)]\n/// helpers\nmod tests {\n    #[test]\n    fn t() {\n        std::thread::sleep(std::time::Duration::from_millis(5));\n    }\n}\n' > crates/core/src/attr.rs")"
want_line "waits: a test module with an attribute between cfg(test) and mod is still checked" '^PBCI waits fail 0 added=1'
rc="$(run_ci "mkdir -p crates/core/src && printf '#[cfg(test)]\nuse std::time::Instant;\n\npub fn retry() {\n    std::thread::sleep(std::time::Duration::from_millis(5));\n}\n\n#[cfg(test)]\nmod tests {\n}\n' > crates/core/src/pace.rs")"
want_line "waits: a #[cfg(test)] use at the top does not make product code count as test code" '^PBCI waits pass 0 added=0$'
rc="$(PRE="$TESTS_RS" run_ci "sed -i.bak 's/assert_eq!(1, 1);/tokio::time::sleep(Duration::from_secs(1)).await;/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak")"
want_line "waits: a new tokio sleep below #[cfg(test)] is flagged" '^crates/ui/src/ui/tests\.rs:12: sleep: '
rc="$(PRE="$TESTS_RS" run_ci "sed -i.bak 's/assert_eq!(1, 1);/assert!(start.elapsed() < Duration::from_millis(5));/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak")"
want_line "waits: a new wall-clock assert is flagged" '^crates/ui/src/ui/tests\.rs:12: wall-clock: '
rc="$(PRE="$TESTS_RS" run_ci "sed -i.bak 's/assert_eq!(1, 1);/for _ in 0..30 {\\
            h.step();\\
        }/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak")"
want_line "waits: a new fixed frame loop is flagged" '^crates/ui/src/ui/tests\.rs:12: frame-loop: '
AW='mkdir -p .config && printf "%s\n" "# expires file fn reason" '
rc="$(PRE="$TESTS_RS" run_ci "$AW '2026-12-31 crates/ui/src/ui/tests.rs changed polls a child with a 30 s deadline' > .config/pb-ci-allow-wait.txt && sed -i.bak 's/assert_eq!(1, 1);/std::thread::sleep(d);/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak")"
want_line "waits: a wait listed in .config/pb-ci-allow-wait.txt (file, fn, reason, expiry) passes" '^PBCI waits pass 0 added=0,allowed=1$'
rc="$(PRE="$TESTS_RS" run_ci "$AW '2026-12-14 crates/ui/src/ui/tests.rs changed polls a child' > .config/pb-ci-allow-wait.txt && sed -i.bak 's/assert_eq!(1, 1);/std::thread::sleep(d);/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak")"
want_line "waits: an expired allow entry does not allow the wait" '^PBCI waits fail 0 added=1$'
rc="$(PRE="$TESTS_RS" run_ci "$AW '2026-12-31 crates/ui/src/ui/tests.rs unchanged polls a child' > .config/pb-ci-allow-wait.txt && sed -i.bak 's/assert_eq!(1, 1);/std::thread::sleep(d);/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak")"
want_line "waits: an allow entry for another fn does not allow the wait" '^PBCI waits fail 0 added=1$'
rc="$(PRE="$TESTS_RS" run_ci "$AW '2026-12-31 crates/ui/src/ui/tests.rs changed' > .config/pb-ci-allow-wait.txt && sed -i.bak 's/assert_eq!(1, 1);/std::thread::sleep(d);/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak")"
want_line "waits: an allow entry without a reason is malformed and fails" '^PBCI waits fail 0 .*bad-allow-line=2'
! grep -q 'allow-wait <reason>\|pb-ci: allow-wait' "$SK/inner.sh" "$SK/scope.sh" && ok "waits: no inline marker comment (the product repo has no code comments)" || bad "waits: the inline marker is still accepted"
rc="$(PRE="$TESTS_RS && sed -i.bak 's/assert!(true);/std::thread::sleep(d);/' crates/ui/src/ui/tests.rs" run_ci "sed -i.bak 's/assert_eq!(1, 1);/assert_eq!(2, 2);/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak")"
want_line "waits: a sleep that was already in the base is not flagged" '^PBCI waits pass 0 added=0$'

# ---- new and changed tests looped under load, against the merge base ----------------------------------------
LOOPC="--workspace --lib --bins -E (package(=podbay-ui) & test(/(^|::)(changed)\$/))"
rc="$(PRE="$TESTS_RS" run_ci "sed -i.bak 's/assert_eq!(1, 1);/assert_eq!(2, 2);/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak" PBCI_LOOP_RUNS=3)"
rc_is "loop: a changed test that passes every run passes" "$rc" 0
[ "$(grep -cF -- "$LOOPC" "$D/calls")" = 3 ] && ok "loop: the changed unit test runs 3 times (PBCI_LOOP_RUNS), in the workspace unit step's build" || bad "loop: changed unit test calls: $(grep -c -- '--test-threads' "$D/calls") ($(grep -- '--test-threads' "$D/calls" | head -1))"
grep -- '--test-threads' "$D/calls" | head -1 | grep -qE -- '^cargo nextest run --locked --no-fail-fast --no-tests=pass --final-status-level fail --test-threads [0-9]+ ' && ok "loop: each run sets --test-threads (under load)" || bad "loop: no --test-threads ($(grep -- '--test-threads' "$D/calls" | head -1))"
! grep -q -- 'unchanged' "$D/calls" && ok "loop: an unchanged test in the same file is not looped" || bad "loop: the unchanged test was looped"
want_line "loop: the result names tests and runs" '^PBCI loop pass [0-9]+ tests=1,runs=3/3,load=0$'
rc="$(run_ci "mkdir -p crates/core/tests && printf '#[test]\nfn a() {}\n\n#[test]\nfn b() {}\n' > crates/core/tests/pull_https.rs" PBCI_LOOP_RUNS=2)"
[ "$(grep -cF -- "-p podbay-core --test pull_https -E test(/(^|::)(a|b)\$/)" "$D/calls")" = 2 ] && ok "loop: the tests of a new integration test file loop in their own package" || bad "loop: new integration file ($(grep -- '--test-threads' "$D/calls" | head -1))"
rc="$(run_ci "printf '#[test] fn m() {}\n#[test]\nfn m2() {}\n' > crates/cli/tests/mesh.rs" PBCI_LOOP_RUNS=2)"
[ "$(grep -cxF -- "cargo $MESH -- --exact m2" "$D/calls")" = 2 ] && ok "loop: a new mesh test loops as one cargo test process, like the mesh step" || bad "loop: new mesh test ($(grep -- '--exact' "$D/calls" | head -1))"
rc="$(PRE="printf '#[test] fn m() {}\nmod peers {\n    #[test]\n    fn connect() {\n        assert!(true);\n    }\n}\n' > crates/cli/tests/mesh.rs" run_ci "sed -i.bak 's/assert!(true);/assert!(1 == 1);/' crates/cli/tests/mesh.rs && rm crates/cli/tests/mesh.rs.bak" PBCI_LOOP_RUNS=2)"
[ "$(grep -cxF -- "cargo $MESH -- --exact peers::connect" "$D/calls")" = 2 ] && ok "loop: a mesh test inside a module loops by its full name (from --list), not other::connect_more" || bad "loop: nested mesh test ($(grep -- '--exact' "$D/calls" | head -1))"
! grep -- '--test-threads' "$D/calls" | grep -q -- '--test mesh' && ok "loop: mesh tests never loop under nextest" || bad "loop: a mesh test looped under nextest"
rc="$(run_ci "printf '#[test] fn m() {}\n#[test]\nfn m2() {}\n' > crates/cli/tests/mesh.rs" PBCI_LOOP_RUNS=2 SKIP_MESH=1)"
! grep -q -- '--test mesh' "$D/calls" && ok "loop: --skip-mesh also keeps mesh tests out of the loop" || bad "loop: a mesh test looped with --skip-mesh"
rc="$(PRE="$TESTS_RS" run_ci "sed -i.bak 's/assert_eq!(1, 1);/assert_eq!(2, 2);/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak" PBCI_LOOP_RUNS=3 FAKE_LOOP_FAIL_AT=2)"
rc_not0 "loop: a changed test that fails one run fails pb-ci" "$rc"
want_line "loop: ... and says which run" '^PBCI loop fail [0-9]+ tests=1,runs=2/3,load=0,failed=podbay-ui:ui::tests::changed$'
[ "$(grep -c -- '--test-threads' "$D/calls")" = 2 ] && ok "loop: it stops at the first failed run" || bad "loop: ran $(grep -c -- '--test-threads' "$D/calls") times after a failure"
rc="$(run_ci "echo 'pub fn x() {}' > crates/ui/src/ui/view.rs")"
want_line "loop: no new or changed test: skipped with the reason" '^PBCI loop skipped 0 reason=no-new-or-changed-tests$'
rc="$(PRE="$TESTS_RS" run_ci "sed -i.bak 's/assert_eq!(1, 1);/assert_eq!(2, 2);/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak" PBCI_LOOP_RUNS=0)"
want_line "loop: PBCI_LOOP_RUNS=0 turns it off" '^PBCI loop skipped 0 reason=off$'
rc="$(PRE="$TESTS_RS" run_ci "sed -i.bak 's/assert_eq!(1, 1);/assert_eq!(2, 2);/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak" PBCI_LOOP_RUNS=3 FAKE_LOOP_ZERO=1)"
want_line "loop: tests that do not build on Linux: skipped with the reason" '^PBCI loop skipped [0-9]+ reason=no-linux-tests$'
rc="$(PRE="$TESTS_RS" run_ci "sed -i.bak 's/assert_eq!(1, 1);/assert_eq!(2, 2);/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak" PBCI_LOOP_RUNS=3 PBCI_LOOP_SECONDS=0)"
want_line "loop: the time limit cuts the runs and says so" '^PBCI loop pass [0-9]+ tests=1,runs=1/3,load=0,cut=time-limit$'
rc="$(PRE="$TESTS_RS" run_ci "sed -i.bak 's/assert_eq!(1, 1);/assert_eq!(2, 2);/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak" PBCI_LOOP_RUNS=2 PBCI_LOOP_LOAD=1)"
want_line "loop: it runs under a CPU load" '^PBCI loop pass [0-9]+ tests=1,runs=2/2,load=1$'
! pgrep -f pbci-load >/dev/null && ok "loop: the load processes are gone after the loop" || { bad "loop: load processes left running"; pkill -f pbci-load; }
rc="$(PRE="$TESTS_RS" run_ci "sed -i.bak 's/    fn changed() {/    fn renamed() {/; s/#\\[test\\]/#[tokio::test(flavor = \"multi_thread\")]/' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak" PBCI_LOOP_RUNS=1)"
grep -- '--test-threads' "$D/calls" | grep -qE -- "test\(/\(\^\|::\)\(([a-z]+\|)*renamed(\|[a-z]+)*\)" && ok "loop: a tokio::test attribute counts as a test" || bad "loop: tokio::test ($(grep -- '--test-threads' "$D/calls" | head -1))"
rc="$(PRE="$TESTS_RS" run_ci "sed -i.bak '/assert_eq!(1, 1);/d' crates/ui/src/ui/tests.rs && rm crates/ui/src/ui/tests.rs.bak" PBCI_LOOP_RUNS=1)"
grep -qF -- "test(/(^|::)(changed)\$/)" "$D/calls" && ok "loop: a test with only deleted lines counts as changed" || bad "loop: deleted lines ($(grep -- '--test-threads' "$D/calls" | head -1))"
rc="$(run_ci "printf '#[test] fn m() {}\n#[test]\nfn m2() {}\n' > crates/cli/tests/mesh.rs" PBCI_LOOP_RUNS=2 FAKE_FAIL='--exact' FAKE_FAIL_TEST='podbay-cli::mesh m2')"
want_line "loop: a mesh test that fails a run fails the loop and is named" '^PBCI loop fail [0-9]+ tests=1,runs=1/2,load=0,failed=podbay-cli::mesh:m2$'
grep -q 'PBCI_LOOP_RUNS:-10}' "$SK/inner.sh" && ok "loop: 10 runs by default" || bad "loop: the default is not 10 runs"
grep -q 'PBCI_LOOP_RUNS="${PBCI_LOOP_RUNS:-10}"' "$SK/pb-ci.sh" && ok "pb-ci.sh: 10 loop runs by default" || bad "pb-ci.sh: the loop default is not 10 runs"
grep -q '(default 10)' "$SK/SKILL.md" && ok "pb-ci SKILL: the loop default is 10 runs" || bad "pb-ci SKILL: the loop default is not 10 runs"

# ---- tests of the changed crates and their reverse dependencies (cargo metadata), or a full run ------------
DEPS='printf "[package]\nname = \"podbay-ui\"\n[dependencies]\npodbay-core.workspace = true\n" > crates/ui/Cargo.toml && printf "[package]\nname = \"podbay-cli\"\n[dependencies]\npodbay-core.workspace = true\n" > crates/cli/Cargo.toml && printf "[package]\nname = \"podbay-bin\"\n[[bin]]\nname = \"podbay\"\npath = \"src/main.rs\"\n[dependencies]\npodbay-ui.workspace = true\npodbay-cli.workspace = true\n" > crates/bin/Cargo.toml && mkdir -p crates/gallery/src crates/core/tests && printf "[package]\nname = \"podbay-gallery\"\n" > crates/gallery/Cargo.toml && : > crates/core/tests/pull_https.rs'
SCOPED="nextest run --locked --no-fail-fast --no-tests=warn --final-status-level fail --workspace --lib --bins -E"
rc="$(PRE="$DEPS" run_ci "echo 'pub fn x() {}' > crates/ui/src/ui/view.rs")"
rc_is "crates: a UI change passes" "$rc" 0
want_line "crates: the scope line names the crates that run" '^PBCI scope info 0 base=[0-9a-f]{12},files=1,run=crates:podbay-bin\+podbay-ui$'
want_call "crates: unit tests of the changed crate and its reverse dependencies only" "$SCOPED package(=podbay-bin) | package(=podbay-ui)"
want_call "crates: the smoke test runs (podbay-bin depends on the change)" "$NX -p podbay-bin --test smoke"
want_line "crates: an integration test of an unchanged crate is skipped with the reason" '^PBCI pull-https skipped 0 reason=crate-unchanged$'
! grep -q -- '--test pull_https' "$D/calls" && ok "crates: ... and does not run" || bad "crates: pull_https ran for a UI change"
rc="$(PRE="$DEPS" run_ci "echo '// x' >> crates/core/build.rs")"
want_call "crates: a core change runs core and everything that depends on it" "$SCOPED package(=podbay-bin) | package(=podbay-cli) | package(=podbay-core) | package(=podbay-ui)"
want_call "crates: ... and core's integration tests" "$NXW -p podbay-core --test pull_https"
rc="$(PRE="$DEPS" run_ci "echo 'pub fn x() {}' > crates/gallery/src/lib.rs")"
want_line "crates: a crate nothing depends on skips the smoke test" '^PBCI smoke skipped 0 reason=crate-unchanged$'
want_call "crates: ... and runs its own unit tests" "$SCOPED package(=podbay-gallery)"
for c in "echo x >> Cargo.lock|outside-crates" "echo x > rust-toolchain.toml|outside-crates" "mkdir -p .gitlab && echo x > .gitlab/ci.yml|outside-crates" "echo x > crates/README.md|outside-crates" ":|no-change"; do
  rc="$(PRE="$DEPS" run_ci "${c%%|*}")"
  { calls_have "$NX --workspace --lib --bins" && grep -Eq "^PBCI scope info 0 .*run=full:${c##*|}\$" "$D/io"; } && ok "crates: '${c%%|*}' means a full run (${c##*|})" || bad "crates: '${c%%|*}' full run ($(grep '^PBCI scope' "$D/io"); $(grep -- '--lib --bins' "$D/calls" | head -1))"
done
rc="$(PRE="$DEPS" run_ci "echo 'pub fn x() {}' > crates/ui/src/ui/view.rs" PBCI_FULL=1)"
{ calls_have "$NX --workspace --lib --bins" && calls_have "$NXW -p podbay-core --test pull_https" && calls_have "$MESH"; } && ok "crates: --full runs every test, mesh too" || bad "crates: --full ($(grep '^PBCI' "$D/io" | tr '\n' '|'))"
want_line "crates: --full is named in the scope line" 'run=full:forced$'
rc="$(PRE="$DEPS" run_ci "echo 'pub fn x() {}' > crates/ui/src/ui/view.rs" PBCI_SCOPED=1)"
rc_is "scoped: a UI change passes" "$rc" 0
want_line "scoped: the scope line names the changed crate only and the mode" '^PBCI scope info 0 base=[0-9a-f]{12},files=1,run=crates:podbay-ui,mode=scoped$'
want_call "scoped: unit tests of the changed crate only, no reverse dependencies" "$SCOPED package(=podbay-ui)"
want_line "scoped: no smoke test" '^PBCI smoke skipped 0 reason=scoped$'
want_line "scoped: no mesh test" '^PBCI mesh skipped 0 reason=scoped$'
want_line "scoped: no loop" '^PBCI loop skipped 0 reason=scoped$'
{ ! grep -q -- '--test smoke' "$D/calls" && ! grep -q -- '--test mesh' "$D/calls"; } && ok "scoped: ... smoke and mesh do not run" || bad "scoped: smoke or mesh ran"
want_line "scoped: the build still runs" '^PBCI build pass'
want_line "scoped: one clippy pass still runs" '^PBCI clippy pass'
rc="$(PRE="$DEPS" run_ci "echo 'pub fn x() {}' > crates/gallery/src/lib.rs && echo '// x' >> crates/core/build.rs" PBCI_SCOPED=1)"
want_call "scoped: two changed crates run their own tests only" "$SCOPED package(=podbay-core) | package(=podbay-gallery)"
rc="$(PRE="$DEPS" run_ci "echo x >> Cargo.lock" PBCI_SCOPED=1)"
{ calls_have "$NX --workspace --lib --bins" && grep -q 'run=full:outside-crates,mode=scoped$' "$D/io" && grep -q '^PBCI mesh skipped 0 reason=scoped$' "$D/io"; } && ok "scoped: a change outside the crates runs every unit test but still no smoke, mesh or loop" || bad "scoped: outside-crates ($(grep '^PBCI' "$D/io" | tr '\n' '|'))"
rc="$(PRE="$DEPS" run_ci "echo 'pub fn x() {}' > crates/ui/src/ui/view.rs" FAKE_META_FAIL=1)"
{ calls_have "$NX --workspace --lib --bins" && grep -q 'run=full:no-metadata$' "$D/io"; } && ok "crates: no cargo metadata means a full run" || bad "crates: no metadata ($(grep '^PBCI scope' "$D/io"))"
rc="$(run_inner)"
want_line "crates: no base means a full run" '^PBCI scope info 0 base=none,run=full:no-base$'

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

# pb-ci.sh: --mesh, --base <ref> (default origin/develop) and the merge base, passed to the container.
grep -q -- '--mesh' "$SK/pb-ci.sh" && grep -q -- '--base' "$SK/pb-ci.sh" && grep -q -- '--full' "$SK/pb-ci.sh" && ok "pb-ci.sh: takes --mesh, --full and --base" || bad "pb-ci.sh: no --mesh, --full or --base"
grep -q 'origin/develop' "$SK/pb-ci.sh" && ok "pb-ci.sh: the base defaults to origin/develop" || bad "pb-ci.sh: no default base"
for v in PBCI_BASE PBCI_MESH PBCI_FULL PBCI_SCOPED PBCI_LOOP_RUNS PBCI_LOOP_SECONDS; do grep -q -- "-e $v=" "$SK/pb-ci.sh" && ok "pb-ci.sh: passes $v to the container" || bad "pb-ci.sh: does not pass $v"; done
B="$D/basefix"; rm -rf "$B"; mkdir -p "$B"; git -C "$B" init -q -b develop; git -C "$B" -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty -m one
mb="$(git -C "$B" rev-parse HEAD)"; git -C "$B" switch -q -c feat/x; git -C "$B" -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty -m two
git -C "$B" switch -q develop; git -C "$B" -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty -m three; git -C "$B" switch -q feat/x
[ "$(bash -c ". '$SK/scope.sh'; merge_base '$B' develop")" = "$mb" ] && ok "scope.sh: merge_base gives the merge base with the base branch" || bad "scope.sh: merge_base ($(bash -c ". '$SK/scope.sh'; merge_base '$B' develop" 2>&1))"
[ -z "$(bash -c ". '$SK/scope.sh'; merge_base '$B' origin/nope" 2>/dev/null)" ] && ok "scope.sh: an unknown base ref gives no base" || bad "scope.sh: an unknown base ref gave a base"
# --full keeps the base it is given (default origin/develop); a release passes --base <prev> itself.
! grep -q 'release_tag\|describe --tags' "$SK/pb-ci.sh" "$SK/scope.sh" && ok "pb-ci.sh: --full does not pick a release tag by itself (a group MR keeps its base)" || bad "pb-ci.sh: --full picks a tag by itself"
grep -q -- '--full.*--base <prev>' "$SK/SKILL.md" && ok "pb-ci SKILL: says a release run passes --base <prev> to loop the release's new tests" || bad "pb-ci SKILL: --full loop not described"
! grep -q '30-run' "$SK/SKILL.md" && grep -q '^description: .*10-run loop' "$SK/SKILL.md" && ok "pb-ci SKILL: the description says the 10-run loop it runs" || bad "pb-ci SKILL: the description still says 30 runs"
grep -Eq 'cargo install --locked cargo-nextest --version 0\.9\.152' "$SK/Dockerfile" && ok "Dockerfile: cargo-nextest, pinned" || bad "Dockerfile: no pinned cargo-nextest"

printf '%s pass, %s fail\n' "$pass" "$fail"
[ "$fail" = 0 ]
