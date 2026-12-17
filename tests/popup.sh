#!/usr/bin/env bash
# Run in an unlocked Omarchy desktop. The test opens a temporary layer-shell
# bar and popup for a few seconds. The bridge below only serves fixture data.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
: "${WAYLAND_DISPLAY:?This test needs a Wayland session}"
: "${OMARCHY_PATH:?This test needs Omarchy Shell}"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/config/plugin" "$tmp/settings"
ln -s "$OMARCHY_PATH/shell/Commons" "$OMARCHY_PATH/shell/Ui" "$tmp/config/"
cp tests/PopupCheck.qml "$tmp/config/shell.qml"
cp -R ./*.qml Display.js qmldir i18n "$tmp/config/plugin/"
cat > "$tmp/config/plugin/snitch-bridge" <<'STUB'
#!/bin/bash
echo '{"channel":0,"status":"online","ready":true,"disabled":false,"rx":0,"tx":0,"end":1,"chart":[]}'
while IFS= read -r line; do
  if [[ $line == *'"kind":"subscribe"'* ]]; then
    jq -cn --argjson ch "$(jq -r .channel <<<"$line")" \
      '{channel:$ch,status:"online",recent:[],apps:[],hosts:[],rules:[],lists:[]}'
  fi
done
STUB
chmod +x "$tmp/config/plugin/snitch-bridge"
XDG_CONFIG_HOME="$tmp/settings" QT_QPA_PLATFORM=wayland \
  timeout 12 quickshell -p "$tmp/config" --no-color 2>&1 | tee "$tmp/test.log"
grep -q 'PASS popup' "$tmp/test.log"
