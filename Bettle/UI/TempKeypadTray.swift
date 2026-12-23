import SwiftUI

/// Animated numeric keypad with lifted draft state, 44 pt minimum hit targets,
/// combined VoiceOver value, and Reduce Motion support.
struct TempKeypadTray: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var keypadDigitSize: CGFloat = 54

    @Bindable var router: TrayRouter
    let unit: TempUnit
    let onCommit: (Int) -> Void
    let onOpenGuide: () -> Void

    @State private var shakeTrigger: CGFloat = 0
    @State private var rangeWarning: String? = nil

    private var digits: String { router.keypadDraft }
    private var parsedTemp: Int? { Int(digits) }

    private var isValid: Bool {
        guard let v = parsedTemp else { return false }
        return v >= unit.minTarget && v <= unit.maxTarget
    }

    private var digitItems: [(id: String, char: String, index: Int)] {
        let chars = digits.isEmpty ? ["0"] : digits.map { String($0) }
        return chars.enumerated().map { idx, ch in
            (id: "\(idx)-\(ch)-\(digits.isEmpty ? "empty" : "val")", char: ch, index: idx)
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    ForEach(digitItems, id: \.id) { item in
                        Text(item.char)
                            .font(.system(size: min(keypadDigitSize, 66), weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(digits.isEmpty ? BettleColor.ink3 : BettleColor.ink)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .asymmetric(
                                        insertion: .opacity
                                            .combined(with: .scale(scale: 0.68))
                                            .combined(with: .offset(y: 16)),
                                        removal: .opacity
                                            .combined(with: .scale(scale: 0.74))
                                            .combined(with: .offset(y: item.index == 0 ? -20 : 14))
                                    )
                            )
                    }
                    Text(unit.symbol)
                        .font(.bettleStyle(.title2, weight: .bold))
                        .foregroundStyle(BettleColor.ink2)
                        .offset(y: -12)
                }
                .frame(minHeight: 62)
                .modifier(ShakeEffect(shakes: shakeTrigger, enabled: !reduceMotion))
                .animation(reduceMotion ? .none : BettleSpring.digit, value: digits)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Entered target temperature")
                .accessibilityValue(digits.isEmpty ? "Empty" : "\(digits) degrees \(unit == .celsius ? "Celsius" : "Fahrenheit")")

                Group {
                    if let warning = rangeWarning {
                        Label(warning, systemImage: "exclamationmark.circle.fill")
                            .font(.bettleStyle(.footnote, weight: .bold))
                            .foregroundStyle(BettleColor.dangerBadgeInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Capsule(style: .continuous).fill(BettleColor.dangerBadgeBg))
                            .transition(.opacity)
                    } else {
                        Text("Range \(unit.minTarget)° – \(unit.maxTarget)\(unit.symbol)")
                            .font(.bettleStyle(.footnote, weight: .semibold).monospacedDigit())
                            .foregroundStyle(BettleColor.ink2)
                            .padding(.vertical, 5)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? .none : BettleSpring.snappy, value: rangeWarning)
            }
            .frame(maxWidth: .infinity)

            // Quick Tap Chips (full 44 pt hit height!)
            HStack(spacing: 8) {
                ForEach(quickValues, id: \.self) { val in
                    let active = parsedTemp == val
                    Button {
                        BettleHaptics.softTick()
                        rangeWarning = nil
                        router.keypadHasTyped = true
                        withAnimation(reduceMotion ? .none : BettleSpring.digit) {
                            router.keypadDraft = "\(val)"
                        }
                    } label: {
                        Text("\(val)°")
                            .font(.bettleStyle(.footnote, weight: .bold).monospacedDigit())
                            .foregroundStyle(active ? BettleColor.emberOnFill : BettleColor.ink)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(active ? BettleColor.emberFill : BettleColor.pill)
                            )
                    }
                    .buttonStyle(BettlePressStyle(pressedScale: 0.93))
                    .accessibilityLabel("Set to \(val) degrees")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }

            // 3x4 Tactile 52 pt Keypad
            let rows: [[String]] = [
                ["1", "2", "3"],
                ["4", "5", "6"],
                ["7", "8", "9"],
                ["guide", "0", "back"]
            ]

            VStack(spacing: 8) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: 8) {
                        ForEach(row, id: \.self) { key in
                            keypadButton(for: key)
                        }
                    }
                }
            }

            Button {
                if let value = parsedTemp, isValid {
                    BettleHaptics.success()
                    onCommit(value)
                } else {
                    triggerInvalidShake("Enter \(unit.minTarget)° to \(unit.maxTarget)\(unit.symbol)")
                }
            } label: {
                Text(isValid ? "Set \(parsedTemp ?? unit.defaultTarget)\(unit.symbol)" : "Enter \(unit.minTarget)–\(unit.maxTarget)°")
                    .font(.bettleStyle(.headline, weight: .bold).monospacedDigit())
                    .foregroundStyle(isValid ? BettleColor.emberOnFill : BettleColor.ink2)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 54)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isValid ? BettleColor.emberFill : BettleColor.pill)
                    )
            }
            .buttonStyle(BettlePressStyle(pressedScale: 0.96))
            .animation(reduceMotion ? .none : BettleSpring.snappy, value: isValid)
        }
    }

    private var quickValues: [Int] {
        unit == .celsius ? [80, 90, 94, 100] : [176, 194, 201, 212]
    }

    @ViewBuilder
    private func keypadButton(for key: String) -> some View {
        Button {
            handleKey(key)
        } label: {
            Group {
                if key == "back" {
                    Image(systemName: "delete.left.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(BettleColor.ink)
                } else if key == "guide" {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(BettleColor.emberBadgeInk)
                } else {
                    Text(key)
                        .font(.bettleStyle(.title2, weight: .semibold).monospacedDigit())
                        .foregroundStyle(BettleColor.ink)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(key == "guide" ? BettleColor.emberBadgeBg : BettleColor.surface)
            )
        }
        .buttonStyle(BettlePressStyle(pressedScale: 0.91))
        .accessibilityLabel(key == "back" ? "Delete digit" : (key == "guide" ? "Open brew guide" : key))
    }

    private func handleKey(_ key: String) {
        if key == "guide" {
            onOpenGuide()
            return
        }

        if key == "back" {
            rangeWarning = nil
            if router.keypadDraft.isEmpty {
                triggerInvalidShake("Type a temperature")
                return
            }
            BettleHaptics.keyTap()
            router.keypadHasTyped = true
            withAnimation(reduceMotion ? .none : BettleSpring.digit) {
                _ = router.keypadDraft.removeLast()
            }
            return
        }

        let base = router.keypadHasTyped ? router.keypadDraft : ""
        let candidate = (base == "0" ? "" : base) + key
        if candidate.count > 3 {
            triggerInvalidShake("Max \(unit.maxTarget)\(unit.symbol)")
            return
        }
        if let num = Int(candidate), num > unit.maxTarget {
            triggerInvalidShake("Max is \(unit.maxTarget)\(unit.symbol)")
            return
        }

        BettleHaptics.keyTap()
        rangeWarning = nil
        router.keypadHasTyped = true
        withAnimation(reduceMotion ? .none : BettleSpring.digit) {
            router.keypadDraft = candidate
        }
    }

    private func triggerInvalidShake(_ message: String) {
        rangeWarning = message
        BettleHaptics.errorShake()
        if !reduceMotion {
            withAnimation(.linear(duration: 0.34)) {
                shakeTrigger += 1
            }
        }
    }
}

struct BrewGuideTray: View {
    let unit: TempUnit
    let currentTemp: Int
    let onPick: (Int) -> Void

    private struct GuideItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let tempC: Int
        let tempF: Int
        let icon: String

        func temp(for unit: TempUnit) -> Int { unit == .celsius ? tempC : tempF }
    }

    private let items: [GuideItem] = [
        GuideItem(id: "green", title: "Green Tea / Matcha", subtitle: "Avoids bitterness & preserves sweetness", tempC: 80, tempF: 176, icon: "leaf.fill"),
        GuideItem(id: "oolong", title: "Oolong & White Tea", subtitle: "Opens delicate aromatics", tempC: 85, tempF: 185, icon: "wind"),
        GuideItem(id: "dark", title: "Dark Roast Coffee", subtitle: "Smooth chocolate body, low astringency", tempC: 90, tempF: 194, icon: "cup.and.saucer.fill"),
        GuideItem(id: "light", title: "Light Roast Pour-Over", subtitle: "Daily V60 sweet spot", tempC: 94, tempF: 201, icon: "drop.fill"),
        GuideItem(id: "boil", title: "Black Tea & Herbal", subtitle: "Full extraction at rolling boil", tempC: 100, tempF: 212, icon: "flame.fill")
    ]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(items) { item in
                let t = item.temp(for: unit)
                let selected = (t == currentTemp)
                Button {
                    BettleHaptics.presetBounce()
                    onPick(t)
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(BettleColor.emberBadgeBg)
                                .frame(width: 40, height: 40)
                            Image(systemName: item.icon)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(BettleColor.emberBadgeInk)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.bettleStyle(.subheadline, weight: .bold))
                                .foregroundStyle(BettleColor.ink)
                            Text(item.subtitle)
                                .font(.bettleStyle(.caption, weight: .medium))
                                .foregroundStyle(BettleColor.ink2)
                        }

                        Spacer(minLength: 8)

                        Text("\(t)\(unit.shortSymbol)")
                            .font(.bettleStyle(.subheadline, weight: .bold).monospacedDigit())
                            .foregroundStyle(selected ? BettleColor.emberOnFill : BettleColor.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selected ? BettleColor.emberFill : BettleColor.pill)
                            )
                    }
                    .padding(12)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(BettleColor.surface)
                    )
                }
                .buttonStyle(BettlePressStyle(pressedScale: 0.97))
                .accessibilityLabel("\(item.title), \(t) degrees")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}
