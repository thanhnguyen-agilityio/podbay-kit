# Local CI image for Pod Bay. Rust is pinned: the repo has no rust-toolchain file or rust-version,
# so this matches the compiler the team builds with. Change it together with layout.sh.
FROM rust:1.99.1-slim-trixie

# git: build.rs reads the commit. tmux: mesh tests. curl: the updater and its tests. X11/Wayland/GL/xkbcommon: eframe and egui_kittest.
# python3: the craftpad hook tests run tools/craftpad/hook.py. procps: kill, for the mesh test that sends SIGINT.
# mesa-vulkan-drivers: software GPU (lavapipe) for wgpu if a test needs one.
# pbci: the tests run as this user (entry.sh), because Pod Bay refuses to start Claude Code as root. It owns
# CARGO_HOME (cargo writes its locks there) and the volume mount points, so a new named volume starts owned by it.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl git tmux pkg-config python3 procps \
      libxkbcommon-dev libwayland-dev libx11-dev libxcursor-dev libxrandr-dev libxi-dev \
      libgl1-mesa-dev libegl1-mesa-dev mesa-vulkan-drivers libvulkan1 \
 && rm -rf /var/lib/apt/lists/* \
 && rustup component add clippy \
 && cargo install --locked cargo-nextest --version 0.9.152 \
 && rm -rf /usr/local/cargo/registry /usr/local/cargo/git \
 && git config --system --add safe.directory '*' \
 && useradd --create-home --uid 1000 --user-group pbci \
 && mkdir -p /target /usr/local/cargo/registry /usr/local/cargo/git \
 && chown pbci:pbci /target /usr/local/cargo /usr/local/cargo/registry /usr/local/cargo/git

ENV CARGO_TARGET_DIR=/target PODBAY_ENV=local CARGO_TERM_COLOR=never
WORKDIR /src
