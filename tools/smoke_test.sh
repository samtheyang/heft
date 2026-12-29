#!/bin/bash
# Fills a simulator with test photos and videos, runs the unit tests, then uses the app and saves
# a screenshot of each step in build/shots. iCloud downloads cannot be tested in a simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f Heft/Resources/Assets.xcassets/AppIcon.appiconset/icon.png ] || python3 tools/make_icon.py
rm -rf build/shots build/media && mkdir -p build/shots
device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [d["udid"] for r, ds in sorted(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in ds if d["name"].startswith("iPhone")]
print(found[-1])')
swift tools/make_media.swift build/media
xcrun simctl bootstatus "$device" -b
xcrun simctl addmedia "$device" build/media/*

TEST_RUNNER_SHOTS_DIR="$PWD/build/shots" xcodebuild test -project Heft.xcodeproj -scheme Heft \
  -destination "id=$device" -derivedDataPath build/sim -parallel-testing-enabled NO CODE_SIGN_IDENTITY=-
