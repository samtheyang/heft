#!/bin/bash
# Fills a simulator with test photos and videos, runs the unit tests, then uses the app and saves
# a screenshot of each step in build/shots. iCloud downloads cannot be tested in a simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f Heft/Resources/Assets.xcassets/AppIcon.appiconset/icon.png ] || python3 tools/make_icon.py
rm -rf build/shots build/media && mkdir -p build/shots
# IOS picks the iOS version to test, such as 18.2. The default is the newest one installed.
if [ -n "${IOS:-}" ]; then
  runtime="com.apple.CoreSimulator.SimRuntime.iOS-${IOS//./-}"
  xcrun simctl list runtimes | grep -q "$runtime" || xcodebuild -downloadPlatform iOS -buildVersion "$IOS"
  device=$(xcrun simctl create "Heft $IOS" com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$runtime")
else
  device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [d["udid"] for r, ds in sorted(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in ds if d["name"].startswith("iPhone")]
print(found[-1])')
fi
xcrun simctl list devices | grep -B99 "$device" | grep -E "^-- iOS|$device" | tail -2
swift tools/make_media.swift build/media
xcrun simctl bootstatus "$device" -b
xcrun simctl addmedia "$device" build/media/*

failed=0
TEST_RUNNER_SHOTS_DIR="$PWD/build/shots" xcodebuild test -project Heft.xcodeproj -scheme Heft \
  -destination "id=$device" -derivedDataPath build/sim -parallel-testing-enabled NO CODE_SIGN_IDENTITY=- || failed=1

# Sizes must be read once. The app logs "Sizes: N saved, N new, N changed" each time it looks.
xcrun simctl spawn "$device" log show --last 30m --style compact --predicate 'subsystem == "app.heft.photos"' |
  grep -o 'Sizes: .*' | tee build/shots/size-reads.txt
python3 - <<'PY'
import re
new = [int(n) for n in re.findall(r"(\d+) new", open("build/shots/size-reads.txt").read())]
assert new and new[0] > 0, "The first launch read nothing"
assert len(new) > 3 and not any(new[1:]), f"Sizes were read again: {new}"
print("Sizes were read once:", new)
PY
exit "$failed"
