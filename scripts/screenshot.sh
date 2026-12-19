#!/usr/bin/env bash
set -euo pipefail
device="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; devices=[d for group in json.load(sys.stdin)["devices"].values() for d in group if "iPhone" in d["name"]]; print(next((d for d in devices if "SE" in d["name"]), devices[0])["udid"])')"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
cert="$RUNNER_TEMP/ui"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost -addext "subjectAltName=DNS:localhost" -addext "extendedKeyUsage=serverAuth" -keyout "$cert.key" -out "$cert.crt"
xcrun simctl keychain "$device" add-root-cert "$cert.crt"
python3 scripts/ui_server.py "$cert.crt" "$cert.key" &
server=$!
trap 'kill "$server" || true' EXIT
xcodebuild -project Cloudora.xcodeproj -scheme Cloudora -configuration Debug -destination "id=$device" -parallel-testing-enabled NO "ARCHS=$(uname -m)" ONLY_ACTIVE_ARCH=YES -derivedDataPath build/Simulator -resultBundlePath build/UI.xcresult test
xcrun xcresulttool export attachments --path build/UI.xcresult --output-path build/shots
python3 - <<'PY'
import json, shutil
from pathlib import Path
folder = Path("build/shots")
for test in json.loads((folder/"manifest.json").read_text()):
    for item in test["attachments"]:
        for key in ("login", "lock", "pin"):
            if f"Cloudora-{key}" in item["suggestedHumanReadableName"]:
                shutil.copyfile(folder/item["exportedFileName"], f"repository/screenshots/{key}.png")
PY
test -s repository/screenshots/login.png
xcrun simctl list devices booted
