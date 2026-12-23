# Bettle

Native SwiftUI iPhone, Apple Watch, Widget, and Live Activity controller for the Bluetooth Fellow Stagg EKG+ electric kettle.

![Bettle on iPhone](docs/screenshot.png)

Bettle connects directly over local CoreBluetooth (`1820` / `2A80`) to start and stop boils, dial exact temperatures, estimate water fill and heating rate from live thermal telemetry, and catch dry-kettle or aging-thermistor overboil faults.

## Safety Notice

Bettle is an unofficial open-source project and is not affiliated with or endorsed by Fellow Industries, Inc.

- Never leave an electric kettle unattended while heating or holding.
- Follow Fellow's Stagg EKG+ manual, including the 333 ml minimum water fill requirement.
- Bluetooth writes without response are not guaranteed to deliver. Never rely on a phone or watch app as the sole safety interlock for a 1,200 W heating appliance.
- If your kettle's thermistor malfunctions regularly, have the kettle serviced or replaced.

## Features

- **iPhone app:** Live water temperature readout, progress bar, ETA countdown, physics-based water fill estimate (`~ml`), timestamped heating curve, 4 brew presets plus a custom numeric keypad, and progressive-disclosure trays for kettle details and safety settings.
- **Widgets & Live Activity:** Interactive 2x2 Home Screen widget, monochrome Lock Screen widgets, Dynamic Island, and Lock Screen Live Activity banner.
- **Apple Watch:** Direct Watch CoreBluetooth control (works without your phone nearby), Digital Crown target adjustment, Watch Face complications, and a scheduled Smart Stack card.
- **Shared safety state machine (`KettleSafetyCore`):** Stop always overrides pending starts and retries, hardware power-off confirmation is verified on the wire, unresolved faults stay latched across lifts and app relaunches, and lifting during multi-pour brews does not turn the kettle off while keeping the 2-cycle thermistor recovery budget intact.
- **Thermistor & dry-kettle guards:** Mandatory runaway (`>= 99 °C`) and empty-pot climb (`>= 1.45 °C/s` sustained) cutoffs stay active while on base. Aging-thermistor auto-cycling is enabled by default and can be paused in the Kettle Protection tray.

## Build It

Read [BUILD.md](BUILD.md), or hand [BUILD.md](BUILD.md) directly to your coding agent.

The short version:

```sh
cp Config/LocalSigning.xcconfig.example Config/LocalSigning.xcconfig
# Set your Apple Developer Team ID and bundle identifier in Config/LocalSigning.xcconfig
./scripts/phone.sh
```

## Trust Model

- **What servers or third parties see:** Nothing. Bettle makes zero network requests, includes zero third-party packages, and stores no accounts or analytics.
- **What stays on your devices:** Only local kettle state (target temperature, enrolled peripheral UUID, guard settings, and latched faults) in your Apple App Group container so the app, widgets, and Watch stay in sync.
- **What someone in Bluetooth range could do:** The Stagg EKG+ Bluetooth protocol uses unauthenticated GATT writes. Anyone within radio range can interact with the kettle directly, with or without Bettle. Bettle locks onto the UUID of your enrolled kettle so it will not control a neighbour's kettle by accident.

## Left Out on Purpose

- **No cloud sync or remote internet boiling:** A kettle should only be started when you are physically nearby.
- **No App Store binary:** Building from source keeps hardware control local and avoids distributing unofficial appliance control to people who have not reviewed the code.
- **No third-party dependencies:** Everything uses Apple system frameworks (SwiftUI, CoreBluetooth, WidgetKit, ActivityKit, AppIntents, UserNotifications).

## What Could Cost Money

Bettle has no servers, subscriptions, or paid APIs.

- **Apple Developer account:** You can compile and run tests in Xcode for free. Installing to a physical iPhone with a free Apple ID works for 7 days at a time, though App Group sharing across Home Screen widgets and the Apple Watch target requires a paid Apple Developer Program membership ($99/year). To run on a free Apple ID without extensions, remove the widget and Watch targets from the iPhone target's Embed phases in Xcode and remove the App Group entitlement.

## What's Untested

- **Hardware revisions:** Tested live on a Fellow Stagg EKG+ (`BTA-C1010-2`, firmware `SDK 2.3.0`, `F-SnowRex-SPS-v009`). Newer Stagg EKG Pro kettles (Wi-Fi / different hardware) are not supported.
- **Fahrenheit hardware bases:** Fahrenheit unit conversion and target clamping are covered by unit tests, but have not been tested against a physical base switched to °F.
- **Multiple kettles in one room:** Enrollment binds to the first `FELLOW*` or `STAGG*` kettle discovered. Use *Kettle Details -> Forget Enrolled Kettle* to switch bases.
- **UI tests & CI:** Core safety, protocol, sensor guard, heat estimator, and schedule logic are covered by Swift Testing unit tests in `BettleTests`. Physical CoreBluetooth behaviour, haptics, and Live Activities require a real iPhone and kettle.

## Acknowledgements

Built by Murdo Connochie.

## License

MIT License. See [LICENSE](LICENSE).
