import ActivityKit
import WidgetKit
import SwiftUI
import AppIntents

struct BettleLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: KettleAttributes.self) { context in
            BettleLockBannerView(state: context.state)
                .activityBackgroundTint(Style.card)
                .activitySystemActionForegroundColor(Style.ink)
        } dynamicIsland: { context in
            let st = context.state
            let active = st.phase.isActive
            let isFault = (st.phase == .dryBoil || st.phase == .shutoff)
            let leadingText: String = {
                if active, let cur = st.currentTemp { return "\(cur)°" }
                if st.phase == .connecting || st.phase == .stopping { return "…" }
                return st.phase.label
            }()
            let trailingText: String = {
                if st.phase == .holding { return st.formattedHold }
                if st.phase == .cycling { return "Cycle" }
                if isFault { return "Off" }
                return "\(st.targetTemp)°"
            }()

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(st.phase.shape) \(st.phase.label)")
                            .font(Style.metaSemibold)
                            .foregroundStyle(BettleLiveActivityStyle.islandPhaseColor(st.phase))
                        Text(active ? (st.currentTemp.map { "\($0)\(st.unit.symbol)" } ?? "—") : (isFault ? "—" : "\(st.targetTemp)\(st.unit.symbol)"))
                            .font(Style.metricFont)
                            .foregroundStyle(.white)
                    }
                    .padding(.leading, Style.s16)
                    .padding(.top, Style.s8)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Button(intent: ToggleKettleIntent()) {
                        Text(isFault ? "Reset" : (active || st.phase == .stopping ? "Off" : "Boil"))
                            .font(Style.bodySemibold)
                            .foregroundStyle(isFault ? Color.white : (active || st.phase == .stopping ? Color.white : Color(red: 0.067, green: 0.075, blue: 0.094)))
                            .frame(minWidth: 70, minHeight: Style.touchMin)
                            .padding(.horizontal, Style.s12)
                            .background(
                                Capsule(style: .continuous).fill(
                                    isFault
                                        ? Color(red: 0.851, green: 0.188, blue: 0.145)
                                        : (active || st.phase == .stopping ? Color(white: 0.22) : Color(red: 1.0, green: 0.482, blue: 0.259))
                                )
                            )
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, Style.s12)
                    .padding(.top, Style.s8)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: Style.s8) {
                        BettleActivityBar(fraction: st.progressFraction, phase: st.phase, height: 8, darkTrack: true)
                        HStack {
                            Text(BettleLiveActivityStyle.stabilityText(st, includeMl: true))
                                .font(Style.metaFont)
                                .foregroundStyle(Color(white: 0.68))
                            Spacer()
                            Text(BettleLiveActivityStyle.trailingSummary(st))
                                .font(Style.metaFont)
                                .foregroundStyle(Color(white: 0.68))
                        }
                    }
                    .padding(.horizontal, Style.s16)
                    .padding(.top, Style.s4)
                    .padding(.bottom, Style.s12)
                }
            } compactLeading: {
                Text("\(st.phase.shape) \(leadingText)")
                    .font(Style.metaSemibold)
                    .foregroundStyle(BettleLiveActivityStyle.islandPhaseColor(st.phase))
            } compactTrailing: {
                Text(trailingText)
                    .font(Style.metaFont)
                    .foregroundStyle(Color(white: 0.72))
            } minimal: {
                Text(st.phase.shape)
                    .font(Style.metaSemibold)
                    .foregroundStyle(BettleLiveActivityStyle.islandPhaseColor(st.phase))
            }
        }
        .supplementalActivityFamilies([.small])
    }
}

/// Switches cleanly between iPhone Lock Screen banner (v2 Hybrid tokens + explicit Water/Target clarity)
/// and Apple Watch Smart Stack (rounded split OLED + thick 12 pt bar + ETA-only).
private struct BettleLockBannerView: View {
    @Environment(\.activityFamily) private var activityFamily
    let state: KettleAttributes.ContentState

    var body: some View {
        if activityFamily == .small {
            watchSmartStackCard
        } else {
            phoneLockCard
        }
    }

    // MARK: - Apple Watch Smart Stack Live Activity (Bold 36pt SF Rounded Hero + Paired Badge + Thick Bar)
    private var watchSmartStackCard: some View {
        let active = state.phase.isActive
        let isFault = (state.phase == .dryBoil || state.phase == .shutoff)
        let leftBig = active ? (state.currentTemp.map { "\($0)°" } ?? "…") : (state.phase == .dryBoil ? "Empty" : "—")

        let badgeIcon: String = {
            switch state.phase {
            case .heating: return "flame.fill"
            case .holding: return "checkmark.seal.fill"
            case .cycling: return "arrow.triangle.2.circlepath"
            case .dryBoil, .shutoff: return "exclamationmark.triangle.fill"
            case .lifted: return "arrow.up.circle.fill"
            default: return "drop.fill"
            }
        }()

        let badgeFg = BettleLiveActivityStyle.islandPhaseColor(state.phase)
        let badgeBg = badgeFg.opacity(0.20)
        let topRightText: String = {
            switch state.phase {
            case .holding: return state.formattedHold
            case .heating: return state.estimatedETA
            case .cycling: return "1.5 s"
            case .dryBoil, .shutoff: return "Off"
            default: return "\(state.targetTemp)°"
            }
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: badgeIcon)
                        .font(.system(size: 10, weight: .bold))
                    Text(state.phase.label)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .lineLimit(1)
                }
                .foregroundStyle(badgeFg)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule(style: .continuous).fill(badgeBg))

                Spacer(minLength: 4)

                Text(topRightText)
                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isFault ? badgeFg : Color(white: 0.78))
                    .lineLimit(1)
            }

            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(leftBig)
                    .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isFault ? badgeFg : Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 0) {
                    Text(isFault ? "SAFETY" : "TARGET")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .tracking(0.5)
                        .foregroundStyle(Color(white: 0.56))
                    Text(isFault ? "Check" : "\(state.targetTemp)°")
                        .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(isFault ? badgeFg : Color(white: 0.86))
                }
            }

            BettleActivityBar(fraction: isFault ? 1.0 : state.progressFraction, phase: state.phase, height: 10, darkTrack: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            ZStack {
                Color(red: 0.085, green: 0.092, blue: 0.115)
                RadialGradient(
                    colors: [badgeFg.opacity(0.22), Color.clear],
                    center: .topLeading,
                    startRadius: 4,
                    endRadius: 130
                )
            }
        )
    }

    // MARK: - iPhone Lock Screen Banner (v2 Hybrid: Paired Badge + Explicit Water Readout + Pill CTA)
    private var phoneLockCard: some View {
        let active = state.phase.isActive
        let isFault = (state.phase == .dryBoil || state.phase == .shutoff)
        let badge = Style.badgePair(for: state.phase, blockingSafety: isFault)

        let bigText = active
            ? (state.currentTemp.map { "\($0)\(state.unit.symbol)" } ?? "—")
            : (isFault ? "—" : "\(state.targetTemp)\(state.unit.symbol)")

        return VStack(spacing: Style.s12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(state.phase.shape)
                        Text(state.phase.label)
                    }
                    .font(Style.eyebrowFont)
                    .foregroundStyle(badge.fg)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule(style: .continuous).fill(badge.bg))

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(bigText)
                            .font(Style.metricFont)
                            .foregroundStyle(Style.ink)
                        if active {
                            Text("Goal \(state.targetTemp)\(state.unit.symbol)")
                                .font(Style.metaSemibold)
                                .foregroundStyle(Style.ink2)
                        }
                    }
                }
                Spacer(minLength: 4)
                Button(intent: ToggleKettleIntent()) {
                    Text(isFault ? "Reset" : (active || state.phase == .stopping ? "Off" : (state.phase == .lifted ? "On Base" : "Boil")))
                        .font(Style.bodySemibold)
                        .foregroundStyle(bannerButtonForeground(active: active))
                        .frame(minWidth: 72, minHeight: Style.touchMin)
                        .padding(.horizontal, Style.s16)
                        .background(Capsule(style: .continuous).fill(bannerButtonBackground(active: active)))
                }
                .buttonStyle(.plain)
            }

            BettleActivityBar(fraction: state.progressFraction, phase: state.phase, height: 8, darkTrack: false)

            HStack {
                Text(BettleLiveActivityStyle.stabilityText(state, includeMl: true))
                    .font(Style.metaFont)
                    .foregroundStyle(Style.ink2)
                Spacer()
                Text(BettleLiveActivityStyle.trailingSummary(state))
                    .font(Style.metaFont)
                    .foregroundStyle(Style.ink2)
            }
        }
        .padding(Style.s16)
    }

    private func bannerButtonBackground(active: Bool) -> Color {
        if state.phase == .dryBoil || state.phase == .shutoff { return Style.err }
        if active || state.phase == .stopping { return Style.invertedFill }
        if state.phase == .lifted { return Style.surface }
        return Style.tint
    }

    private func bannerButtonForeground(active: Bool) -> Color {
        if state.phase == .dryBoil || state.phase == .shutoff { return Style.errInk }
        if active || state.phase == .stopping { return Style.invertedInk }
        if state.phase == .lifted { return Style.ink2 }
        return Style.tintInk
    }
}

private struct BettleActivityBar: View {
    let fraction: Double
    let phase: KettlePhase
    let height: CGFloat
    let darkTrack: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(darkTrack ? Color(white: 0.18) : Style.surface)
                if fraction > 0 {
                    Capsule(style: .continuous)
                        .fill(barColor)
                        .frame(width: max(height, geo.size.width * fraction))
                }
            }
        }
        .frame(height: height)
    }

    private var barColor: Color {
        switch phase {
        case .holding: return darkTrack ? Color(red: 0.231, green: 0.839, blue: 0.525) : Style.ok
        case .cycling: return darkTrack ? Color(red: 1.0, green: 0.722, blue: 0.220) : Style.warn
        case .dryBoil, .shutoff: return darkTrack ? Color(red: 0.851, green: 0.188, blue: 0.145) : Style.err
        case .heating: return darkTrack ? Color(red: 1.0, green: 0.482, blue: 0.259) : Style.tint
        default: return Style.ink3
        }
    }
}

private enum BettleLiveActivityStyle {
    static func islandPhaseColor(_ phase: KettlePhase) -> Color {
        switch phase {
        case .heating: return Color(red: 1.0, green: 0.482, blue: 0.259)
        case .holding: return Color(red: 0.231, green: 0.839, blue: 0.525)
        case .cycling, .lifted: return Color(red: 1.0, green: 0.722, blue: 0.220)
        case .shutoff, .dryBoil, .offline: return Color(red: 1.0, green: 0.482, blue: 0.447)
        default: return .white
        }
    }

    static func stabilityText(_ st: KettleAttributes.ContentState, includeMl: Bool) -> String {
        switch st.phase {
        case .dryBoil: return "Empty · Shut off"
        case .cycling: return "Sensor jump"
        case .shutoff: return "Cycled \(st.cyclesUsed)×"
        default:
            let base = st.cyclesUsed > 0
                ? "Cycled \(st.cyclesUsed)×"
                : (st.phase.isActive ? "Steady" : (st.onBase ? "On base" : "Lifted"))
            if includeMl, st.phase.isActive, let ml = st.estimatedFillMl {
                return "~\(ml) ml · \(base)"
            }
            return base
        }
    }

    static func trailingSummary(_ st: KettleAttributes.ContentState) -> String {
        switch st.phase {
        case .holding: return "Hold \(st.formattedHold)"
        case .dryBoil: return "Turned off · Dry boil"
        case .cycling: return "Auto-cycling · 1.5 s"
        case .shutoff: return "Turned off · Sensor jump"
        case .heating: return "\(st.estimatedETA)"
        case .connecting: return "Linking…"
        case .stopping: return "Stopping…"
        default: return st.holdSwitchOn ? "Hold switch on" : "Hold switch off"
        }
    }
}
