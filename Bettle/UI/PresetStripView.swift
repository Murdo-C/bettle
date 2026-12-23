import SwiftUI

/// Tactile brew preset strip:
/// - Full-opacity `emberOnFill` on selected label (passes WCAG AA 5.20:1 Light / 7.22:1 Dark!)
/// - Cancellable bounce task so rapid taps never prematurely clear a newer bounce
/// - Stacks cleanly into 2×2 grid at Accessibility Dynamic Type sizes
struct PresetStripView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let targetTemp: Int
    let unit: TempUnit
    var embedded: Bool = false
    let onSelect: (BrewPreset) -> Void

    @Namespace private var highlightNS
    @State private var bouncingID: String? = nil
    @State private var bounceTask: Task<Void, Never>? = nil

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    presetButtons
                }
            } else {
                HStack(spacing: 8) {
                    presetButtons
                }
            }
        }
        .animation(reduceMotion ? .none : BettleSpring.snappy, value: targetTemp)
    }

    @ViewBuilder
    private var presetButtons: some View {
        ForEach(BrewPreset.all) { preset in
            let temp = preset.temp(for: unit)
            let selected = (targetTemp == temp)
            let isBouncing = (bouncingID == preset.id && !reduceMotion)

            Button {
                bounceTask?.cancel()
                if !reduceMotion {
                    bouncingID = preset.id
                    bounceTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(135))
                        guard !Task.isCancelled else { return }
                        if bouncingID == preset.id { bouncingID = nil }
                    }
                }
                BettleHaptics.presetBounce()
                onSelect(preset)
            } label: {
                VStack(spacing: 5) {
                    Image(systemName: preset.icon)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(selected ? BettleColor.emberOnFill : BettleColor.emberAccent)
                        .scaleEffect(
                            x: isBouncing ? 1.22 : 1.0,
                            y: isBouncing ? 0.80 : 1.0
                        )
                        .animation(reduceMotion ? .none : BettleSpring.bouncy, value: isBouncing)

                    Text("\(temp)°")
                        .font(.bettleStyle(.callout, weight: .bold).monospacedDigit())
                        .foregroundStyle(selected ? BettleColor.emberOnFill : BettleColor.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text(preset.name)
                        .font(.bettleStyle(.caption2, weight: .semibold))
                        .foregroundStyle(selected ? BettleColor.emberOnFill : BettleColor.ink2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .padding(.vertical, 10)
                .padding(.horizontal, 4)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: embedded ? 16 : 20, style: .continuous)
                            .fill(BettleColor.emberFill)
                            .matchedGeometryEffect(id: "presetSelection", in: highlightNS)
                    } else {
                        RoundedRectangle(cornerRadius: embedded ? 16 : 20, style: .continuous)
                            .fill(embedded ? BettleColor.surface : BettleColor.card)
                            .overlay(
                                RoundedRectangle(cornerRadius: embedded ? 16 : 20, style: .continuous)
                                    .strokeBorder(embedded ? Color.clear : BettleColor.hairline, lineWidth: 1)
                            )
                    }
                }
            }
            .buttonStyle(BettlePressStyle(pressedScale: 0.94))
            .accessibilityLabel("\(preset.name), \(temp) degrees")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("bettle.preset.\(preset.tempC)")
        }
    }
}
