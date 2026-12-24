#!/bin/bash
# Build, sign, install and launch the development copy on a paired iPhone.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
out="$PWD/.build/mobile/xcode"
mkdir -p "$out"
device=${1:-}
if [[ -z "$device" ]]; then
  xcrun devicectl list devices --json-output "$out/devices.json" --quiet
  device=$(python3 - "$out/devices.json" <<'PY'
import json, sys
phones = [d["hardwareProperties"]["udid"] for d in json.load(open(sys.argv[1]))["result"]["devices"]
          if d["hardwareProperties"]["deviceType"] == "iPhone"
          and d["connectionProperties"].get("tunnelState") == "connected"]
if len(phones) != 1:
    sys.exit("Connect one iPhone or pass the phone UDID as an argument.")
print(phones[0])
PY
)
fi
xcodebuild -quiet -project Mobile/OpenBoard.xcodeproj -scheme OpenBoard -configuration Debug \
  -destination "id=$device" -derivedDataPath "$out" -allowProvisioningUpdates \
  -allowProvisioningDeviceRegistration build
app="$out/Build/Products/Debug-iphoneos/OpenBoard.app"
xcrun devicectl device install app --device "$device" "$app"
xcrun devicectl device process launch --device "$device" --terminate-existing \
  "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")"
