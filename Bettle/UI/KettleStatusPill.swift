import SwiftUI

/// Morphing status pill with opaque WCAG AA paired tokens, 44 pt minimum hit target,
/// and full Reduce Motion support.
struct KettleStatusPill: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let phase: KettlePhase
    let detail: String?
    var action: (() -> Void)? = nil

    @State private var spin = false

    private var bgColor: Color {
        switch phase {
        case .heating: return BettleColor.emberBadgeBg
        case .holding: return BettleColor.safeBadgeBg
        case .cycling, .lifted: return BettleColor.warnBadgeBg
        case .shutoff, .dryBoil: return BettleColor.dangerBadgeBg
        default: return BettleColor.pill
        }
    }

    private var fgColor: Color {
        switch phase {
        case .heating: return BettleColor.emberBadgeInk
        case .holding: return BettleColor.safeBadgeInk
        case .cycling, .lifted: return BettleColor.warnBadgeInk
        case .shutoff, .dryBoil: return BettleColor.dangerBadgeInk
        default: return BettleColor.ink2
        }
    }

    private var isSpinning: Bool {
        phase == .connecting || phase == .cycling || phase == .stopping
    }

    var body: some View {
        let pill = HStack(spacing: 6) {
            ZStack {
                if isSpinning && !reduceMotion {
                    Circle()
                        .trim(from: 0.12, to: 0.82)
                        .stroke(fgColor, style: StrokeStyle(lineWidth: 2.1, lineCap: .round))
                        .frame(width: 12, height: 12)
                        .rotationEffect(.degrees(spin ? 360 : 0))
                        .onAppear {
                            spin = false
                            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                                spin = true
                            }
                        }
                        .transition(.opacity)
                } else {
                    Image(systemName: phase.sfSymbol)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(fgColor)
                        .id(phase.sfSymbol)
                        .transition(.opacity)
                }
            }
            .frame(width: 14, height: 14)

            HStack(spacing: 4) {
                Text(phase.label)
                    .font(.bettleStyle(.footnote, weight: .bold))
                    .foregroundStyle(fgColor)
                if let detail, !detail.isEmpty {
                    Text("·")
                        .font(.bettleStyle(.footnote, weight: .bold))
                        .foregroundStyle(fgColor)
                    Text(detail)
                        .font(.bettleStyle(.footnote, weight: .semibold).monospacedDigit())
                        .foregroundStyle(fgColor)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                }
            }
            .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .fixedSize(horizontal: true, vertical: false)
        .background(Capsule(style: .continuous).fill(bgColor))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .animation(reduceMotion ? .none : BettleSpring.snappy, value: phase)
        .animation(reduceMotion ? .none : BettleSpring.snappy, value: detail)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Kettle status")
        .accessibilityValue([phase.label, detail].compactMap { $0 }.joined(separator: ", "))

        if let action {
            Button(action: action) { pill }
                .buttonStyle(BettlePressStyle(pressedScale: 0.95))
                .accessibilityHint("Opens kettle details")
        } else {
            pill
        }
    }
}

/// Truthful Sensor Guard badge reflecting actual arming state.
struct GuardBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let arming: GuardArmingState
    let cyclesUsed: Int
    let action: () -> Void

    private var bg: Color {
        switch arming {
        case .faulted: return BettleColor.dangerBadgeBg
        case .disabled, .cycling: return BettleColor.warnBadgeBg
        case .armed, .warmingGrace: return BettleColor.safeBadgeBg
        case .standby: return BettleColor.pill
        }
    }

    private var fg: Color {
        switch arming {
        case .faulted: return BettleColor.dangerBadgeInk
        case .disabled, .cycling: return BettleColor.warnBadgeInk
        case .armed, .warmingGrace: return BettleColor.safeBadgeInk
        case .standby: return BettleColor.ink2
        }
    }

    private var icon: String {
        switch arming {
        case .faulted: return "exclamationmark.shield.fill"
        case .disabled: return "shield.slash.fill"
        case .cycling: return "arrow.triangle.2.circlepath"
        case .armed: return "checkmark.shield.fill"
        case .warmingGrace: return "shield.lefthalf.filled"
        case .standby: return "shield.fill"
        }
    }

    private var title: String {
        if arming == .cycling && cyclesUsed > 0 {
            return "Cycling \(cyclesUsed)×"
        }
        return arming.badgeLabel
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(fg)
                Text(title)
                    .font(.bettleStyle(.footnote, weight: .bold))
                    .foregroundStyle(fg)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(Capsule(style: .continuous).fill(bg))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(BettlePressStyle(pressedScale: 0.95))
        .animation(reduceMotion ? .none : BettleSpring.snappy, value: arming)
        .accessibilityLabel("Sensor Guard")
        .accessibilityValue(arming.detailLabel)
        .accessibilityHint("Opens kettle protection settings and explanation")
        .accessibilityIdentifier("bettle.guardBadge")
    }
}
