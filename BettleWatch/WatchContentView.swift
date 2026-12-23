import SwiftUI

/// v2 Hybrid Apple Watch Instrument:
/// Eyes-High paired semantic badge + split OLED SF Rounded Water/Target readout with spring Crown highlight,
/// 12 pt rounded progress capsule, honest ETA/safety subline, and Thumbs-Low tactile capsule CTA.
struct WatchContentView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var ble: WatchBettleBLE
    @State private var crownTemp: Double = 94
    @State private var crownActive: Bool = false
    @State private var crownResetTask: Task<Void, Never>?

    private var st: KettleState { ble.state }
    private var isActive: Bool { st.phase.isActive }
    private var isBlockingSafety: Bool { st.hasBlockingSafetyInterlock }

    var body: some View {
        let badge = Style.badgePair(for: st.phase, blockingSafety: isBlockingSafety)

        VStack(alignment: .leading, spacing: 0) {
            // Eyes-High paired semantic status pill
            HStack(spacing: 4) {
                Text(st.phase.shape)
                Text(badgeTitle)
                    .lineLimit(1)
            }
            .font(Style.eyebrowFont)
            .foregroundStyle(badge.fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule(style: .continuous).fill(badge.bg))

            Spacer(minLength: Style.s4)

            // Split OLED readout (WATER live left, TARGET right with Crown ember highlight)
            HStack(alignment: .bottom, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("WATER")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(Style.ink3)
                    Text(leftMetricText)
                        .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Style.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 0) {
                    Text("TARGET")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(crownActive ? Style.tint : Style.ink3)
                    Text("\(st.targetTemp)°")
                        .font(Style.titleFont)
                        .foregroundStyle(crownActive ? Style.tint : Style.ink)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(crownActive ? Style.emberBadgeBg : Color.clear)
                )
                .animation(reduceMotion ? .none : .spring(response: 0.24, dampingFraction: 0.82), value: crownActive)
            }

            Spacer(minLength: Style.s8)

            // Thick 12 pt rounded progress bar + honest status subline
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous).fill(Style.surface)
                        if st.progressFraction > 0 {
                            Capsule(style: .continuous)
                                .fill(barFillColor)
                                .frame(width: max(12, geo.size.width * st.progressFraction))
                                .animation(reduceMotion ? .none : .spring(response: 0.34, dampingFraction: 0.84), value: st.progressFraction)
                        }
                    }
                }
                .frame(height: 12)

                Text(statusSubline)
                    .font(Style.metaFont)
                    .foregroundStyle((isBlockingSafety || st.monitoringLost) ? Style.dangerBadgeInk : Style.ink2)
                    .lineLimit(1)
            }

            Spacer(minLength: Style.s8)

            // Bottom tactile capsule CTA matching iPhone color semantics
            Button {
                ble.primaryAction()
            } label: {
                Text(ctaLabel)
                    .font(Style.bodySemibold)
                    .foregroundStyle(ctaForeground)
                    .frame(maxWidth: .infinity)
                    .frame(height: Style.ctaHeight)
                    .background(Capsule(style: .continuous).fill(ctaBackground))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Style.s8)
        .padding(.bottom, Style.s4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Style.bg.ignoresSafeArea())
        .focusable(true)
        .digitalCrownRotation(
            $crownTemp,
            from: Double(st.unit.minTarget),
            through: Double(st.unit.maxTarget),
            by: 1.0,
            sensitivity: .medium,
            isContinuous: false,
            isHapticFeedbackEnabled: true
        )
        .onAppear {
            crownTemp = Double(st.targetTemp)
        }
        .onChange(of: st.targetTemp) { _, newVal in
            if Int(crownTemp.rounded()) != newVal {
                crownTemp = Double(newVal)
            }
        }
        .onChange(of: crownTemp) { _, newVal in
            let nextInt = Int(newVal.rounded())
            guard nextInt != st.targetTemp else { return }
            crownActive = true
            ble.setTargetFromCrown(nextInt)
            crownResetTask?.cancel()
            crownResetTask = Task {
                try? await Task.sleep(for: .seconds(1.6))
                if !Task.isCancelled { crownActive = false }
            }
        }
    }

    private var badgeTitle: String {
        if st.stopConfirmation == .unconfirmedCheckKettle { return "Check Kettle" }
        if let fault = st.latchedFault {
            return fault.isResolvedOff ? fault.kind.headline : "Check Kettle"
        }
        if st.monitoringLost { return "Link Lost" }
        return st.phase.label
    }

    private var leftMetricText: String {
        if st.latchedFault != nil || st.hasUnresolvedStop || st.monitoringLost { return "—" }
        if isActive, let cur = st.currentTemp { return "\(cur)°" }
        if st.phase == .connecting || st.phase == .stopping { return "…" }
        return "—"
    }

    private var statusSubline: String {
        if let fault = st.latchedFault {
            return fault.isResolvedOff ? fault.kind.headline : "Check kettle · Retry"
        }
        if st.stopConfirmation == .unconfirmedCheckKettle { return "Check kettle · Retry" }
        if st.monitoringLost { return "Link lost" }
        switch st.phase {
        case .heating: return st.readyInETA
        case .holding: return "Hold \(st.formattedHold)"
        case .dryBoil: return "Empty · Shut off"
        case .cycling: return "Jump · Resetting"
        case .shutoff: return "Stopped · Jump"
        case .lifted: return st.wasActiveBeforeLift ? "Paused for pour" : "Put on base"
        case .offline: return "Out of range"
        case .connecting: return "Linking…"
        case .stopping: return "Stopping…"
        case .off: return ble.isConnected ? "Connected" : "Direct BLE"
        }
    }

    private var barFillColor: Color {
        switch st.phase {
        case .holding: return Style.ok
        case .cycling: return Style.warn
        case .dryBoil, .shutoff: return Style.err
        case .heating: return Style.tint
        default: return Style.ink3
        }
    }

    private var ctaLabel: String {
        if let fault = st.latchedFault {
            return fault.isResolvedOff ? "Reset" : "Retry Off"
        }
        if st.stopConfirmation == .unconfirmedCheckKettle { return "Retry Off" }
        switch st.phase {
        case .dryBoil, .shutoff: return "Reset"
        case .connecting, .stopping: return "…"
        case .heating, .holding, .cycling: return "Off"
        case .lifted: return "Lifted"
        case .offline: return "Retry"
        case .off: return "Boil"
        }
    }

    private var ctaBackground: Color {
        if isBlockingSafety || st.phase == .dryBoil || st.phase == .shutoff { return Style.err }
        switch st.phase {
        case .heating, .holding, .cycling, .stopping, .connecting: return Style.invertedFill
        case .lifted: return Style.surface
        default: return Style.tint
        }
    }

    private var ctaForeground: Color {
        if isBlockingSafety || st.phase == .dryBoil || st.phase == .shutoff { return Style.errInk }
        switch st.phase {
        case .heating, .holding, .cycling, .stopping, .connecting: return Style.invertedInk
        case .lifted: return Style.ink2
        default: return Style.tintInk
        }
    }
}
