import SwiftUI

// MARK: - 1. Contextual Safety, Education & 2-Step Confirmation Trays

struct SafetyTray: View {
    let state: KettleState
    let onLearnMore: () -> Void
    let onRequestDisable: () -> Void
    let onEnableGuard: () -> Void
    let onPrimaryFaultAction: () -> Void
    let onRequestManualPhysicalVerify: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(bannerBg)
                        .frame(width: 48, height: 48)
                    Image(systemName: bannerIcon)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(bannerFg)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(bannerTitle)
                        .font(.bettleStyle(.headline, weight: .bold))
                        .foregroundStyle(BettleColor.ink)
                    Text(bannerSubtitle)
                        .font(.bettleStyle(.footnote, weight: .medium))
                        .foregroundStyle(BettleColor.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(BettleColor.surface)
            )

            VStack(spacing: 8) {
                guardRow(
                    icon: "waveform.path.ecg",
                    bg: BettleColor.safeBadgeBg,
                    fg: BettleColor.safeBadgeInk,
                    title: "Thermistor Auto-Cycle",
                    detail: state.guardArming.detailLabel
                )
                guardRow(
                    icon: "flame.fill",
                    bg: BettleColor.dangerBadgeBg,
                    fg: BettleColor.dangerBadgeInk,
                    title: "Dry-Kettle & Runaway Cutoff",
                    detail: "Mandatory · Active while on base"
                )
            }

            Button(action: onLearnMore) {
                HStack {
                    Label("How protection works", systemImage: "book.closed.fill")
                        .font(.bettleStyle(.subheadline, weight: .bold))
                        .foregroundStyle(BettleColor.ink)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(BettleColor.ink2)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(BettleColor.surface)
                )
            }
            .buttonStyle(BettlePressStyle(pressedScale: 0.97))

            if let fault = state.latchedFault {
                Button(action: onPrimaryFaultAction) {
                    Text(fault.isResolvedOff ? "Acknowledge & Reset" : "Retry Stop Now")
                        .font(.bettleStyle(.headline, weight: .bold))
                        .foregroundStyle(BettleColor.dangerOnFill)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 52)
                        .padding(.vertical, 4)
                        .background(Capsule(style: .continuous).fill(BettleColor.dangerFill))
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.96))

                if !fault.isResolvedOff {
                    Button(action: onRequestManualPhysicalVerify) {
                        Text("I physically checked the kettle is off")
                            .font(.bettleStyle(.footnote, weight: .bold))
                            .foregroundStyle(BettleColor.ink2)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(BettlePressStyle(pressedScale: 0.97))
                }
            } else if state.stopConfirmation == .unconfirmedCheckKettle {
                Button(action: onPrimaryFaultAction) {
                    Text("Retry Stop Now")
                        .font(.bettleStyle(.headline, weight: .bold))
                        .foregroundStyle(BettleColor.dangerOnFill)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 52)
                        .background(Capsule(style: .continuous).fill(BettleColor.dangerFill))
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.96))

                Button(action: onRequestManualPhysicalVerify) {
                    Text("I physically checked the kettle is off")
                        .font(.bettleStyle(.footnote, weight: .bold))
                        .foregroundStyle(BettleColor.ink2)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.97))
            } else if state.guardEnabled {
                Button(action: onRequestDisable) {
                    Text("Pause Thermistor Auto-Cycle")
                        .font(.bettleStyle(.subheadline, weight: .bold))
                        .foregroundStyle(BettleColor.dangerBadgeInk)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 50)
                        .padding(.vertical, 4)
                        .background(Capsule(style: .continuous).fill(BettleColor.dangerBadgeBg))
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.96))
            } else {
                Button(action: onEnableGuard) {
                    Text("Turn Auto-Cycle Back On")
                        .font(.bettleStyle(.headline, weight: .bold))
                        .foregroundStyle(BettleColor.safeOnFill)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 52)
                        .background(Capsule(style: .continuous).fill(BettleColor.safeFill))
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.96))
            }
        }
    }

    private var bannerBg: Color {
        if state.hasBlockingSafetyInterlock { return BettleColor.dangerBadgeBg }
        return state.guardEnabled ? BettleColor.safeBadgeBg : BettleColor.warnBadgeBg
    }

    private var bannerFg: Color {
        if state.hasBlockingSafetyInterlock { return BettleColor.dangerBadgeInk }
        return state.guardEnabled ? BettleColor.safeBadgeInk : BettleColor.warnBadgeInk
    }

    private var bannerIcon: String {
        if state.hasBlockingSafetyInterlock { return "exclamationmark.shield.fill" }
        return state.guardEnabled ? "checkmark.shield.fill" : "shield.slash.fill"
    }

    private var bannerTitle: String {
        if let fault = state.latchedFault { return fault.kind.headline }
        if state.stopConfirmation == .unconfirmedCheckKettle { return "Stop Unconfirmed" }
        return state.guardEnabled ? "Stagg EKG+ Guard Active" : "Auto-Cycle Paused"
    }

    private var bannerSubtitle: String {
        if let fault = state.latchedFault {
            return "\(fault.reason). \(fault.confirmationDetail)"
        }
        if state.stopConfirmation == .unconfirmedCheckKettle {
            return "Bluetooth has not confirmed heater off. Check the kettle physically or retry Stop."
        }
        return state.guardEnabled
            ? "Arms after a 10 s settle above 82 °C, auto-cycling up to 2× across a session before hard shutoff."
            : "Plunge auto-cycling is paused. Mandatory runaway and dry-kettle cutoffs stay active."
    }

    private func guardRow(icon: String, bg: Color, fg: Color, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(bg).frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(fg)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.bettleStyle(.subheadline, weight: .bold))
                    .foregroundStyle(BettleColor.ink)
                Text(detail)
                    .font(.bettleStyle(.caption, weight: .medium))
                    .foregroundStyle(BettleColor.ink2)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(BettleColor.surface)
        )
    }
}

struct SafetyLearnTray: View {
    let onGotIt: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            bullet(
                icon: "arrow.triangle.2.circlepath",
                bg: BettleColor.warnBadgeBg,
                fg: BettleColor.warnBadgeInk,
                title: "Aging-Thermistor Auto-Cycle",
                body: "If water above 82 °C reports a sudden false drop, Bettle cycles Off → 1.5 s → On up to 2× per boil session (preserved across multi-pour lifts), then hard-stops on a 3rd anomaly."
            )
            bullet(
                icon: "flame.fill",
                bg: BettleColor.dangerBadgeBg,
                fg: BettleColor.dangerBadgeInk,
                title: "Dry-Kettle & Runaway Cutoff",
                body: "Fellow specifies a 333 ml minimum fill. Sustained climbs ≥1.45 °C/s (or ≥1.75 °C/s spikes) trigger an immediate latched dry-boil cutoff, and consecutive over-target ≥99 °C readings hard-stop even if auto-cycle is paused."
            )
            bullet(
                icon: "checkmark.seal.fill",
                bg: BettleColor.safeBadgeBg,
                fg: BettleColor.safeBadgeInk,
                title: "Confirmed Hardware Stop",
                body: "Bluetooth writes without response are never assumed delivered. Bettle waits for post-command power-off telemetry and never relies on your phone as the sole safety interlock."
            )

            Button(action: onGotIt) {
                Text("Got it")
                    .font(.bettleStyle(.headline, weight: .bold))
                    .foregroundStyle(BettleColor.invertedInk)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 52)
                    .background(Capsule(style: .continuous).fill(BettleColor.invertedFill))
            }
            .buttonStyle(BettlePressStyle(pressedScale: 0.96))
            .padding(.top, 4)
        }
    }

    private func bullet(icon: String, bg: Color, fg: Color, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(bg)
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(fg)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.bettleStyle(.subheadline, weight: .bold))
                    .foregroundStyle(BettleColor.ink)
                Text(body)
                    .font(.bettleStyle(.footnote, weight: .medium))
                    .foregroundStyle(BettleColor.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SafetyConfirmDisableTray: View {
    let onCancel: () -> Void
    let onConfirmDisable: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Without thermistor auto-cycling, a sudden false-low reading while hot will only warn you. Mandatory runaway and dry-kettle shutoffs stay active.")
                .font(.bettleStyle(.subheadline, weight: .medium))
                .foregroundStyle(BettleColor.ink2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button(action: onCancel) {
                    Text("Keep On")
                        .font(.bettleStyle(.headline, weight: .bold))
                        .foregroundStyle(BettleColor.ink)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 52)
                        .background(Capsule(style: .continuous).fill(BettleColor.pill))
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.95))

                Button(action: onConfirmDisable) {
                    Text("Pause")
                        .font(.bettleStyle(.headline, weight: .bold))
                        .foregroundStyle(BettleColor.dangerOnFill)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 52)
                        .background(Capsule(style: .continuous).fill(BettleColor.dangerFill))
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.95))
            }
        }
    }
}

/// Gate 4: Explicit 2-step confirmation to release an unreachable/unconfirmed safety lock
/// ONLY after the user physically inspected the kettle.
struct SafetyConfirmPhysicalOffTray: View {
    let onCancel: () -> Void
    let onConfirmOff: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Bluetooth has not confirmed the kettle heater is off. Only clear this safety lock if you have physically looked at the Stagg EKG+ and confirmed it is off.")
                .font(.bettleStyle(.subheadline, weight: .medium))
                .foregroundStyle(BettleColor.ink2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button(action: onCancel) {
                    Text("Cancel")
                        .font(.bettleStyle(.headline, weight: .bold))
                        .foregroundStyle(BettleColor.ink)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 52)
                        .background(Capsule(style: .continuous).fill(BettleColor.pill))
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.95))

                Button(action: onConfirmOff) {
                    Text("Kettle Is Off")
                        .font(.bettleStyle(.headline, weight: .bold))
                        .foregroundStyle(BettleColor.dangerOnFill)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 52)
                        .background(Capsule(style: .continuous).fill(BettleColor.dangerFill))
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.95))
            }
        }
    }
}

// MARK: - 2. Kettle Details & #if DEBUG Preview Tray

struct KettleDetailsTray: View {
    @Bindable var ble: BettleBLE
    let onDismiss: () -> Void

    private var st: KettleState { ble.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 6) {
                detailRow("Kettle", ble.isPreviewMode ? "Debug Preview" : st.deviceName)
                detailRow("Bluetooth", ble.isConnected ? "Connected" : (st.monitoringLost ? "Link lost" : "Standby"))
                detailRow("Base", st.onBase ? "Seated on base" : "Lifted")
                detailRow("Hold Switch", st.holdSwitchOn ? (st.phase == .holding ? "On · \(st.formattedHold)" : "On") : "Off")
                detailRow("Water Fill", st.estimatedFillMl.map { "~\($0) ml" } ?? (st.lastMeasuredFillMl.map { "Last ~\($0) ml" } ?? "Measured on boil"))
                detailRow("Boot / RSSI", signalSummary)
            }

            if !ble.isPreviewMode {
                Button {
                    BettleHaptics.primaryAction()
                    ble.forceReconnect()
                } label: {
                    Label("Reconnect Bluetooth", systemImage: "arrow.clockwise")
                        .font(.bettleStyle(.subheadline, weight: .bold))
                        .foregroundStyle(BettleColor.invertedInk)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 48)
                        .background(Capsule(style: .continuous).fill(BettleColor.invertedFill))
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.96))

                if st.cachedPeripheralID != nil && !st.phase.isActive && !st.hasBlockingSafetyInterlock {
                    Button {
                        ble.forgetEnrolledKettle()
                    } label: {
                        Text("Forget Enrolled Kettle")
                            .font(.bettleStyle(.footnote, weight: .bold))
                            .foregroundStyle(BettleColor.ink2)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(BettlePressStyle(pressedScale: 0.97))
                }
            }

            #if DEBUG
            Divider().overlay(BettleColor.hairline)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Debug Preview")
                        .font(.bettleStyle(.subheadline, weight: .bold))
                        .foregroundStyle(BettleColor.ink)
                    Spacer()
                    if ble.isPreviewMode {
                        Button("Exit Preview") {
                            ble.exitDebugPreview()
                        }
                        .font(.bettleStyle(.footnote, weight: .bold))
                        .foregroundStyle(BettleColor.emberAccent)
                        .frame(minHeight: 44)
                    } else if !ble.canEnterDebugPreview {
                        Text("Locked while active")
                            .font(.bettleStyle(.caption, weight: .bold))
                            .foregroundStyle(BettleColor.warnBadgeInk)
                    }
                }

                if !ble.canEnterDebugPreview && !ble.isPreviewMode {
                    Text("Debug preview is locked while live kettle state is active, stopping, faulted, or unknown.")
                        .font(.bettleStyle(.caption, weight: .medium))
                        .foregroundStyle(BettleColor.ink2)
                } else {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            previewButton("Boil Ramp", icon: "flame.fill", fg: BettleColor.emberBadgeInk) {
                                onDismiss()
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(200))
                                    ble.triggerDebugScenario(.boilRamp)
                                }
                            }
                            previewButton("Sensor Jump", icon: "arrow.triangle.2.circlepath", fg: BettleColor.warnBadgeInk) {
                                onDismiss()
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(200))
                                    ble.triggerDebugScenario(.sensorJump)
                                }
                            }
                        }
                        HStack(spacing: 8) {
                            previewButton("Holding \(st.targetTemp)°", icon: "checkmark.seal.fill", fg: BettleColor.safeBadgeInk) {
                                onDismiss()
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(200))
                                    ble.triggerDebugScenario(.holding)
                                }
                            }
                            previewButton("Dry Boil", icon: "exclamationmark.triangle.fill", fg: BettleColor.dangerBadgeInk) {
                                onDismiss()
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(200))
                                    ble.triggerDebugScenario(.dryBoil)
                                }
                            }
                        }
                    }
                }
            }
            #endif
        }
    }

    private var signalSummary: String {
        switch (st.formattedBootLatency, st.formattedRSSI) {
        case let (b?, r?): return "\(b) · \(r)"
        case let (b?, nil): return b
        case let (nil, r?): return r
        case (nil, nil): return "—"
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.bettleStyle(.footnote, weight: .semibold))
                .foregroundStyle(BettleColor.ink2)
            Spacer()
            Text(value)
                .font(.bettleStyle(.footnote, weight: .bold).monospacedDigit())
                .foregroundStyle(BettleColor.ink)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 38)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(BettleColor.surface)
        )
    }

    #if DEBUG
    private func previewButton(_ title: String, icon: String, fg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(fg)
                Text(title)
                    .font(.bettleStyle(.footnote, weight: .bold))
                    .foregroundStyle(BettleColor.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(BettleColor.surface)
            )
        }
        .buttonStyle(BettlePressStyle(pressedScale: 0.95))
    }
    #endif
}
