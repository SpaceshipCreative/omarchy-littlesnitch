#!/usr/bin/env bash
# Exercise the popup body with a simulated daemon and local reputation data.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
: "${OMARCHY_PATH:?This test needs Omarchy Shell}"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/config/plugin" "$tmp/settings" "$tmp/cache/spacedragon.littlesnitch"
ln -s "$OMARCHY_PATH/shell/Commons" "$OMARCHY_PATH/shell/Ui" "$tmp/config/"
cp tests/ConnectionsCheck.qml "$tmp/config/shell.qml"
cp -R ./*.qml Display.js qmldir i18n "$tmp/config/plugin/"
cp profile_connection.py "$tmp/config/plugin/worker.py"
# Exercise the real cache and pipe protocol without needing an Ollama server.
cat > "$tmp/config/plugin/profile_connection.py" <<'MODEL'
import json, os, sys, time
sys.path.insert(0, os.path.dirname(__file__))
import worker
def stub(path, request):
    if path == "/api/show":
        return {"details": {"format": "gguf"}, "capabilities": ["tools"]}
    if "tools" in request:
        return {"done": True, "message": {"tool_calls": [{"function": {"name": "check_destination", "arguments": {}}}]}}
    if request["model"] == "slow":
        time.sleep(1)
    answer = {"review": True, "explanation": "<b>Test</b> " + request["model"]}
    return {"done": True, "message": {"content": json.dumps(answer)}}
worker.ollama = stub
worker.run(json.loads(sys.stdin.readline()))
MODEL
printf 'example.org\n192.0.2.7\n' > "$tmp/cache/spacedragon.littlesnitch/hagezi.txt"
cat > "$tmp/config/plugin/snitch-bridge" <<'STUB'
#!/bin/bash
echo '{"channel":0,"status":"online","ready":true,"disabled":false,"rx":1234,"tx":456,"end":1,"chart":[]}'
while IFS= read -r line; do
  jq -c '
    {channel,status:"online"} + (
      if .mode == "policies" then {rules:[],lists:[]}
      elif .kind == "preview" then
        {rules:[],lists:[],review:{item:(.item + {action:"deny",until:((now | floor) + .item.duration)})}}
      elif .kind == "create" and .item.duration == 900 and .item.until > now then
        {rules:[(.item | del(.duration) | . + {id:7,quick:true,disabled:false})],lists:[]}
      elif .kind == "app" and .id == 1 then
        {selected:1,depth:1,current:"Browser",inspector:{row:1,name:"/usr/bin/browser",validApp:true},
         hosts:[{id:2,name:"mail.example.org",indicator:"mail.example.org",last:998},
                {id:3,name:"example.net",indicator:"example.net",last:999}]}
      elif .kind == "drill" then
        {selected:1,depth:2,current:"mail.example.org",
         inspector:{row:2,name:"/usr/bin/browser",validApp:true,dns:"mail.example.org",ip:"192.0.2.7",direction:1,
           observedProtocol:2,observedPort:443,
           decision:{kind:"default",action:"allow",related:false}}}
      elif .kind == "unsubscribe" then empty
      elif .kind == "subscribe" or .kind == "app" then
        {recent:[range(1;48) | {id:.,name:("Browser " + tostring),last:999}],
         apps:[{id:1,name:"Browser",total:512}]}
      else error("Unexpected policy or navigation command") end)
  ' <<<"$line" || exit 1
done
STUB
chmod +x "$tmp/config/plugin/snitch-bridge"
env -u WAYLAND_DISPLAY XDG_CONFIG_HOME="$tmp/settings" XDG_RUNTIME_DIR="$tmp" XDG_CACHE_HOME="$tmp/cache" \
  QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
  timeout 25 quickshell -p "$tmp/config" --no-color 2>&1 | tee "$tmp/test.log"
grep -q 'PASS connections' "$tmp/test.log"
