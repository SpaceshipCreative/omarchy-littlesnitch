#!/usr/bin/env bash
# Build the two runtime archives from the checked-in release executables.
set -euo pipefail
cd -- "$(dirname -- "$0")"
export LC_ALL=C
id=$(jq -er .id manifest.json)
version=$(jq -er .version manifest.json)
[[ $id == spacedragon.littlesnitch && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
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
  archive="$id-$version-linux-$arch.tar.gz"
  # The standalone archives start the one native binary directly from QML.
  tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
    --transform="s|^bin/$arch/||;s|^|$id/|" -cf - \
    BarWidget.qml ControlCenter.qml LocalFeed.qml Plain.qml QuickBlock.qml Snitch.qml TrafficChart.qml \
    Display.js qmldir manifest.json i18n/en.json README.md THIRD-PARTY.txt "$bridge" \
    | gzip -n -9 > "dist/$archive"
  archives+=("$archive")
done
cd dist
sha256sum "${archives[@]}" > SHA256SUMS
sha256sum --check SHA256SUMS
