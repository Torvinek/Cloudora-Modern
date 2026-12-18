#!/usr/bin/env bash
set -euo pipefail
device="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; devices=[d for group in json.load(sys.stdin)["devices"].values() for d in group if "iPhone" in d["name"]]; print(next((d for d in devices if "SE" in d["name"]), devices[0])["udid"])')"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcodebuild -project Cloudora.xcodeproj -scheme Cloudora -configuration Debug -destination "id=$device" -derivedDataPath build/Simulator build
xcrun simctl install "$device" build/Simulator/Build/Products/Debug-iphonesimulator/Cloudora.app
xcrun simctl launch "$device" pl.torvin.cloudora -AppleLanguages '(pl)'
sleep 4
xcrun simctl io "$device" screenshot repository/screenshots/login.png
xcrun simctl list devices booted
