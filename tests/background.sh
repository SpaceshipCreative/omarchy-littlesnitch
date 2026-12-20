#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/config/plugin" "$tmp/cache/spacedragon.littlesnitch"
ln -s "$OMARCHY_PATH/shell/Commons" "$OMARCHY_PATH/shell/Ui" "$tmp/config/"
cp tests/BackgroundCheck.qml "$tmp/config/shell.qml"
cp -R ./*.qml Display.js profile_connection.py qmldir i18n "$tmp/config/plugin/"
printf 'example.org\n' > "$tmp/cache/spacedragon.littlesnitch/hagezi.txt"
env -u WAYLAND_DISPLAY XDG_CONFIG_HOME="$tmp/settings" XDG_RUNTIME_DIR="$tmp" XDG_CACHE_HOME="$tmp/cache" \
  QT_QPA_PLATFORM=offscreen timeout 15 quickshell -p "$tmp/config" --no-color 2>&1 | tee "$tmp/log"
grep -q 'PASS background' "$tmp/log"
