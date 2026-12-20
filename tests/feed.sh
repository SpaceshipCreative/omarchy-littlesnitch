#!/usr/bin/env bash
# Checks the shared activity feed without a display or a daemon.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
: "${OMARCHY_PATH:?This test needs Omarchy Shell}"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/config/plugin" "$tmp/settings"
ln -s "$OMARCHY_PATH/shell/Commons" "$OMARCHY_PATH/shell/Ui" "$tmp/config/"
cp tests/FeedCheck.qml "$tmp/config/shell.qml"
cp -R ./*.qml Display.js qmldir i18n "$tmp/config/plugin/"
# Reports the filter on and never confirms a change.
cat > "$tmp/config/plugin/snitch-bridge" <<'STUB'
#!/bin/bash
echo '{"channel":0,"status":"online","ready":true,"disabled":false,"rx":0,"tx":0,"end":1,"chart":[]}'
while IFS= read -r _; do :; done
STUB
chmod +x "$tmp/config/plugin/snitch-bridge"
env -u WAYLAND_DISPLAY XDG_CONFIG_HOME="$tmp/settings" XDG_RUNTIME_DIR="$tmp" XDG_CACHE_HOME="$tmp/cache" QT_QPA_PLATFORM=offscreen \
  timeout 20 quickshell -p "$tmp/config" --no-color 2>&1 | tee "$tmp/test.log"
grep -q 'PASS feed' "$tmp/test.log"
