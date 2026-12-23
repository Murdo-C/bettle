#!/bin/bash
# Build, install over the old copy, launch, and confirm it stays running.
set -euo pipefail
cd "$(dirname "$0")/.."

LOCAL_CFG="Config/LocalSigning.xcconfig"
if [ ! -f "$LOCAL_CFG" ]; then
  echo "Missing $LOCAL_CFG. Copy Config/LocalSigning.xcconfig.example and set BETTLE_TEAM_ID and BETTLE_BUNDLE_ID." >&2
  exit 1
fi

read_cfg() {
  awk -F= -v k="$1" '$1 ~ "^[[:space:]]*" k "[[:space:]]*$" { gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2 }' "$LOCAL_CFG" | tail -n 1
}

TEAM_ID=$(read_cfg BETTLE_TEAM_ID)
BUNDLE=$(read_cfg BETTLE_BUNDLE_ID)
if [ -z "$TEAM_ID" ] || [ "$TEAM_ID" = "YOUR_TEAM_ID" ]; then
  echo "Set a valid BETTLE_TEAM_ID in $LOCAL_CFG before installing to a device." >&2
  exit 1
fi
if [ -z "$BUNDLE" ] || [ "$BUNDLE" = "com.example.bettle" ] || [ "$BUNDLE" = "com.yourname.bettle" ]; then
  echo "Set your own BETTLE_BUNDLE_ID (not placeholder) in $LOCAL_CFG before installing." >&2
  exit 1
fi

APP=Bettle
OUT="${BETTLE_DERIVED_DATA:-DerivedData.noindex}"
WAIT="${PHONE_WAIT:-300}"
LOG="$OUT/phone.log"; mkdir -p "$OUT"; : >"$LOG"
fail() { grep -E 'error:|ERROR:|FailureReason' "$LOG" | sort -u | head -20 || true; echo "$1 failed. Log: $LOG" >&2; exit 1; }
find_phone() {
  xcrun devicectl list devices --json-output "$OUT/devices.json" >>"$LOG" 2>&1 || true
  python3 -c 'import json, sys
d = [x["hardwareProperties"] for x in json.load(open(sys.argv[1]))["result"]["devices"]
     if x["hardwareProperties"].get("reality") == "physical"
     and x["hardwareProperties"].get("deviceType") == "iPhone"
     and x["connectionProperties"].get("pairingState") == "paired"
     and x["connectionProperties"].get("tunnelState") != "unavailable"]
print(d[0]["udid"] if d else "")' "$OUT/devices.json" 2>/dev/null || true
}
UDID=$(find_phone) waited=0
while [ -z "$UDID" ]; do
  [ "$waited" -lt "$WAIT" ] || { echo "No iPhone connected. Plug it in, unlock it and trust this Mac." >&2; exit 1; }
  [ "$waited" -gt 0 ] || echo "No iPhone connected yet. Plug it in and unlock it; waiting up to $WAIT seconds..."
  sleep 5; waited=$((waited + 5)); UDID=$(find_phone)
done
xcodebuild -scheme "$APP" -destination "id=$UDID" -derivedDataPath "$OUT" \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build >>"$LOG" 2>&1 || fail Build
(xcrun devicectl device install app --device "$UDID" "$OUT/Build/Products/Debug-iphoneos/$APP.app" || \
 xcrun devicectl device install app --device "$UDID" "$OUT/Build/Products/Debug-iphoneos/$APP.app") >>"$LOG" 2>&1 || fail Install
# Installing works on a locked phone; launching doesn't, so wait there for the unlock.
launch() { xcrun devicectl device process launch --terminate-existing --device "$UDID" "$BUNDLE" >"$OUT/launch.log" 2>&1; }
waited=0
until launch; do
  cat "$OUT/launch.log" >>"$LOG"
  grep -qE 'Locked|could not be, unlocked' "$OUT/launch.log" || fail Launch
  [ "$waited" -lt "$WAIT" ] || fail "Launch (the phone stayed locked)"
  [ "$waited" -gt 0 ] || echo "Installed. The phone is locked: unlock it to launch $APP; waiting up to $WAIT seconds..."
  sleep 5; waited=$((waited + 5))
done
cat "$OUT/launch.log" >>"$LOG"
sleep 5
RUNNING=$(xcrun devicectl device info processes --device "$UDID" 2>>"$LOG") || fail "Process check"
grep -qF "$APP.app/$APP" <<<"$RUNNING" || {
  echo "$APP quit within 5 seconds. Crash reports: xcrun devicectl device info files --device $UDID --domain-type systemCrashLogs" >&2; exit 1; }
echo "$APP is running on the iPhone."
