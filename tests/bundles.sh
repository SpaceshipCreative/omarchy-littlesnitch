#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
id=$(jq -er .id manifest.json)
version=$(jq -er .version manifest.json)

# Stand in for uname and the two processes to exercise both launch paths on any CPU.
fixture="$tmp/plugin with spaces"
mkdir -p "$fixture"
cp snitch-bridge "$fixture/"
printf '%s\n' '#!/bin/sh' 'echo "$TEST_ARCH"' > "$tmp/uname"
chmod +x "$tmp/uname"
launch() {
  TEST_ARCH="$1" PATH="$tmp:$PATH" "$fixture/snitch-bridge" "two words"
}
if launch unsupported 2>/dev/null; then exit 1; fi

./package.sh
for arch in aarch64 x86_64; do
  mkdir -p "$fixture/bin/$arch" "$tmp/$arch"
  stub="$fixture/bin/$arch/snitch-bridge"
  printf '%s\n' '#!/bin/sh' "echo $arch \"\$1\"" > "$stub"
  chmod +x "$stub"
  [[ $(launch "$arch") == "$arch two words" ]]

  tar -xzf "dist/$id-$version-linux-$arch.tar.gz" -C "$tmp/$arch"
  plugin="$tmp/$arch/$id"
  [[ -x $plugin/snitch-bridge && ! -e $plugin/bin ]]
  cmp "bin/$arch/snitch-bridge" "$plugin/snitch-bridge"
  for path in *.qml *.js profile_connection.py qmldir manifest.json i18n/*.json README.md preview.png LICENSE THIRD-PARTY.txt; do
    cmp "$path" "$plugin/$path"
  done
  omarchy plugin validate "$plugin"
  echo "Validated $arch launcher and archive"
done
