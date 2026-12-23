import SwiftUI

/// Equal-height Eyes-Zone Telemetry Bento:
/// - Stacks vertically at Accessibility Dynamic Type sizes so text never clips
/// - Side-by-side tiles share exact intrinsic height via `fixedSize(horizontal: false, vertical: true)`
/// - Rate sits on its own clean row so `HEAT CURVE` never collides on 375 pt iPhone SE
/// - Scientifically honest timestamped time-axis curve (no fake synthetic points, includes target in both bounds)
struct ThermalFillCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let state: KettleState
    let history: [TempPoint]
    let onTapDetails: () -> Void

    private var displayedMl: Int? {
        if let live = state.estimatedFillMl { return live }
        if !state.phase.isActive && state.phase != .dryBoil { return state.lastMeasuredFillMl }
        return nil
    }

    private var isLastSessionFill: Bool {
        state.estimatedFillMl == nil && !state.phase.isActive && state.lastMeasuredFillMl != nil
    }

    private var fillFraction: CGFloat {
        guard let ml = displayedMl else {
            return state.phase == .heating ? 0.24 : 0.0
        }
        return CGFloat(min(1.0, max(0.14, Double(ml) / 900.0)))
    }

    private var fillHeadline: String {
        if state.phase == .dryBoil { return "Empty" }
        if let ml = displayedMl { return "~\(ml) ml" }
        if state.phase == .heating { return "Warming" }
        if state.phase == .holding { return "Ready" }
        return "Auto"
    }

    private var fillSubtext: String {
        if state.phase == .dryBoil { return "Dry shutoff" }
        if state.isLowWaterCaution && state.phase == .heating { return "Very low fill" }
        if let ml = displayedMl {
            let cups = max(1, Int((Double(ml) / 250.0).rounded()))
            let unitText = cups == 1 ? "~1 cup" : "~\(cups) cups"
            return isLastSessionFill ? "Last · \(unitText)" : unitText
        }
        if state.phase == .heating { return "Estimating…" }
        return "Est. on boil"
    }

    private var rateLabel: String? {
        guard let r = state.heatingRateCPerSec, state.phase == .heating else { return nil }
        let display = state.unit == .celsius ? r : r * 1.8
        return String(format: "+%.2f°/s", display)
    }

    var body: some View {
        Button(action: onTapDetails) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 12) {
                    waterFillTile
                    rightTelemetryTile
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    waterFillTile
                    rightTelemetryTile
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(BettlePressStyle(pressedScale: 0.98))
        .accessibilityHint("Opens kettle telemetry and connection controls")
    }

    private var waterFillTile: some View {
        let headlineColor: Color = state.phase == .dryBoil
            ? BettleColor.dangerBadgeInk
            : (isLastSessionFill ? BettleColor.ink2 : BettleColor.ink)
        let subtextColor: Color = state.isLowWaterCaution ? BettleColor.warnBadgeInk : BettleColor.ink2
        let barHeight: CGFloat = max(displayedMl != nil ? 12 : 0, 56 * fillFraction)

        return VStack(alignment: .leading, spacing: 10) {
            Text("WATER FILL")
                .font(.bettleStyle(.caption2, weight: .bold))
                .foregroundStyle(BettleColor.ink2)
                .tracking(0.7)
                .lineLimit(1)

            Spacer(minLength: 0)

            HStack(alignment: .bottom, spacing: 12) {
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(BettleColor.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(BettleColor.hairline, lineWidth: 1)
                        )
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(fillBarColor)
                        .frame(height: barHeight)
                        .padding(3)
                        .animation(
                            reduceMotion ? .none : .spring(response: 0.55, dampingFraction: 0.80),
                            value: fillFraction
                        )
                }
                .frame(width: 24, height: 62)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(fillHeadline)
                        .font(.bettleStyle(.title3, weight: .bold).monospacedDigit())
                        .foregroundStyle(headlineColor)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)

                    Text(fillSubtext)
                        .font(.bettleStyle(.caption, weight: .semibold))
                        .foregroundStyle(subtextColor)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cardPlate)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Estimated water fill")
        .accessibilityValue("\(fillHeadline), \(fillSubtext)")
    }

    private var rightTelemetryTile: some View {
        let rateColor: Color = state.isLowWaterCaution ? BettleColor.warnBadgeInk : BettleColor.emberAccent
        let holdIcon: String = state.holdSwitchOn ? "timer" : "timer.circle"
        let holdIconColor: Color = state.holdSwitchOn ? BettleColor.safeBadgeInk : BettleColor.ink2
        let holdTitle: String = state.holdSwitchOn ? "60 min Hold" : "Hold Off"
        let holdSub: String = state.holdSwitchOn ? "Back switch is on" : "Stops at target"
        let rightLabel: String = state.phase.isActive ? "Live heating curve" : "Hold switch"
        let rightValue: String = state.phase.isActive
            ? (rateLabel ?? "Waiting for temperature trend")
            : (state.holdSwitchOn ? "60 minute hold enabled" : "Hold disabled")

        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(state.phase.isActive ? "HEAT CURVE" : "HOLD MODE")
                    .font(.bettleStyle(.caption2, weight: .bold))
                    .foregroundStyle(BettleColor.ink2)
                    .tracking(0.7)
                    .lineLimit(1)

                if let rate = rateLabel {
                    Text(rate)
                        .font(.bettleStyle(.caption, weight: .bold).monospacedDigit())
                        .foregroundStyle(rateColor)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if state.phase.isActive {
                LiveHeatCurveView(
                    history: history,
                    targetTemp: state.targetTemp,
                    estimatedETASeconds: state.estimatedETASeconds,
                    tint: curveTint
                )
                .frame(minHeight: 62)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: holdIcon)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(holdIconColor)
                        Text(holdTitle)
                            .font(.bettleStyle(.title3, weight: .bold))
                            .foregroundStyle(BettleColor.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                    }
                    Text(holdSub)
                        .font(.bettleStyle(.caption, weight: .semibold))
                        .foregroundStyle(BettleColor.ink2)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .bottomLeading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cardPlate)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(rightLabel)
        .accessibilityValue(rightValue)
    }

    private var curveTint: Color {
        if state.phase == .holding { return BettleColor.safeFill }
        if state.isLowWaterCaution || state.phase == .cycling { return BettleColor.warnGraphStroke }
        return BettleColor.emberFill
    }

    private var fillBarColor: Color {
        if state.phase == .dryBoil { return BettleColor.dangerFill }
        if state.isLowWaterCaution { return BettleColor.warnGraphStroke }
        if isLastSessionFill { return BettleColor.mutedGaugeFill }
        if state.estimatedFillMl != nil {
            return state.phase == .holding ? BettleColor.safeFill : BettleColor.emberFill
        }
        return BettleColor.mutedGaugeFill
    }

    private var cardPlate: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(BettleColor.card)
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(BettleColor.hairline, lineWidth: 1)
            )
    }
}

/// Scientifically truthful time-axis temperature curve:
/// - Suppresses drawing until >= 2 real timestamped points arrive (no fake 24°C synthesis!)
/// - Plots real elapsed seconds on X-axis (retaining plateaus!)
/// - Includes `targetTemp` in BOTH lower and upper Y-domain bounds (never clips when target < current!)
/// - Projects dotted ETA line ONLY along true time ratio `elapsed / (elapsed + eta)` when learned
private struct LiveHeatCurveView: View {
    let history: [TempPoint]
    let targetTemp: Int
    let estimatedETASeconds: Int?
    let tint: Color

    var body: some View {
        if history.count < 2 {
            VStack(alignment: .leading, spacing: 2) {
                Spacer(minLength: 0)
                Text("Tracking…")
                    .font(.bettleStyle(.subheadline, weight: .bold))
                    .foregroundStyle(BettleColor.ink2)
                Text("Waiting for trend")
                    .font(.bettleStyle(.caption, weight: .semibold))
                    .foregroundStyle(BettleColor.ink3)
            }
            .frame(maxWidth: .infinity, alignment: .bottomLeading)
        } else {
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                if w >= 12 && h >= 24 {
                    chartBody(w: w, h: h)
                }
            }
        }
    }

    private func chartBody(w: CGFloat, h: CGFloat) -> some View {
        let temps = history.map { Double($0.temp) }
        let startVal = temps.first ?? Double(targetTemp)
        let minObs = temps.min() ?? startVal
        let maxObs = temps.max() ?? startVal
        let targetD = Double(targetTemp)

        // Include targetTemp in BOTH min and max bounds so lowering target never clips out of frame!
        let low = min(minObs, targetD) - 2.0
        let high = max(maxObs, targetD) + 2.0
        let ySpan = max(8.0, high - low)

        let yFor: (Double) -> CGFloat = { val in
            let norm = max(0.0, min(1.0, (val - low) / ySpan))
            return h - 12 - CGFloat(norm) * (h - 24)
        }

        let t0 = history.first?.time ?? 0
        let tLast = history.last?.time ?? t0
        let elapsed = max(1.0, tLast - t0)
        let projectedExtra: TimeInterval = {
            guard let eta = estimatedETASeconds, eta > 2, let lastTemp = history.last?.temp, lastTemp < targetTemp else {
                return 0
            }
            return min(Double(eta), elapsed * 3.0)
        }()
        let totalTime = max(1.0, elapsed + projectedExtra)
        let plotW = max(8.0, w - 6.0)

        let xFor: (TimeInterval) -> CGFloat = { t in
            let norm = max(0.0, min(1.0, (t - t0) / totalTime))
            return 2.0 + CGFloat(norm) * plotW
        }

        let targetY = yFor(targetD)
        let endX = xFor(tLast)
        let endY = yFor(Double(history.last?.temp ?? Int(startVal)))

        return ZStack {
            // High-contrast dashed target reference line (>= 4.7:1!)
            Path { p in
                p.move(to: CGPoint(x: 0, y: targetY))
                p.addLine(to: CGPoint(x: w, y: targetY))
            }
            .stroke(BettleColor.graphTargetLine, style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))

            // Subtle under-curve fill
            Path { p in
                for (idx, pt) in history.enumerated() {
                    let x = xFor(pt.time)
                    let y = yFor(Double(pt.temp))
                    if idx == 0 { p.move(to: CGPoint(x: x, y: y)) }
                    else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
                p.addLine(to: CGPoint(x: endX, y: h - 8))
                p.addLine(to: CGPoint(x: xFor(t0), y: h - 8))
                p.closeSubpath()
            }
            .fill(
                LinearGradient(
                    colors: [tint.opacity(0.20), tint.opacity(0.02)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            // True time-proportional dotted projection when slope is learned
            if projectedExtra > 0 {
                Path { p in
                    p.move(to: CGPoint(x: endX, y: endY))
                    p.addLine(to: CGPoint(x: 2.0 + plotW, y: targetY))
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [3, 4]))
            }

            // Measured time-series curve
            Path { p in
                for (idx, pt) in history.enumerated() {
                    let x = xFor(pt.time)
                    let y = yFor(Double(pt.temp))
                    if idx == 0 { p.move(to: CGPoint(x: x, y: y)) }
                    else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

            // Live endpoint dot
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
                .position(x: endX, y: endY)

            // Direct minimal edge annotations
            VStack {
                HStack {
                    Spacer()
                    Text("\(targetTemp)°")
                        .font(.bettleStyle(.caption2, weight: .bold).monospacedDigit())
                        .foregroundStyle(BettleColor.ink2)
                }
                Spacer()
                HStack {
                    Text("\(Int(startVal))°")
                        .font(.bettleStyle(.caption2, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BettleColor.ink2)
                    Spacer()
                }
            }
        }
    }
}

/// Unified Concentric Thumb-Zone Target + Presets Card (adaptive heights for Dynamic Type!).
struct ThumbTargetCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: KettleState
    let onTapKeypad: () -> Void
    let onNudgeTemp: (Int) -> Void
    let onSelectPreset: (BrewPreset) -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                stepButton(
                    symbol: "minus",
                    label: "Decrease target temperature",
                    identifier: "bettle.stepDown",
                    disabled: state.targetTemp <= state.unit.minTarget
                ) {
                    onNudgeTemp(-1)
                }

                Button(action: onTapKeypad) {
                    HStack(spacing: 8) {
                        Image(systemName: "square.grid.3x3.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(BettleColor.emberAccent)

                        Text("Target")
                            .font(.bettleStyle(.subheadline, weight: .semibold))
                            .foregroundStyle(BettleColor.ink2)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text("\(state.targetTemp)\(state.unit.symbol)")
                            .font(.bettleStyle(.title2, weight: .bold).monospacedDigit())
                            .foregroundStyle(BettleColor.ink)
                            .contentTransition(reduceMotion ? .identity : .numericText())
                            .animation(reduceMotion ? .none : BettleSpring.digit, value: state.targetTemp)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(BettleColor.surface)
                    )
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.96))
                .accessibilityLabel("Target temperature")
                .accessibilityValue("\(state.targetTemp) degrees \(state.unit == .celsius ? "Celsius" : "Fahrenheit")")
                .accessibilityHint("Opens number pad to enter an exact temperature")
                .accessibilityIdentifier("bettle.targetButton")

                stepButton(
                    symbol: "plus",
                    label: "Increase target temperature",
                    identifier: "bettle.stepUp",
                    disabled: state.targetTemp >= state.unit.maxTarget
                ) {
                    onNudgeTemp(1)
                }
            }

            PresetStripView(
                targetTemp: state.targetTemp,
                unit: state.unit,
                embedded: true,
                onSelect: onSelectPreset
            )
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(BettleColor.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(BettleColor.hairline, lineWidth: 1)
                )
        )
    }

    private func stepButton(symbol: String, label: String, identifier: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(disabled ? BettleColor.ink3.opacity(0.45) : BettleColor.ink)
                .frame(width: 46, height: 46)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(BettleColor.surface)
                )
        }
        .buttonStyle(BettlePressStyle(pressedScale: 0.91))
        .disabled(disabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}
