import SwiftUI

/// Dedicated thumb-zone Primary CTA dock.
/// Enforces Gate 4: unresolved faults and unconfirmed stops show `Retry Stop` (never fake Dismiss!).
/// Short, AX5-friendly copy with multiline fallback.
struct KettleActionDock: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: KettleState
    let onPrimaryTap: () -> Void

    @State private var spin = false

    private var isSpinning: Bool {
        state.phase == .connecting || state.phase == .cycling || state.phase == .stopping
    }

    private var buttonLabel: String {
        if let fault = state.latchedFault {
            return fault.isResolvedOff ? "Acknowledge" : "Retry Stop"
        }
        if state.stopConfirmation == .unconfirmedCheckKettle {
            return "Retry Stop"
        }
        switch state.phase {
        case .off: return "Boil \(state.targetTemp)\(state.unit.symbol)"
        case .connecting: return "Connecting…"
        case .stopping: return "Stopping…"
        case .heating: return "Turn Off"
        case .holding: return "Turn Off"
        case .cycling: return "Turn Off"
        case .shutoff, .dryBoil: return "Acknowledge"
        case .lifted: return "Kettle Lifted"
        case .offline: return "Retry Boil \(state.targetTemp)\(state.unit.shortSymbol)"
        }
    }

    private var buttonIcon: String {
        if state.latchedFault != nil || state.stopConfirmation == .unconfirmedCheckKettle {
            return (state.latchedFault?.isResolvedOff == true) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        }
        switch state.phase {
        case .off, .offline: return "flame.fill"
        case .heating, .holding: return "stop.fill"
        case .shutoff, .dryBoil: return "exclamationmark.triangle.fill"
        case .lifted: return "arrow.down.to.line"
        case .connecting, .cycling, .stopping: return "circle"
        }
    }

    private var buttonFill: Color {
        if state.latchedFault != nil || state.stopConfirmation == .unconfirmedCheckKettle {
            return BettleColor.dangerFill
        }
        switch state.phase {
        case .shutoff, .dryBoil: return BettleColor.dangerFill
        case .holding: return BettleColor.safeFill
        case .cycling: return BettleColor.warnFill
        case .heating, .connecting, .stopping: return BettleColor.invertedFill
        case .lifted: return BettleColor.pill
        case .off, .offline: return BettleColor.emberFill
        }
    }

    private var buttonForeground: Color {
        if state.latchedFault != nil || state.stopConfirmation == .unconfirmedCheckKettle {
            return BettleColor.dangerOnFill
        }
        switch state.phase {
        case .shutoff, .dryBoil: return BettleColor.dangerOnFill
        case .holding: return BettleColor.safeOnFill
        case .cycling: return BettleColor.warnOnFill
        case .heating, .connecting, .stopping: return BettleColor.invertedInk
        case .lifted: return BettleColor.ink2
        case .off, .offline: return BettleColor.emberOnFill
        }
    }

    var body: some View {
        Button(action: onPrimaryTap) {
            HStack(spacing: 10) {
                ZStack {
                    if isSpinning && !reduceMotion {
                        Circle()
                            .trim(from: 0.12, to: 0.82)
                            .stroke(buttonForeground, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                            .frame(width: 17, height: 17)
                            .rotationEffect(.degrees(spin ? 360 : 0))
                            .onAppear {
                                spin = false
                                withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) {
                                    spin = true
                                }
                            }
                            .transition(.opacity)
                    } else {
                        Image(systemName: buttonIcon)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(buttonForeground)
                            .id(buttonIcon)
                            .transition(.opacity)
                    }
                }
                .frame(width: 20, height: 20)

                Text(buttonLabel)
                    .font(.bettleStyle(.headline, weight: .bold).monospacedDigit())
                    .foregroundStyle(buttonForeground)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 58)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(buttonFill)
            )
        }
        .buttonStyle(BettlePressStyle(pressedScale: 0.96))
        .animation(reduceMotion ? .none : BettleSpring.snappy, value: state.phase)
        .animation(reduceMotion ? .none : BettleSpring.snappy, value: state.targetTemp)
        .animation(reduceMotion ? .none : BettleSpring.snappy, value: state.latchedFault)
        .animation(reduceMotion ? .none : BettleSpring.snappy, value: state.stopConfirmation)
        .accessibilityLabel(buttonLabel)
        .accessibilityIdentifier("bettle.primaryCTA")
    }
}
