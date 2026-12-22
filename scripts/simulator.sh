#!/bin/bash
# Smoke-test the same files included in the BuildBox source import, without a signing identity.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
device=$(xcrun simctl list -j devices available | python3 -c '
import sys,json
devices=json.load(sys.stdin)["devices"]
for runtime in sorted(devices,reverse=True):
    if "iOS-" not in runtime: continue
    for dev in devices[runtime]:
        if dev["name"].startswith("iPhone"):
            print(dev["udid"])
            sys.exit()
sys.exit("No iPhone simulator installed")
')
xcrun simctl boot "$device"
trap 'xcrun simctl shutdown "$device" || true' EXIT
app=.build/HomePlay.app
mkdir -p "$app"
cp Info.plist "$app"/
python3 scripts/configure-google.py "$app/Info.plist"
cp docs/Icon-120.png "$app/Icon@2x.png"
cp docs/Icon-180.png "$app/Icon@3x.png"
xcrun --sdk iphonesimulator swiftc -parse-as-library -target "$(uname -m)-apple-ios17.0-simulator" -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" src/*.swift -o "$app/HomePlay"
codesign --force --sign - "$app"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
pid=$(xcrun simctl launch "$device" com.jacobnuggetguy.homeplay | awk '{print $NF}')
sleep 14
kill -0 "$pid"
xcrun simctl io "$device" screenshot .build/Home.png
echo "::notice::HomePlay remained running after launch on $(xcrun simctl list devices booted | grep iPhone | head -1)."
data=$(xcrun simctl get_app_container "$device" com.jacobnuggetguy.homeplay data)
python3 - "$data" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1]) / "Library/Application Support/HomePlay/library.json"
recent = json.loads(path.read_text())[0]["library"]["recent"] if path.exists() else []
if recent:
    print(f"::notice::Simulator saved {len(recent)} Home feed IDs.")
else:
    print("::notice::No feed sample saved at capture time. Live data not confirmed.")
PY
