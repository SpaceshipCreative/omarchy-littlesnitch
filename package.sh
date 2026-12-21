#!/usr/bin/env bash
# Build the two runtime archives from the checked-in release executables.
set -euo pipefail
cd -- "$(dirname -- "$0")"
export LC_ALL=C
id=$(jq -er .id manifest.json)
version=$(jq -er .version manifest.json)
[[ $id == spacedragon.littlesnitch && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
cargo_version=$(sed -n 's/^version = "\(.*\)"$/\1/p' backend/Cargo.toml | head -n 1)
if [[ $cargo_version != "$version" ]]; then
  echo "backend/Cargo.toml has version $cargo_version but manifest.json has $version" >&2
  exit 1
fi
source=$(backend/source-hash.sh)
mkdir -p dist
archives=()
for arch in aarch64 x86_64; do
  bridge="bin/$arch/snitch-bridge"
  machine=$(file -b "$bridge")
  case "$arch:$machine" in
    aarch64:ELF\ 64-bit*ARM\ aarch64*|x86_64:ELF\ 64-bit*x86-64*) ;;
    *) echo "Wrong or missing executable for $arch ($machine)" >&2; exit 1 ;;
  esac
  [[ -x $bridge && ! -L $bridge ]]
  if ! grep -qaF "$source" "$bridge"; then
    echo "$bridge was not built from the current source. Run ./build.sh for $arch." >&2
    exit 1
  fi
  archive="$id-$version-linux-$arch.tar.gz"
  # The standalone archives start the one native binary directly from QML.
  tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
    --transform="s|^bin/$arch/||;s|^|$id/|" -cf - \
    BarWidget.qml ControlCenter.qml LocalFeed.qml Plain.qml QuickBlock.qml Snitch.qml TrafficChart.qml \
    Background.qml SecurityHistory.qml ConnectionReview.qml ProfileTask.qml profile_connection.py Display.js qmldir manifest.json \
    i18n/en.json README.md preview.png LICENSE THIRD-PARTY.txt "$bridge" \
    | gzip -n -9 > "dist/$archive"
  archives+=("$archive")
done
cd dist
sha256sum "${archives[@]}" > SHA256SUMS
sha256sum --check SHA256SUMS
