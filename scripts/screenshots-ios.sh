#!/bin/bash
# Gnimu Monitor
# Copyright (C) 2026 Chris Halstead
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Captures documentation screenshots from ONE headless iOS simulator, kept
# light on memory: no Simulator.app window, one device booted at a time, shut
# down at the end. Each shot relaunches the debug app with demo launch
# arguments (see DemoData.swift), waits for it to settle, and checks the
# capture is not blank before keeping it.
#
#   scripts/screenshots-ios.sh iphone|ipad [shot-name ...]
#
# Needs a debug simulator build first:
#   xcodebuild -project GnimuMonitor/GnimuMonitor.xcodeproj -scheme GnimuMonitor \
#     -configuration Debug -destination 'generic/platform=iOS Simulator' \
#     -derivedDataPath build/sim -jobs 2 build CODE_SIGNING_ALLOWED=NO
#
# Output goes to build/screenshots/<kind>/ for review; nothing in
# screenshots/ is touched.

set -u
cd "$(dirname "$0")/.."

KIND="${1:?usage: $0 iphone|ipad [shot ...]}"; shift
case "$KIND" in
  iphone) DEVICE_NAME="${DEVICE_NAME:-iPhone 17}" ;;
  ipad)   DEVICE_NAME="${DEVICE_NAME:-iPad Air 11-inch (M4)}" ;;
  *) echo "unknown kind: $KIND"; exit 2 ;;
esac
RUNTIME="${RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}"
APP="build/sim/Build/Products/Debug-iphonesimulator/Gnimu Monitor.app"
BUNDLE=us.c20d.GnimuMonitor
OUT="build/screenshots/$KIND"
SETTLE="${SETTLE:-12}"          # seconds after launch before the capture
mkdir -p "$OUT"
[ -d "$APP" ] || { echo "no build at $APP"; exit 1; }

# Shot name | launch arguments. Map shots get longer to load tiles.
SHOTS=(
  "map-panel|-demoMonitor -startPanel map"
  "data-panel|-demoMonitor -startPanel data"
  "fix-rate-panel|-demoMonitor -startPanel fixRate"
  "device-panel|-demoMonitor -startPanel device"
  "control-panel|-demoMonitor -startPanel control"
  "capture-panel|-demoMonitor -startPanel capture"
  "can-vehicle-panel|-demoMonitor -demoDevice can -startPanel vehicle"
  "can-stream-panel|-demoMonitor -demoDevice can -startPanel streamHealth"
  "can-device-panel|-demoMonitor -demoDevice can -startPanel device"
  "can-control-panel|-demoMonitor -demoDevice can -startPanel control"
  "can-control-unpaired-panel|-demoMonitor -demoDevice can-unpaired -startPanel control"
  "can-waiting-vehicle-panel|-demoMonitor -demoDevice can-waiting -startPanel vehicle"
  "restart-notice|-demoNotice"
)

UDID=$(xcrun simctl list devices available -j | /usr/bin/python3 -I -c '
import json, sys
name, runtime = sys.argv[1], sys.argv[2]
devs = json.load(sys.stdin)["devices"].get(runtime, [])
print(next((d["udid"] for d in devs if d["name"] == name), ""))' "$DEVICE_NAME" "$RUNTIME")
[ -n "$UDID" ] || { echo "no simulator named '$DEVICE_NAME' on $RUNTIME"; exit 1; }

cleanup() { xcrun simctl shutdown all >/dev/null 2>&1; }
trap cleanup EXIT

echo "== $DEVICE_NAME ($UDID)"
xcrun simctl shutdown all >/dev/null 2>&1
xcrun simctl boot "$UDID" || exit 1
echo "waiting for boot to finish..."
xcrun simctl bootstatus "$UDID" -b >/dev/null || exit 1
sleep "${BOOT_SETTLE:-20}"      # let SpringBoard and first-boot work quiet down

xcrun simctl status_bar "$UDID" override --time "9:41" \
  --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active \
  --cellularBars 4 --operatorName '' --batteryState charged --batteryLevel 100
xcrun simctl install "$UDID" "$APP" || exit 1
xcrun simctl privacy "$UDID" grant location "$BUNDLE" >/dev/null 2>&1

# True when the PNG has real content (not one flat colour).
has_content() {
  /usr/bin/python3 -I - "$1" <<'PY'
import sys, zlib, struct
data = open(sys.argv[1], "rb").read()
# Cheap check: a flat image compresses to almost nothing.
idat = b"".join(data[i+8:i+8+struct.unpack(">I", data[i:i+4])[0]]
                for i in range(8, len(data)) if data[i+4:i+8] == b"IDAT")
raw = zlib.decompress(idat)
sys.exit(0 if len(set(raw[::97])) > 12 else 1)
PY
}

shoot() {
  local name="$1" args="$2" wait="$SETTLE"
  [[ "$name" == *map* ]] && wait=$((SETTLE + 8))
  local file="$OUT/$KIND-$name.png"
  for attempt in 1 2; do
    xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1
    sleep 2
    # shellcheck disable=SC2086
    local pid
    pid=$(xcrun simctl launch "$UDID" "$BUNDLE" $args 2>/dev/null | awk '{print $NF}')
    sleep "$wait"
    if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
      echo "  $name: app not running (attempt $attempt)"; continue
    fi
    xcrun simctl io "$UDID" screenshot --mask=ignored "$file" >/dev/null 2>&1
    if [ -s "$file" ] && has_content "$file"; then
      echo "  $name: ok"; return 0
    fi
    echo "  $name: blank capture (attempt $attempt)"
  done
  echo "  $name: FAILED"; return 1
}

FAILED=0
for entry in "${SHOTS[@]}"; do
  name="${entry%%|*}"; args="${entry#*|}"
  if [ $# -gt 0 ]; then
    match=0; for n in "$@"; do [ "$n" = "$name" ] && match=1; done
    [ $match -eq 1 ] || continue
  fi
  shoot "$name" "$args" || FAILED=$((FAILED + 1))
done
xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1
echo "done: $FAILED failed; files in $OUT"
