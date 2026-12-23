#!/usr/bin/env bash
# Simulator screenshots of the demo tour. Run after building the app for the simulator into build/sim.
# Usage: sim-shots.sh "<device name>" <out dir>
# The app's tour (Gigsieve/App/ShotsTour.swift) writes each screen's name to Documents/shots/ready; this script
# takes the screenshot and answers in Documents/shots/next.
set -euo pipefail
NAME_DEV=$1; OUT=$2
BUNDLE=com.heyobi.gigsieve
mkdir -p "$OUT"
DEV=$(bash scripts/sim-device.sh "$NAME_DEV")
echo "simulator $NAME_DEV $DEV"
xcrun simctl boot "$DEV" || true
xcrun simctl bootstatus "$DEV" -b
xcrun simctl status_bar "$DEV" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || true
APP=$(find build/sim/Build/Products -name "Gigsieve.app" -path "*iphonesimulator*" | head -1)
xcrun simctl uninstall "$DEV" "$BUNDLE" || true
xcrun simctl install "$DEV" "$APP"
xcrun simctl launch "$DEV" "$BUNDLE" -shots
DATA=$(xcrun simctl get_app_container "$DEV" "$BUNDLE" data)
for i in $(seq 1 600); do
  if [ -f "$DATA/Documents/shots/ready" ]; then
    NAME=$(cat "$DATA/Documents/shots/ready")
    [ "$NAME" = "done" ] && { echo "tour finished"; break; }
    if [ ! -f "$OUT/$NAME.png" ]; then
      sleep 1
      xcrun simctl io "$DEV" screenshot "$OUT/$NAME.png" || echo "screenshot failed for $NAME"
      echo "saved $NAME"
    fi
    printf '%s' "$NAME" > "$DATA/Documents/shots/next"
  fi
  sleep 1
done
ls -la "$OUT"
xcrun simctl shutdown "$DEV" || true
