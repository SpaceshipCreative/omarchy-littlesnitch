#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
# Keep Cargo artifacts out of Omarchy's watched plugin directory.
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/spacedragon.littlesnitch/target}"
cargo build --manifest-path backend/Cargo.toml --release --locked
install -m 755 "$CARGO_TARGET_DIR/release/snitch-bridge" ./snitch-bridge.new
mv -f ./snitch-bridge.new ./snitch-bridge
