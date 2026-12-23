import SwiftUI

/// Eyes-Zone Live Instrument Hero Card:
/// Owns ONLY measured live water state, progress bar, and honest ETA/Hold countdown.
struct KettleHeroCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var waterDigitSize: CGFloat = 62

    let state: KettleState
    let isConnected: Bool
    let isPreviewMode: Bool
    let onTapStatus: () -> Void

    @State private var previousLiveTemp: Int? = nil
    @State private var countingDown = false

    private var liveReadout: String {
        if state.latchedFault != nil || state.hasUnresolvedStop || state.monitoringLost { return "—" }
        if state.phase.isActive {
            if let cur = state.currentTemp {
                return "\(cur)\(state.unit.shortSymbol)"
            }
            return "…"
        }
        if state.phase == .connecting || state.phase == .stopping {
            return "…"
        }
        return "—"
    }

    private var statusDetail: String? {
        switch state.phase {
        case .cycling: return state.cyclesUsedThisSession > 0 ? "\(state.cyclesUsedThisSession)×" : nil
        default: return nil
        }
    }

    private var barTint: Color {
        switch state.phase {
        case .holding: return BettleColor.safeFill
        case .cycling: return BettleColor.warnGraphStroke
        case .shutoff, .dryBoil: return BettleColor.dangerFill
        case .heating: return state.isLowWaterCaution ? BettleColor.warnGraphStroke : BettleColor.emberFill
        default: return BettleColor.mutedGaugeFill
        }
    }

    private var activeBorderTint: Color {
        if state.latchedFault != nil || state.stopConfirmation == .unconfirmedCheckKettle {
            return BettleColor.dangerFill.opacity(0.65)
        }
        switch state.phase {
        case .heating: return (state.isLowWaterCaution ? BettleColor.warnGraphStroke : BettleColor.emberFill).opacity(0.42)
        case .holding: return BettleColor.safeFill.opacity(0.42)
        case .cycling, .lifted: return BettleColor.warnGraphStroke.opacity(0.50)
        default: return BettleColor.hairline
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Row 1: Hardware Identity + Crisp Non-Truncating Status Pill
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isPreviewMode ? "Debug Preview" : state.deviceName)
                        .font(.bettleStyle(.subheadline, weight: .bold))
                        .foregroundStyle(BettleColor.ink)
                    Text(hardwareSubtitle)
                        .font(.bettleStyle(.caption, weight: .semibold))
                        .foregroundStyle(state.monitoringLost ? BettleColor.warnBadgeInk : BettleColor.ink2)
                }

                Spacer(minLength: 8)

                KettleStatusPill(
                    phase: state.phase,
                    detail: statusDetail,
                    action: onTapStatus
                )
            }

            // Row 2: Live WATER Temp (left) + Live ETA / Hold Timer (right)
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("WATER")
                        .font(.bettleStyle(.caption2, weight: .bold))
                        .foregroundStyle(BettleColor.ink2)
                        .tracking(0.8)

                    Text(liveReadout)
                        .font(.system(size: min(waterDigitSize, 74), weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(state.phase.isActive && !state.monitoringLost ? BettleColor.ink : BettleColor.ink3)
                        .contentTransition(reduceMotion ? .identity : .numericText(countsDown: countingDown))
                        .animation(reduceMotion ? .none : BettleSpring.digit, value: liveReadout)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Measured water temperature")
                .accessibilityValue(accessibleLiveTemp)

                Spacer(minLength: 8)

                if state.monitoringLost {
                    Text("Link lost")
                        .font(.bettleStyle(.headline, weight: .bold))
                        .foregroundStyle(BettleColor.warnBadgeInk)
                } else if state.phase == .heating {
                    Text(state.readyInETA)
                        .font(.bettleStyle(.headline, weight: .bold).monospacedDigit())
                        .foregroundStyle(BettleColor.ink)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                } else if state.phase == .holding {
                    Text("Hold \(state.formattedHold)")
                        .font(.bettleStyle(.headline, weight: .bold).monospacedDigit())
                        .foregroundStyle(BettleColor.safeBadgeInk)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                } else if !state.onBase {
                    Text("Off base")
                        .font(.bettleStyle(.headline, weight: .bold))
                        .foregroundStyle(BettleColor.warnBadgeInk)
                }
            }

            // Row 3: Single Honest 10 pt Linear Progress Track + Stability Line
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(BettleColor.surface)
                        if state.progressFraction > 0 && !state.monitoringLost {
                            Capsule(style: .continuous)
                                .fill(barTint)
                                .frame(width: max(10, geo.size.width * state.progressFraction))
                                .animation(
                                    reduceMotion ? .none : .spring(response: 0.45, dampingFraction: 0.86),
                                    value: state.progressFraction
                                )
                        }
                    }
                }
                .frame(height: 10)
                .accessibilityHidden(true)

                Text(state.stabilityContext)
                    .font(.bettleStyle(.footnote, weight: .semibold).monospacedDigit())
                    .foregroundStyle(contextColor)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(BettleColor.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(activeBorderTint, lineWidth: state.phase.isActive || state.phase.isFault ? 1.5 : 1)
                )
        )
        .animation(reduceMotion ? .none : BettleSpring.snappy, value: state.phase)
        .onChange(of: state.currentTemp) { oldVal, newVal in
            if let oldVal, let newVal {
                countingDown = newVal < oldVal
            }
            previousLiveTemp = oldVal
        }
    }

    private var hardwareSubtitle: String {
        if isPreviewMode { return "Simulated · Hardware idle" }
        if state.monitoringLost { return "Bluetooth disconnected" }
        if isConnected { return "Bluetooth linked" }
        return "Standby · Fast wake on boil"
    }

    /// Honest VoiceOver readout distinguishing confirmed stop from unconfirmed fault!
    private var accessibleLiveTemp: String {
        if let fault = state.latchedFault {
            switch fault.stopConfirmation {
            case .confirmedOff: return "Stopped due to safety alert. Heater off confirmed."
            case .stopping: return "Safety stop sent. Waiting for kettle confirmation."
            case .unconfirmedCheckKettle: return "Safety stop unconfirmed over Bluetooth. Check the physical kettle."
            case .none: return "Safety alert active."
            }
        }
        if state.stopConfirmation == .unconfirmedCheckKettle {
            return "Stop unconfirmed over Bluetooth. Check the physical kettle."
        }
        if state.monitoringLost {
            return "Unavailable. Bluetooth link lost."
        }
        if state.phase.isActive, let cur = state.currentTemp {
            return "\(cur) degrees \(state.unit == .celsius ? "Celsius" : "Fahrenheit")"
        }
        if state.phase == .connecting { return "Connecting" }
        if state.phase == .stopping { return "Stopping" }
        return "Not heating"
    }

    private var contextColor: Color {
        if state.latchedFault != nil || state.stopConfirmation == .unconfirmedCheckKettle {
            return BettleColor.dangerBadgeInk
        }
        if state.phase == .cycling || state.phase == .lifted || state.isLowWaterCaution || state.monitoringLost {
            return BettleColor.warnBadgeInk
        }
        return BettleColor.ink2
    }
}
