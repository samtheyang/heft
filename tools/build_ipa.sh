#!/bin/bash
# Builds build/Heft-unsigned.ipa. Needs a Mac with Xcode 16 or newer. No Apple account needed.
# The IPA carries no signature, so the tool that installs it has to sign it. See README.md.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f Heft/Resources/Assets.xcassets/AppIcon.appiconset/icon.png ] || python3 tools/make_icon.py
rm -rf build && mkdir -p build/Payload

xcodebuild build -project Heft.xcodeproj -scheme Heft -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/derived \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""

cp -R build/derived/Build/Products/Release-iphoneos/Heft.app build/Payload/
(cd build && zip -qry Heft-unsigned.ipa Payload && rm -rf Payload)

# Fail here, not on the phone, if the package is missing what iOS needs.
listing=$(unzip -l build/Heft-unsigned.ipa)
for file in Heft Info.plist Assets.car PrivacyInfo.xcprivacy; do
  grep -q "Payload/Heft.app/$file\$" <<<"$listing" || { echo "Missing $file in the IPA" >&2; exit 1; }
done
ls -lh build/Heft-unsigned.ipa
