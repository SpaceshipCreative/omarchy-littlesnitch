#!/usr/bin/env bash
# Print the hash that build.sh stamps into snitch-bridge and package.sh checks.
# It covers what goes into the release executable. Tests are left out.
set -euo pipefail
cd -- "$(dirname -- "$0")"
export LC_ALL=C
files=(Cargo.toml Cargo.lock)
for file in src/*.rs; do
  [[ $file == src/tests.rs ]] || files+=("$file")
done
sha256sum -- "${files[@]}" | sha256sum | cut -d ' ' -f 1
