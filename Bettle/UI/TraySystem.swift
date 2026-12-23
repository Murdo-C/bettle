import SwiftUI

enum TrayRoute: Equatable, Hashable {
    case keypad
    case brewGuide
    case safety
    case safetyLearn
    case safetyConfirmDisable
    case safetyConfirmPhysicalOff
    case kettleDetails

    var title: String {
        switch self {
        case .keypad: return "Dial Target"
        case .brewGuide: return "Brew Guide"
        case .safety: return "Kettle Protection"
        case .safetyLearn: return "How Guards Work"
        case .safetyConfirmDisable: return "Pause Auto-Cycle?"
        case .safetyConfirmPhysicalOff: return "Confirm Kettle Off"
        case .kettleDetails: return "Kettle Details"
        }
    }

    var leadingIcon: String {
        switch self {
        case .keypad: return "dial.medium.fill"
        case .brewGuide: return "cup.and.saucer.fill"
        case .safety: return "checkmark.shield.fill"
        case .safetyLearn: return "book.closed.fill"
        case .safetyConfirmDisable, .safetyConfirmPhysicalOff: return "exclamationmark.triangle.fill"
        case .kettleDetails: return "slider.horizontal.3"
        }
    }

    var iconTint: Color {
        switch self {
        case .keypad, .brewGuide, .kettleDetails: return BettleColor.emberBadgeInk
        case .safety, .safetyLearn: return BettleColor.safeBadgeInk
        case .safetyConfirmDisable, .safetyConfirmPhysicalOff: return BettleColor.dangerBadgeInk
        }
    }

    var iconBg: Color {
        switch self {
        case .keypad, .brewGuide, .kettleDetails: return BettleColor.emberBadgeBg
        case .safety, .safetyLearn: return BettleColor.safeBadgeBg
        case .safetyConfirmDisable, .safetyConfirmPhysicalOff: return BettleColor.dangerBadgeBg
        }
    }

    var canOverflowCompact: Bool {
        switch self {
        case .keypad, .brewGuide, .kettleDetails: return true
        default: return false
        }
    }
}

@MainActor
@Observable
final class TrayRouter {
    private(set) var stack: [TrayRoute] = []
    private(set) var isForward: Bool = true
    /// True only when stepping between routes inside an already-open tray (never on initial open/close).
    private(set) var isRouteStep: Bool = false

    /// Lifted keypad draft so round-tripping through Brew Guide preserves unfinished digits.
    var keypadDraft: String = ""
    var keypadHasTyped: Bool = false

    var isPresented: Bool { !stack.isEmpty }
    var current: TrayRoute? { stack.last }
    var canGoBack: Bool { stack.count > 1 }

    func present(_ route: TrayRoute, initialTemp: Int? = nil, reduceMotion: Bool = false) {
        if route == .keypad, let initialTemp {
            keypadDraft = "\(initialTemp)"
            keypadHasTyped = false
        }
        isForward = true
        isRouteStep = false
        BettleHaptics.trayOpen()
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : BettleSpring.tray) {
            stack = [route]
        }
    }

    func push(_ route: TrayRoute, reduceMotion: Bool = false) {
        isForward = true
        isRouteStep = true
        BettleHaptics.trayStep()
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : BettleSpring.tray) {
            stack.append(route)
        }
    }

    func pop(reduceMotion: Bool = false) {
        guard stack.count > 1 else {
            dismiss(reduceMotion: reduceMotion)
            return
        }
        isForward = false
        isRouteStep = true
        BettleHaptics.trayStep()
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : BettleSpring.tray) {
            _ = stack.popLast()
        }
    }

    func dismiss(silent: Bool = false, reduceMotion: Bool = false) {
        guard !stack.isEmpty else { return }
        isRouteStep = false
        if !silent { BettleHaptics.trayClose() }
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : BettleSpring.tray) {
            stack.removeAll()
        }
    }
}

/// Dynamic Floating Tray host:
/// - 44 pt hit boxes on Back and Close
/// - Drag-to-dismiss strictly on grabber + header so scrollable bodies never fight swipe
/// - Modal VoiceOver focus + full Reduce Motion compliance
struct TrayHost<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AccessibilityFocusState private var titleFocused: Bool
    @Bindable var router: TrayRouter
    @ViewBuilder let content: (TrayRoute) -> Content

    @State private var dragOffset: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                if router.isPresented {
                    Color.black
                        .opacity(backdropOpacity)
                        .ignoresSafeArea()
                        .transition(.opacity)
                        .onTapGesture {
                            router.dismiss(reduceMotion: reduceMotion)
                        }
                        .accessibilityHidden(true)

                    if let route = router.current {
                        let needsScroll = dynamicTypeSize.isAccessibilitySize || (geo.size.height < 700 && route.canOverflowCompact)
                        trayCard(for: route, maxCardHeight: geo.size.height * 0.84, needsScroll: needsScroll)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 10)
                            .offset(y: dragOffset)
                            .geometryGroup()
                            .compositingGroup()
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .move(edge: .bottom)
                            )
                            .accessibilityAddTraits(.isModal)
                            .zIndex(2)
                            .onAppear {
                                dragOffset = 0
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .onChange(of: router.current) { oldRoute, newRoute in
                if oldRoute == nil && newRoute != nil {
                    dragOffset = 0
                }
                if newRoute != nil {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(120))
                        titleFocused = true
                    }
                }
            }
        }
    }

    private var backdropOpacity: Double {
        let progress = max(0.0, min(1.0, 1.0 - Double(dragOffset / 340.0)))
        return 0.44 * progress
    }

    private func trayCard(for route: TrayRoute, maxCardHeight: CGFloat, needsScroll: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 10) {
                Capsule(style: .continuous)
                    .fill(BettleColor.mutedGaugeFill)
                    .frame(width: 36, height: 4.5)
                    .accessibilityHidden(true)

                HStack(spacing: 8) {
                    if router.canGoBack {
                        Button {
                            router.pop(reduceMotion: reduceMotion)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(BettleColor.ink)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(BettleColor.pill))
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .buttonStyle(BettlePressStyle(pressedScale: 0.90))
                        .accessibilityLabel("Back")
                        .transition(.opacity)
                    } else {
                        ZStack {
                            Circle()
                                .fill(route.iconBg)
                                .frame(width: 34, height: 34)
                            Image(systemName: route.leadingIcon)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(route.iconTint)
                        }
                        .frame(width: 38, height: 44)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                    }

                    Text(route.title)
                        .font(.bettleStyle(.title3, weight: .bold))
                        .foregroundStyle(BettleColor.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($titleFocused)
                        .accessibilityIdentifier("bettle.trayTitle")
                        .id(route.title)

                    Spacer(minLength: 8)

                    Button {
                        router.dismiss(reduceMotion: reduceMotion)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(BettleColor.ink2)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(BettleColor.pill))
                            .rotationEffect(.degrees((router.canGoBack && !reduceMotion) ? 90 : 0))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(BettlePressStyle(pressedScale: 0.90))
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("bettle.trayClose")
                }
            }
            .contentShape(Rectangle())
            .gesture(dismissDragGesture, including: needsScroll ? .all : .none)

            if needsScroll {
                ScrollView {
                    trayBody(for: route)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: max(220, maxCardHeight - 108))
                .clipped()
            } else {
                trayBody(for: route)
                    .clipped()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .fill(BettleColor.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 36, style: .continuous)
                        .strokeBorder(BettleColor.hairline, lineWidth: 1)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
        .simultaneousGesture(dismissDragGesture, including: needsScroll ? .none : .all)
    }

    private func trayBody(for route: TrayRoute) -> some View {
        ZStack(alignment: .top) {
            content(route)
                .id(route)
                .transition(
                    (!router.isRouteStep || reduceMotion)
                        ? .identity
                        : .asymmetric(
                            insertion: .opacity
                                .combined(with: .offset(x: router.isForward ? 18 : -18)),
                            removal: .opacity
                                .combined(with: .offset(x: router.isForward ? -18 : 18))
                        )
                )
        }
        .padding(.bottom, 2)
    }

    private var dismissDragGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                let dy = value.translation.height
                let dx = value.translation.width
                // Ignore mostly-horizontal drags so button taps / swipes stay crisp
                guard dragOffset != 0 || abs(dy) > abs(dx) else { return }
                if dy >= 0 {
                    dragOffset = dy
                } else {
                    dragOffset = -pow(abs(dy), 0.65)
                }
            }
            .onEnded { value in
                let dy = value.translation.height
                let predicted = value.predictedEndTranslation.height
                let shouldDismiss = dy > 90 || predicted > 190
                if shouldDismiss {
                    // Keep current dragOffset intact so .move(edge: .bottom) glides smoothly
                    // from where the thumb released instead of bouncing back up to 0 first.
                    router.dismiss(reduceMotion: reduceMotion)
                } else {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.14) : BettleSpring.bouncy) {
                        dragOffset = 0
                    }
                }
            }
    }
}
