import WidgetKit
import SwiftUI
import AppIntents

struct BettleEntry: TimelineEntry {
    let date: Date
    let state: KettleState
}

struct BettleTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> BettleEntry {
        BettleEntry(date: Date(), state: KettleState.defaultState)
    }

    func getSnapshot(in context: Context, completion: @escaping (BettleEntry) -> Void) {
        completion(BettleEntry(date: Date(), state: SharedStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BettleEntry>) -> Void) {
        let state = SharedStore.load()
        let now = Date()
        let entry = BettleEntry(date: now, state: state)
        let refresh = now.addingTimeInterval(state.phase.isActive ? 60 : 900)
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

struct BettleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BettleEntry

    var body: some View {
        switch family {
        case .systemSmall:
            homeSmallView
        case .accessoryCircular:
            lockCircularView
        case .accessoryRectangular:
            lockRectangularView
        default:
            homeSmallView
        }
    }

    // MARK: - v2 Hybrid 2x2 Home Screen Widget (Eyes High / Thumbs Low + Explicit Role Label)
    private var homeSmallView: some View {
        let st = entry.state
        let active = st.phase.isActive
        let blocking = st.hasBlockingSafetyInterlock
        let badge = Style.badgePair(for: st.phase, blockingSafety: blocking)

        let badgeLabel: String = {
            if st.stopConfirmation == .unconfirmedCheckKettle { return "Check Kettle" }
            if let fault = st.latchedFault {
                return fault.isResolvedOff ? fault.kind.headline : "Check Kettle"
            }
            if st.monitoringLost { return "Link Lost" }
            return st.phase.label
        }()

        // Principle #2 & #3: Never silently swap Water and Target in the same slot without labeling its role.
        let roleEyebrow: String = {
            if blocking || st.monitoringLost { return "SAFETY" }
            if active { return "WATER" }
            return "TARGET"
        }()

        let bigReadout: String = {
            if blocking || st.monitoringLost { return "—" }
            if st.phase == .connecting || st.phase == .stopping { return "…" }
            if active {
                return st.currentTemp.map { "\($0)°" } ?? "…"
            }
            return "\(st.targetTemp)°"
        }()

        let subline: String = {
            if let fault = st.latchedFault {
                return fault.isResolvedOff ? "Off · Tap Reset" : "Stop unconfirmed"
            }
            if st.stopConfirmation == .unconfirmedCheckKettle { return "Stop unconfirmed" }
            if st.monitoringLost { return "Reconnect to monitor" }
            switch st.phase {
            case .holding: return "Hold \(st.formattedHold)"
            case .cycling: return "Auto-cycling"
            case .shutoff: return "Sensor jump"
            case .dryBoil: return "Empty · Off"
            case .heating:
                return st.cyclesUsedThisSession > 0
                    ? "Goal \(st.targetTemp)° · \(st.cyclesUsedThisSession)×"
                    : "Goal \(st.targetTemp)\(st.unit.symbol)"
            case .connecting: return "Linking…"
            case .stopping: return "Confirming off…"
            case .lifted: return st.wasActiveBeforeLift ? "Pouring" : "Off base"
            case .offline: return "Out of range"
            case .off: return st.holdSwitchOn ? "Hold on · Ready" : "On base · Ready"
            }
        }()

        return VStack(alignment: .leading, spacing: 0) {
            // Top semantic status pill
            HStack(spacing: 5) {
                Text(st.phase.shape)
                    .font(Style.eyebrowFont)
                Text(badgeLabel)
                    .font(Style.eyebrowFont)
                    .lineLimit(1)
            }
            .foregroundStyle(badge.fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule(style: .continuous).fill(badge.bg))

            Spacer(minLength: 6)

            // Eyes-High explicitly labeled metric
            VStack(alignment: .leading, spacing: 0) {
                Text(roleEyebrow)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(Style.ink3)

                Text(bigReadout)
                    .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Style.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(subline)
                    .font(Style.metaFont)
                    .foregroundStyle(blocking ? Style.dangerBadgeInk : Style.ink2)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            // Thumbs-Low tactile pill CTA
            Button(intent: ToggleKettleIntent()) {
                Text(st.shortActionVerb)
                    .font(Style.bodySemibold)
                    .foregroundStyle(buttonForeground(for: st))
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(
                        Capsule(style: .continuous).fill(buttonBackground(for: st))
                    )
                    .overlay(
                        Capsule(style: .continuous).strokeBorder(
                            st.phase == .lifted ? Style.line : Color.clear,
                            lineWidth: 1
                        )
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .containerBackground(Style.card, for: .widget)
    }

    // MARK: - Authentic Translucent Monochrome Lock Screen Circular Widget (1 slot)
    private var lockCircularView: some View {
        let st = entry.state
        let readout: String = {
            if st.hasBlockingSafetyInterlock { return "!" }
            if st.phase.isActive, let cur = st.currentTemp { return "\(cur)°" }
            return "\(st.targetTemp)°"
        }()

        return Button(intent: ToggleKettleIntent()) {
            ZStack {
                AccessoryWidgetBackground()
                if st.phase.isActive {
                    Circle()
                        .trim(from: 0, to: st.progressFraction)
                        .stroke(style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(3)
                }
                VStack(spacing: 0) {
                    Text(st.phase.shape)
                        .font(Style.metaSemibold)
                    Text(readout)
                        .font(Style.bodySemibold)
                        .minimumScaleFactor(0.75)
                }
            }
        }
        .buttonStyle(.plain)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    // MARK: - Authentic Translucent Monochrome Lock Screen Rectangular Widget (2 slots)
    private var lockRectangularView: some View {
        let st = entry.state
        let topLine: String = {
            if st.stopConfirmation == .unconfirmedCheckKettle { return "▲ Check kettle" }
            if let fault = st.latchedFault {
                return fault.isResolvedOff ? "▲ \(fault.kind.headline)" : "▲ Check kettle"
            }
            if st.monitoringLost { return "▲ Link lost" }
            switch st.phase {
            case .holding:
                return "\(st.phase.shape) \(st.currentTemp ?? st.targetTemp)° · \(st.formattedHold)"
            case .heating:
                if let cur = st.currentTemp {
                    return "\(st.phase.shape) \(cur)° → \(st.targetTemp)°"
                }
                return "\(st.phase.shape) Heating · \(st.targetTemp)°"
            case .cycling:
                return "\(st.phase.shape) Cycling"
            case .shutoff:
                return "\(st.phase.shape) Stopped"
            case .dryBoil:
                return "\(st.phase.shape) Dry boil"
            default:
                return "\(st.phase.shape) \(st.phase.label) · \(st.targetTemp)°"
            }
        }()

        let bottomLine: String = {
            if st.stopConfirmation == .unconfirmedCheckKettle { return "Stop unconfirmed · Retry" }
            if let fault = st.latchedFault {
                return fault.isResolvedOff ? "Confirmed off · Tap Reset" : "Stop unconfirmed · Retry"
            }
            if st.monitoringLost { return "Bettle · Reconnect" }
            switch st.phase {
            case .holding: return "Bettle · Holding"
            case .heating: return "Bettle · \(st.estimatedETA)"
            case .cycling: return "Sensor jump · Reset"
            case .shutoff: return "Sensor jump · Off"
            case .dryBoil: return "Empty · Turned off"
            case .lifted: return st.wasActiveBeforeLift ? "Paused for pour" : "Kettle off base"
            case .offline: return "Out of range"
            case .connecting: return "Bettle · Connecting"
            case .stopping: return "Bettle · Stopping"
            case .off: return "Bettle · Tap to boil"
            }
        }()

        return Button(intent: ToggleKettleIntent()) {
            VStack(alignment: .leading, spacing: Style.s4) {
                Text(topLine)
                    .font(Style.bodySemibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(bottomLine)
                    .font(Style.metaFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if st.phase.isActive {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().opacity(0.22)
                            Capsule().frame(width: max(4, geo.size.width * st.progressFraction))
                        }
                    }
                    .frame(height: 3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func buttonBackground(for st: KettleState) -> Color {
        if st.hasBlockingSafetyInterlock || st.phase == .dryBoil || st.phase == .shutoff { return Style.err }
        if st.phase.isActive || st.phase == .stopping || st.phase == .connecting { return Style.invertedFill }
        if st.phase == .lifted { return Style.surface }
        return Style.tint
    }

    private func buttonForeground(for st: KettleState) -> Color {
        if st.hasBlockingSafetyInterlock || st.phase == .dryBoil || st.phase == .shutoff { return Style.errInk }
        if st.phase.isActive || st.phase == .stopping || st.phase == .connecting { return Style.invertedInk }
        if st.phase == .lifted { return Style.ink2 }
        return Style.tintInk
    }
}

struct BettleWidget: Widget {
    let kind: String = SharedStore.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BettleTimelineProvider()) { entry in
            BettleWidgetView(entry: entry)
        }
        .configurationDisplayName("Bettle")
        .description("One-tap 94°C boil and live temperature for your Stagg EKG+.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}
