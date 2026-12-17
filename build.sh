#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
target=${1:-$(rustc --print host-tuple)}
case "$target" in
  aarch64-unknown-linux-gnu|x86_64-unknown-linux-gnu) ;;
  x86_64-unknown-linux-musl)
    export CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER=rust-lld
    ;;
  *) echo "Unsupported Rust target $target" >&2; exit 1 ;;
esac

# Keep Cargo artifacts out of Omarchy's watched plugin directory.
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/spacedragon.littlesnitch/target}"
# package.sh refuses an executable without the current source's stamp.
SNITCH_SOURCE=$(backend/source-hash.sh)
export SNITCH_SOURCE
cargo build --manifest-path backend/Cargo.toml --target "$target" --release --locked
dest="bin/${target%%-*}/snitch-bridge"
install -Dm755 "$CARGO_TARGET_DIR/$target/release/snitch-bridge" "$dest.new"
mv -f "$dest.new" "$dest"
