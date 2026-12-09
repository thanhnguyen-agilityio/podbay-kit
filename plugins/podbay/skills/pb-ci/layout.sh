#!/usr/bin/env bash
# Checks that the Pod Bay build layout is the one the pb-ci image and inner.sh were made for: the crates/ workspace.
# Usage: layout.sh <checkout>. Prints each mismatch and exits 3 if there is any.
set -u
c="$1"
bad=()
need() { [ -e "$c/$1" ] || bad+=("missing $1"); }
has() { grep -qF -- "$2" "$c/$1" 2>/dev/null || bad+=("$1 no longer has: $2"); }
hasnt() { ! grep -qE -- "$2" "$c/$1" 2>/dev/null || bad+=("$1 now has: $2"); }

# The old layout (a crate at the root: main, a hotfix branch) gets one short message, not a list of missing files.
if [ -e "$c/Cargo.toml" ] && ! grep -qE '^\[workspace\]' "$c/Cargo.toml" 2>/dev/null; then
  echo "pb-ci: this checkout has the old single-crate layout (no [workspace] in Cargo.toml). pb-ci supports the crates/ workspace only, so it cannot run here: run the gates by hand, or use a branch that has the workspace."
  exit 3
fi
for f in Cargo.toml Cargo.lock crates/bin/Cargo.toml crates/bin/src/main.rs crates/bin/build.rs crates/bin/tests/smoke.rs \
         crates/cli/Cargo.toml crates/cli/tests/mesh.rs crates/core/build.rs; do need "$f"; done
for f in rust-toolchain rust-toolchain.toml src/lib.rs src/main.rs; do [ -e "$c/$f" ] && bad+=("new file $f (a crate at the root again?)"); done
has Cargo.toml '[workspace]'
has Cargo.toml 'members = ["crates/*"]'
has Cargo.toml 'default-members = ["crates/bin"]'
# inner.sh runs every crates/core/tests/*.rs (as podbay-core) and these other integration tests by name, and the unit
# tests with --lib --bins: a new tests/*.rs anywhere else would never run.
while IFS= read -r t; do
  case "$t" in
    crates/bin/tests/smoke.rs|crates/cli/tests/mesh.rs|crates/harness/tests/access.rs|crates/ui/tests/design_system.rs) ;;
    crates/core/tests/*.rs) n="${t##*/}"; n="${n%.rs}"
      if ! printf '%s' "$n" | grep -Eq '^[a-z][a-z0-9_]*$'; then bad+=("core test file $t: its name is not a cargo test target name (a-z, 0-9, _)")
      # Its step name must not repeat another step's, and its stale-binary cleanup (<name>-*) must not hit a dependency's.
      elif printf '%s' " setup volumes build clippy clippy_app clippy_all_targets test smoke mesh access design_system " | grep -qF " $n "; then bad+=("core test file $t: its name is a pb-ci step name; rename it")
      elif grep -Eq "^name = \"${n//_/[-_]}(\"$|-)" "$c/Cargo.lock" 2>/dev/null; then bad+=("core test file $t: a Cargo.lock package has the same name or starts with it, so pb-ci's cleanup would remove that crate's cache; rename it")
      fi ;;
    *) bad+=("new integration test file $t: inner.sh does not run it; add a step") ;;
  esac
done < <(cd "$c" && find crates -mindepth 3 -maxdepth 3 -path '*/tests/*.rs' 2>/dev/null | sort)
# A test as a folder (tests/<name>/main.rs) is a cargo target too, and inner.sh runs none.
while IFS= read -r t; do bad+=("new integration test folder ${t%/main.rs}: inner.sh does not run it; add a step"); done \
  < <(cd "$c" && find crates -mindepth 4 -maxdepth 4 -path '*/tests/*/main.rs' 2>/dev/null | sort)
has Cargo.toml 'edition = "2024"'
hasnt Cargo.toml '^rust-version'
hasnt Cargo.toml '^\[\[bin\]\]'
has Cargo.toml 'features = ["glow", "default_fonts", "accesskit", "x11", "wayland", "clipboard", "links"]'
has Cargo.toml 'egui_kittest = { version = "0.37.0", features = ["wgpu", "snapshot"] }'
# inner.sh names these packages and the binary: build = the default member, smoke = podbay-bin, mesh = podbay-cli,
# core integration tests = podbay-core.
has crates/bin/Cargo.toml 'name = "podbay-bin"'
has crates/bin/Cargo.toml 'name = "podbay"'
has crates/cli/Cargo.toml 'name = "podbay-cli"'
has crates/core/Cargo.toml 'name = "podbay-core"'
has crates/core/build.rs 'PODBAY_ENV'

if [ ${#bad[@]} -gt 0 ]; then
  echo "pb-ci: the Pod Bay build layout changed, so the CI image may no longer match:"
  printf '  - %s\n' "${bad[@]}"
  echo "pb-ci: update skills/pb-ci/Dockerfile (Rust version, system libraries), layout.sh and inner.sh in podbay-kit, then rerun."
  exit 3
fi
exit 0
