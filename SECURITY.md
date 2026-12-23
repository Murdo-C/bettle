# Security & Safety Policy

## Supported Versions

Only the latest commit on `main` receives fixes.

## Reporting a Vulnerability or Safety Bug

Please report security or hardware-safety issues privately using GitHub's **Report a vulnerability** button under the **Security** tab of this repository.

Do not open a public issue for a bug that could cause unintended heating or bypass a stop interlock.

## What Counts as a Real Report

High-priority issues for Bettle include:

- Any command sequence, retry, reconnect, App Intent, or Watch path that can send `POWER_ON` after the user pressed Stop or while the kettle is off its base.
- Any path that marks Stop as confirmed off before power-off telemetry arrives after the write, or clears an unresolved safety fault without off confirmation.
- Any path that accepts telemetry from or transmits commands to a non-enrolled Bluetooth peripheral.
- Any crash, state corruption, or lockup that prevents stopping an active boil.

## Out of Scope

- Unauthenticated local Bluetooth access to the Fellow Stagg EKG+ itself (this is a property of the kettle's hardware protocol, not Bettle).
- Physical hardware failures in the kettle base, switch, or thermistor.
