import WidgetKit
import SwiftUI
import RelevanceKit

struct WatchKettleEntry: TimelineEntry {
    let date: Date
    let state: KettleState
    let relevance: TimelineEntryRelevance?
}

struct WatchKettleProvider: TimelineProvider {
    static let kind = SharedStore.watchComplicationKind

    func placeholder(in context: Context) -> WatchKettleEntry {
        WatchKettleEntry(date: Date(), state: KettleState.defaultState, relevance: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (WatchKettleEntry) -> Void) {
        let now = Date()
        let st = SharedStore.load()
        completion(WatchKettleEntry(date: now, state: st, relevance: entryRelevance(for: st, at: now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchKettleEntry>) -> Void) {
        let st = SharedStore.load()
        let now = Date()

        var entries: [WatchKettleEntry] = [
            WatchKettleEntry(date: now, state: st, relevance: entryRelevance(for: st, at: now))
        ]

        // Pre-populate Smart Stack coffee window boundaries (9:00–9:30 AM, 12:00–2:00 PM)
        if !st.phase.isActive && !st.hasBlockingSafetyInterlock {
            let boundaryDates = SmartStackSchedule.upcomingIntervals(from: now, days: 2)
                .flatMap { [$0.start, $0.end] }
                .filter { $0 > now }
                .sorted()
                .prefix(4)
            for boundary in boundaryDates {
                entries.append(
                    WatchKettleEntry(date: boundary, state: st, relevance: entryRelevance(for: st, at: boundary))
                )
            }
        }

        let refresh: Date = if st.phase.isActive {
            now.addingTimeInterval(60)
        } else {
            min(now.addingTimeInterval(3600), SmartStackSchedule.nextBoundary(after: now).addingTimeInterval(5))
        }
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }

    func relevance() async -> WidgetRelevance<Void> {
        let now = Date()
        let intervals = SmartStackSchedule.upcomingIntervals(from: now, days: 7)
        let attributes: [WidgetRelevanceAttribute<Void>] = intervals.map { interval in
            let context: RelevantContext
            if #available(watchOS 26.0, *) {
                context = .date(interval: interval, kind: .scheduled)
            } else {
                context = .date(from: interval.start, to: interval.end)
            }
            return WidgetRelevanceAttribute(context: context)
        }
        return WidgetRelevance(attributes)
    }

    private func entryRelevance(for state: KettleState, at date: Date) -> TimelineEntryRelevance? {
        if state.phase.isActive || state.hasBlockingSafetyInterlock {
            return TimelineEntryRelevance(score: 100, duration: 1800)
        }
        if let window = SmartStackSchedule.activeWindow(at: date) {
            return TimelineEntryRelevance(score: 85, duration: max(60, window.end.timeIntervalSince(date)))
        }
        return TimelineEntryRelevance(score: 0)
    }
}

/// Watch Face Complications & Smart Stack Card (Circular, Rectangular, Corner).
/// Tapping opens Bettle Watch directly (no accidental wrist-brush boiling).
struct BettleWatchComplicationView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: WatchKettleEntry

    private var st: KettleState { entry.state }

    var body: some View {
        switch family {
        case .accessoryCircular:
            circularView
        case .accessoryRectangular:
            rectangularView
        case .accessoryCorner:
            cornerView
        default:
            circularView
        }
    }

    private var circularView: some View {
        let blocking = st.hasBlockingSafetyInterlock
        let label = blocking
            ? "▲"
            : (st.phase.isActive && st.currentTemp != nil ? "\(st.currentTemp!)°" : "\(st.targetTemp)°")

        return ZStack {
            AccessoryWidgetBackground()
            if st.phase.isActive || blocking {
                Circle()
                    .trim(from: 0, to: blocking ? 1.0 : st.progressFraction)
                    .stroke(blocking ? Style.err : Style.phaseColor(st.phase), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(3)
            }
            Text(label)
                .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(blocking ? Style.dangerBadgeInk : Style.ink)
                .minimumScaleFactor(0.72)
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    /// Rich glanceable Smart Stack card (full-color) & crisp Watch Face rectangular complication.
    private var rectangularView: some View {
        let blocking = st.hasBlockingSafetyInterlock
        let active = st.phase.isActive
        let isFullColor = (renderingMode == .fullColor)
        let badge = Style.badgePair(for: st.phase, blockingSafety: blocking)

        let eyebrow: String = {
            if blocking || st.monitoringLost { return "SAFETY" }
            if active { return "WATER" }
            return "TARGET"
        }()

        let heroTemp: String = {
            if blocking || st.monitoringLost { return "—" }
            if active { return st.currentTemp.map { "\($0)°" } ?? "…" }
            if st.phase == .connecting || st.phase == .stopping { return "…" }
            return "\(st.targetTemp)°"
        }()

        let badgeIcon: String = {
            if blocking || st.monitoringLost { return "exclamationmark.triangle.fill" }
            switch st.phase {
            case .heating: return "flame.fill"
            case .holding: return "checkmark.seal.fill"
            case .cycling: return "arrow.triangle.2.circlepath"
            case .lifted: return "arrow.up.circle.fill"
            case .connecting, .stopping: return "dot.radiowaves.left.and.right"
            default: return "drop.fill"
            }
        }()

        let badgeText: String = {
            if st.stopConfirmation == .unconfirmedCheckKettle { return "Check" }
            if let fault = st.latchedFault {
                return fault.isResolvedOff ? "Stopped" : "Check"
            }
            if st.monitoringLost { return "Link Lost" }
            switch st.phase {
            case .off: return "Ready"
            case .heating: return "Heating"
            case .holding: return "Holding"
            case .cycling: return "Cycling"
            case .lifted: return "Lifted"
            case .connecting: return "Linking"
            case .stopping: return "Stopping"
            case .offline: return "Offline"
            case .dryBoil: return "Empty"
            case .shutoff: return "Stopped"
            }
        }()

        let detailText: String = {
            if st.stopConfirmation == .unconfirmedCheckKettle { return "Check kettle" }
            if let fault = st.latchedFault {
                return fault.isResolvedOff ? fault.kind.headline : "Check kettle"
            }
            if st.monitoringLost { return "Tap to reconnect" }
            switch st.phase {
            case .heating: return "\(st.estimatedETA) · →\(st.targetTemp)°"
            case .holding: return "Hold \(st.formattedHold)"
            case .cycling: return "Resetting…"
            case .lifted: return st.wasActiveBeforeLift ? "Pouring" : "Off base"
            case .offline: return "Out of range"
            case .connecting: return "Connecting…"
            case .stopping: return "Stopping…"
            default:
                let presetName = BrewPreset.all.first(where: { $0.temp(for: st.unit) == st.targetTemp })?.name
                return presetName.map { "\($0) · Boil" } ?? "Tap to boil"
            }
        }()

        let barColor: Color = {
            if blocking { return Style.err }
            switch st.phase {
            case .holding: return Style.ok
            case .cycling: return Style.warn
            case .heating: return Style.tint
            default: return Style.tint
            }
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                // Big glanceable SF Rounded temperature hero
                VStack(alignment: .leading, spacing: -2) {
                    Text(eyebrow)
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(isFullColor ? Style.ink3 : .secondary)

                    Text(heroTemp)
                        .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(blocking ? Style.dangerBadgeInk : (isFullColor ? Style.ink : .primary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .widgetAccentable(active || blocking)
                }

                Spacer(minLength: 4)

                // Trailing status badge + actionable detail
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: badgeIcon)
                            .font(.system(size: 10, weight: .bold))
                        Text(badgeText)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .lineLimit(1)
                    }
                    .foregroundStyle(
                        isFullColor
                            ? (st.phase == .off ? Style.emberBadgeInk : badge.fg)
                            : .primary
                    )
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(
                                isFullColor
                                    ? (st.phase == .off ? Style.emberBadgeBg : badge.bg)
                                    : Color.primary.opacity(0.14)
                            )
                    )

                    Text(detailText)
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(blocking ? Style.dangerBadgeInk : (isFullColor ? Style.ink2 : .secondary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            // Full-width instrument bar when active or faulted
            if active || blocking {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(isFullColor ? Color.white.opacity(0.14) : Color.primary.opacity(0.18))
                        Capsule(style: .continuous)
                            .fill(isFullColor ? barColor : Color.primary)
                            .frame(width: max(8, geo.size.width * (blocking ? 1.0 : st.progressFraction)))
                            .widgetAccentable()
                    }
                }
                .frame(height: 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            if isFullColor {
                smartStackBackground(blocking: blocking)
            } else {
                Color.clear
            }
        }
    }

    @ViewBuilder
    private func smartStackBackground(blocking: Bool) -> some View {
        let glow: Color = {
            if blocking { return Style.err.opacity(0.28) }
            switch st.phase {
            case .heating: return Style.tint.opacity(0.24)
            case .holding: return Style.ok.opacity(0.22)
            case .cycling, .lifted: return Style.warn.opacity(0.22)
            default: return Style.tint.opacity(0.12)
            }
        }()
        ZStack {
            Color(red: 0.085, green: 0.092, blue: 0.115)
            RadialGradient(
                colors: [glow, Color.clear],
                center: .topTrailing,
                startRadius: 4,
                endRadius: 125
            )
        }
    }

    private var cornerView: some View {
        let blocking = st.hasBlockingSafetyInterlock
        let label = blocking
            ? "▲"
            : (st.phase.isActive && st.currentTemp != nil ? "\(st.currentTemp!)°" : "\(st.targetTemp)°")

        return Text(label)
            .font(Style.bodySemibold)
            .foregroundStyle(blocking ? Style.dangerBadgeInk : Style.phaseColor(st.phase))
            .widgetCurvesContent()
            .widgetLabel {
                Text(blocking ? "Check kettle" : (st.phase == .heating ? st.estimatedETA : "Bettle"))
            }
            .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct BettleWatchComplication: Widget {
    let kind: String = SharedStore.watchComplicationKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchKettleProvider()) { entry in
            BettleWatchComplicationView(entry: entry)
        }
        .configurationDisplayName("Bettle")
        .description("Live kettle temperature and one tap to open Bettle.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner])
    }
}

@main
struct BettleWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        BettleWatchComplication()
    }
}
