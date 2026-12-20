#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/config/plugin" "$tmp/settings/omarchy"
ln -s "$OMARCHY_PATH/shell/Commons" "$OMARCHY_PATH/shell/Ui" "$tmp/config/"
cp tests/HistoryCheck.qml "$tmp/config/shell.qml"
cp -R ./*.qml Display.js qmldir i18n "$tmp/config/plugin/"
for phase in write read erased; do
  env -u WAYLAND_DISPLAY HISTORY_TEST="$phase" XDG_CONFIG_HOME="$tmp/settings" XDG_RUNTIME_DIR="$tmp" XDG_CACHE_HOME="$tmp/cache" \
    QT_QPA_PLATFORM=offscreen timeout 8 quickshell -p "$tmp/config" --no-color 2>&1 | tee "$tmp/log"
  grep -q "PASS history $phase" "$tmp/log"
  file="$tmp/settings/omarchy/spacedragon.littlesnitch.ini"
  test -f "$file"
  if grep -q 'private' "$file"; then exit 1; fi
done
