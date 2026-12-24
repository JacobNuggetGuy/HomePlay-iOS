#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
xcodebuild -version
echo "::notice::Building with $(xcodebuild -version | head -1), iOS $(xcrun --sdk iphoneos --show-sdk-version)"
app=dist/Payload/HomePlay.app
mkdir -p "$app"
xcrun --sdk iphoneos swiftc -parse-as-library -target arm64-apple-ios17.0 -sdk "$sdk" -O -whole-module-optimization src/*.swift -o "$app/HomePlay" -framework Foundation -framework UIKit -framework SwiftUI
cp Info.plist "$app/"
python3 scripts/configure-google.py "$app/Info.plist"
cp docs/Icon-120.png "$app/Icon@2x.png"
cp docs/Icon-180.png "$app/Icon@3x.png"
python3 scripts/dash-fixture.py "$app/DASHExperiment.html"
cp assets/DASHExperiment/DASHJS-LICENSE.md assets/DASHExperiment/DASHJS-NOTICES.txt assets/DASHExperiment/VOSK-LICENSE.txt assets/DASHExperiment/SAMPLE-CREDITS.txt "$app/"
plutil -lint "$app/Info.plist"
(cd dist && zip -qry -FS HomePlay-unsigned.ipa Payload/HomePlay.app)
zip -qj -FS dist/HomePlay-source.zip src/*.swift
unzip -tq dist/HomePlay-source.zip
unzip -tq dist/HomePlay-unsigned.ipa
