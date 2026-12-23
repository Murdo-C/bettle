# Building Bettle

You can follow these steps yourself or pass this file directly to a coding agent.

## Rules for Coding Agents

1. Never ask the user to paste Apple ID passwords, signing certificates, or secrets into chat.
2. Ask the user before enabling anything that costs money (such as a paid Apple Developer membership).
3. If a build, signing, or device step fails, stop and report the exact error instead of silently editing entitlements or skipping safety checks.
4. Never send a `POWER_ON` Bluetooth command to a physical kettle during automated testing unless the user explicitly confirms there is at least 333 ml of water in the kettle and they are watching it.

## Requirements

- macOS with Xcode 16 or later (built and tested with Swift 6.0)
- iOS 18.0+ iPhone (paired with your Mac with Developer Mode enabled)
- Optional: watchOS 11.0+ Apple Watch paired with that iPhone
- Optional for live verification: Fellow Stagg EKG+ Bluetooth kettle

## Steps

### 1. Configure local signing

Copy the example signing config and fill in your 10-character Apple Developer Team ID and your own reverse-DNS bundle identifier:

```sh
cp Config/LocalSigning.xcconfig.example Config/LocalSigning.xcconfig
```

Edit `Config/LocalSigning.xcconfig`:

```xcconfig
BETTLE_TEAM_ID = YOUR_10_CHAR_TEAM_ID
BETTLE_BUNDLE_ID = com.yourname.bettle
```

`Config/LocalSigning.xcconfig` is gitignored so your Team ID and bundle identifier never enter git.

**Expected result:** `Config/LocalSigning.xcconfig` exists with a real Team ID and a unique bundle ID (not `com.example.bettle`).

### 2. Verify unsigned compilation and unit tests

Run the unit test build for iOS and compile both the iOS and watchOS schemes:

```sh
xcodebuild -scheme Bettle \
  -destination "generic/platform=iOS" \
  -derivedDataPath DerivedData.noindex \
  CODE_SIGNING_ALLOWED=NO \
  build-for-testing

xcodebuild -scheme BettleWatch \
  -destination "generic/platform=watchOS" \
  -derivedDataPath DerivedData.noindex \
  CODE_SIGNING_ALLOWED=NO \
  build
```

You can also run the pure-Swift safety, protocol, sensor guard, and estimator checks directly on macOS without booting a simulator, or run `BettleTests` in Xcode (`Cmd+U`).

**Expected result:** Both commands exit `0` with `BUILD SUCCEEDED` and zero compiler errors.

### 3. Build and install on your iPhone

Connect your iPhone (cable or paired Wi-Fi), unlock it, and run:

```sh
./scripts/phone.sh
```

The script refuses to run with placeholder signing values, builds the signed app (including the Home/Lock widgets and embedded Watch app), installs over any previous copy without erasing state, launches the app, and verifies the process stays running for 5 seconds.

**Expected result:** Terminal prints `Bettle is running on the iPhone.` and Bettle opens on your phone.

### 4. Optional: install the Apple Watch app directly

Find your paired Watch UDID with `xcrun devicectl list devices`, then build and install:

```sh
xcodebuild -scheme BettleWatch \
  -destination "id=<WATCH_UDID>" \
  -derivedDataPath DerivedData.noindex \
  -allowProvisioningUpdates \
  -allowProvisioningDeviceRegistration \
  build

xcrun devicectl device install app \
  --device <WATCH_UDID> \
  DerivedData.noindex/Build/Products/Debug-watchos/BettleWatch.app
```

**Expected result:** `BettleWatch.app` installs onto the Watch. To adjust the Smart Stack daily coffee schedule (default 9:00-9:30 AM and 12:00-2:00 PM), edit `BettleShared/SmartStackSchedule.swift`.

### 5. Prove it works for real

Reads alone do not prove Bluetooth writes work. With at least 333 ml of water in your Stagg EKG+ and the kettle in front of you:

1. Open Bettle on your iPhone and confirm the header shows your kettle name and `Bluetooth linked · On base`.
2. Change the target temperature by 1 degree using `+` or the numeric keypad and confirm the kettle base OLED updates to the new target.
3. Tap `Boil`, confirm the kettle turns on and live water temperature updates on screen, then tap `Turn Off` and confirm the heater shuts off and Bettle displays `Off confirmed`.
