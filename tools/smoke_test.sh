#!/bin/bash
# Runs the unit tests in a simulator, then launches the app on a real photo library and
# saves build/smoke.png. Fails if the app is not still running after 20 seconds.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f Heft/Resources/Assets.xcassets/AppIcon.appiconset/icon.png ] || python3 tools/make_icon.py
mkdir -p build
device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [d["udid"] for r, ds in sorted(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in ds if d["name"].startswith("iPhone")]
print(found[-1])')
xcodebuild test -project Heft.xcodeproj -scheme Heft -destination "id=$device" \
  -derivedDataPath build/sim CODE_SIGNING_ALLOWED=NO

xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" build/sim/Build/Products/Debug-iphonesimulator/Heft.app
xcrun simctl privacy "$device" grant photos app.heft.photos
xcrun simctl addmedia "$device" Heft/Resources/Assets.xcassets/AppIcon.appiconset/icon.png
pid=$(xcrun simctl launch "$device" app.heft.photos | awk '{print $2}')
sleep 20
xcrun simctl io "$device" screenshot build/smoke.png
kill -0 "$pid" || { echo "Heft crashed after launch" >&2; exit 1; }
echo "Heft is running as $pid"
