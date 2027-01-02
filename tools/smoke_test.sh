#!/bin/bash
# Fills a simulator with test photos and videos, runs the unit tests, then uses the app and saves
# a screenshot of each step in build/shots. iCloud downloads cannot be tested in a simulator.
#
# Arguments pick the tests in WalkthroughTests to run, such as test1Scrubbing. None means all of them.
# tools/affected_tests.py names the ones that a change can break.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f Heft/Resources/Assets.xcassets/AppIcon.appiconset/icon.png ] || python3 tools/make_icon.py
rm -rf build/shots && mkdir -p build/shots
# The version on the phone that the app is made for. GitHub's Macs come without it.
IOS=${IOS:-18.2}
runtime="com.apple.CoreSimulator.SimRuntime.iOS-${IOS//./-}"
xcrun simctl list runtimes | grep -q "$runtime" || xcodebuild -downloadPlatform iOS -buildVersion "$IOS" | tail -1
echo "iOS $IOS is here after $SECONDS s"
device=$(xcrun simctl create "Heft $IOS" com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$runtime")
xcrun simctl list devices | grep -B99 "$device" | grep -E "^-- iOS|$device" | tail -2

# The simulator starts and gets its photos while the app compiles. Neither needs the other.
(
  # Without this the first start makes the same files on the side, and takes half an hour instead of three minutes.
  xcrun simctl runtime dyld_shared_cache update "$runtime" > /dev/null
  echo "iOS $IOS is ready to start after $SECONDS s"
  xcrun simctl boot "$device"
  # A copy kept from an earlier run saves half a minute.
  [ -d build/media ] || { swift tools/make_media.swift build/media.new && mv build/media.new build/media; }
  xcrun simctl bootstatus "$device" -b
  xcrun simctl addmedia "$device" build/media/*
  echo "The simulator is ready after $SECONDS s"
) &
simulator=$!
test_options=(-project Heft.xcodeproj -scheme Heft -destination "id=$device" -derivedDataPath build/sim)
# Named, the simulator would be started by Xcode before it is ready.
xcodebuild build-for-testing -project Heft.xcodeproj -scheme Heft -destination "generic/platform=iOS Simulator" \
  -derivedDataPath build/sim ARCHS=arm64 CODE_SIGN_IDENTITY=-
echo "Compiled after $SECONDS s"
wait "$simulator"

only=(-only-testing:HeftTests)
if [ $# = 0 ]; then only+=(-only-testing:HeftUITests); fi
for name in "$@"; do only+=("-only-testing:HeftUITests/WalkthroughTests/$name"); done

# A test that never ends is stopped after 20 minutes, which is longer than Photos has ever kept one waiting.
failed=0
# A test asks for a recording by making a file named "record" that holds a name for it, and removes the file
# when it is done. "recording" tells it that the camera is rolling, and is gone once the film is saved.
signal="$PWD/build/shots/record"
while :; do
  until [ -s "$signal" ]; do sleep 0.1; done
  xcrun simctl io "$device" recordVideo --codec h264 --force "build/shots/$(cat "$signal").mp4" 2> build/recorder.log &
  until grep -q "Recording started" build/recorder.log; do sleep 0.1; done
  touch "${signal}ing"
  while [ -e "$signal" ]; do sleep 0.1; done
  kill -INT $! && wait $! || true
  rm "${signal}ing"
done &
recorder=$!
TEST_RUNNER_SHOTS_DIR="$PWD/build/shots" xcodebuild test-without-building "${test_options[@]}" \
  -parallel-testing-enabled NO "${only[@]}" \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 1200 || failed=1
echo "Tested after $SECONDS s"
# A test that failed on camera leaves the recording running.
rm -f "$signal"
while [ -e "${signal}ing" ]; do sleep 0.1; done
kill "$recorder" 2>/dev/null || true

cp ~/Library/Logs/DiagnosticReports/Heft*.ips build/shots/ 2>/dev/null || true

# Sizes must be read once. The app logs "Sizes: N saved, N new, N changed" each time it looks.
xcrun simctl spawn "$device" log show --last 30m --style compact --predicate 'subsystem == "app.heft.photos"' |
  grep 'Sizes: ' | tee build/shots/app-log.txt
python3 - <<'PY'
import re
# One list for each launch, told apart by process number.
launches = {}
for pid, new in re.findall(r"Heft\[(\d+):.*?(\d+) new", open("build/shots/app-log.txt").read()):
    launches.setdefault(pid, []).append(int(new))
first, *later = launches.values()
assert first[0] > 0, "The first launch read nothing"
assert not any(map(any, later)), f"A later launch read sizes again: {launches}"
print("Sizes were read once:", launches)
PY
exit "$failed"
