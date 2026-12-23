import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var ble: BettleBLE
    @State private var tray = TrayRouter()

    private var st: KettleState { ble.state }

    private var hasPinnedSafetyBanner: Bool {
        st.latchedFault != nil ||
        st.phase == .cycling ||
        st.stopConfirmation == .unconfirmedCheckKettle ||
        (st.isLowWaterCaution && st.phase == .heating) ||
        st.monitoringLost
    }

    var body: some View {
        ZStack {
            BettleColor.canvas
                .ignoresSafeArea()

            // Eyes-High (Telemetry) / Thumbs-Low (Interactive Controls)
            // Safety banners ALWAYS stay pinned outside the ScrollView on compact screens!
            ViewThatFits(in: .vertical) {
                VStack(spacing: 0) {
                    eyesTopSection(includeSafetyInline: true)
                    Spacer(minLength: 16)
                    thumbControlDeck
                }

                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 14) {
                            eyesTopSection(includeSafetyInline: false)
                            thumbSecondaryControls
                                .padding(.horizontal, 16)
                        }
                        .padding(.bottom, 12)
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)

                    VStack(spacing: 10) {
                        if hasPinnedSafetyBanner {
                            activeSafetyBanner
                        }
                        KettleActionDock(
                            state: st,
                            onPrimaryTap: { ble.primaryAction() }
                        )
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 14)
                    .background(BettleColor.canvas)
                }
            }
            .scaleEffect((tray.isPresented && !reduceMotion) ? 0.97 : 1.0)
            .animation(reduceMotion ? .none : BettleSpring.tray, value: tray.isPresented)
            .accessibilityHidden(tray.isPresented)

            // Dynamic Floating Tray Overlay (auto-dismisses on EVERY safety transition!)
            TrayHost(router: tray) { route in
                trayContent(for: route)
            }
        }
        .onChange(of: ble.safetyEventSequence) { _, _ in
            if tray.isPresented {
                tray.dismiss(silent: true, reduceMotion: reduceMotion)
            }
            announceSafetyToVoiceOver()
        }
    }

    // MARK: - Top Half: Eyes Zone

    private func eyesTopSection(includeSafetyInline: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            headerRow

            #if DEBUG
            if ble.isPreviewMode {
                previewBanner
            }
            #endif

            if includeSafetyInline && hasPinnedSafetyBanner {
                activeSafetyBanner
            } else if !hasPinnedSafetyBanner, let toast = ble.inlineNotice {
                toastBar(toast)
            }

            KettleHeroCard(
                state: st,
                isConnected: ble.isConnected,
                isPreviewMode: ble.isPreviewMode,
                onTapStatus: { tray.present(.kettleDetails, reduceMotion: reduceMotion) }
            )

            ThermalFillCard(
                state: st,
                history: ble.tempHistory,
                onTapDetails: { tray.present(.kettleDetails, reduceMotion: reduceMotion) }
            )
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: - Bottom Half: Thumb Zone

    private var thumbControlDeck: some View {
        VStack(spacing: 12) {
            thumbSecondaryControls

            KettleActionDock(
                state: st,
                onPrimaryTap: { ble.primaryAction() }
            )
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    private var thumbSecondaryControls: some View {
        ThumbTargetCard(
            state: st,
            onTapKeypad: { tray.present(.keypad, initialTemp: st.targetTemp, reduceMotion: reduceMotion) },
            onNudgeTemp: { delta in
                BettleHaptics.softTick()
                ble.setTargetTemp(st.targetTemp + delta)
            },
            onSelectPreset: { preset in
                ble.setTargetTemp(preset.temp(for: st.unit))
            }
        )
    }

    // MARK: - Top Header

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text("Bettle")
                .font(.bettleStyle(.title2, weight: .bold))
                .foregroundStyle(BettleColor.ink)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            GuardBadge(
                arming: st.guardArming,
                cyclesUsed: st.cyclesUsedThisSession
            ) {
                tray.present(.safety, reduceMotion: reduceMotion)
            }

            Button {
                tray.present(.kettleDetails, reduceMotion: reduceMotion)
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(BettleColor.ink)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(BettleColor.card).overlay(Circle().strokeBorder(BettleColor.hairline, lineWidth: 1)))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(BettlePressStyle(pressedScale: 0.92))
            .accessibilityLabel("Kettle details")
            .accessibilityHint("Opens Bluetooth telemetry and connection controls")
            .accessibilityIdentifier("bettle.detailsButton")
        }
        .frame(minHeight: 44)
    }

    // MARK: - Priority Safety Banners

    @ViewBuilder
    private var activeSafetyBanner: some View {
        if let fault = st.latchedFault {
            faultCard(fault)
        } else if st.stopConfirmation == .unconfirmedCheckKettle {
            unconfirmedStopCard
        } else if st.phase == .cycling {
            cyclingCard
        } else if st.monitoringLost {
            monitoringLostCard
        } else if st.isLowWaterCaution && st.phase == .heating {
            lowWaterCard
        }
    }

    #if DEBUG
    private var previewBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(BettleColor.emberAccent)
            Text("Debug UI Preview")
                .font(.bettleStyle(.footnote, weight: .bold))
                .foregroundStyle(BettleColor.ink)
            Spacer()
            Button("Exit") {
                ble.exitDebugPreview()
            }
            .font(.bettleStyle(.footnote, weight: .bold))
            .foregroundStyle(BettleColor.emberAccent)
            .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(BettleColor.card)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(BettleColor.emberFill.opacity(0.45), lineWidth: 1))
        )
    }
    #endif

    private func faultCard(_ fault: LatchedFault) -> some View {
        Button {
            tray.present(.safety, reduceMotion: reduceMotion)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(BettleColor.dangerBadgeInk)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(fault.kind.headline)
                        .font(.bettleStyle(.subheadline, weight: .bold))
                        .foregroundStyle(BettleColor.dangerBadgeInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(fault.reason) · \(fault.confirmationDetail)")
                        .font(.bettleStyle(.caption, weight: .semibold))
                        .foregroundStyle(BettleColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(BettleColor.dangerBadgeBg)
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(BettleColor.dangerFill.opacity(0.4), lineWidth: 1))
            )
        }
        .buttonStyle(BettlePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens protection and verification options")
    }

    private var unconfirmedStopCard: some View {
        Button {
            tray.present(.safety, reduceMotion: reduceMotion)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(BettleColor.dangerBadgeInk)
                Text("Stop unconfirmed over Bluetooth — check the physical kettle or retry Stop.")
                    .font(.bettleStyle(.footnote, weight: .bold))
                    .foregroundStyle(BettleColor.dangerBadgeInk)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(BettleColor.dangerBadgeInk)
            }
            .padding(14)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(BettleColor.dangerBadgeBg)
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(BettleColor.dangerFill.opacity(0.4), lineWidth: 1))
            )
        }
        .buttonStyle(BettlePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens stop recovery and physical verification options")
    }

    private var cyclingCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(BettleColor.warnBadgeInk)
            VStack(alignment: .leading, spacing: 2) {
                Text("Thermistor jump detected — cycling power")
                    .font(.bettleStyle(.footnote, weight: .bold))
                    .foregroundStyle(BettleColor.warnBadgeInk)
                Text(st.lastGuardMessage ?? "Off 1.5 s then resuming")
                    .font(.bettleStyle(.caption, weight: .semibold))
                    .foregroundStyle(BettleColor.ink)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(BettleColor.warnBadgeBg)
        )
    }

    private var monitoringLostCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(BettleColor.warnBadgeInk)
            Text("Bluetooth link lost — sensor monitoring paused. Reconnecting…")
                .font(.bettleStyle(.footnote, weight: .bold))
                .foregroundStyle(BettleColor.warnBadgeInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(BettleColor.warnBadgeBg)
        )
    }

    private var lowWaterCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(BettleColor.warnBadgeInk)
            Text("Heating unusually fast — check water level (min 333 ml).")
                .font(.bettleStyle(.footnote, weight: .bold))
                .foregroundStyle(BettleColor.warnBadgeInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(BettleColor.warnBadgeBg)
        )
    }

    private func toastBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(BettleColor.emberAccent)
            Text(text)
                .font(.bettleStyle(.footnote, weight: .bold))
                .foregroundStyle(BettleColor.ink)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(BettleColor.card)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(BettleColor.hairline, lineWidth: 1))
        )
    }

    private func announceSafetyToVoiceOver() {
        let message: String?
        if let fault = st.latchedFault {
            message = "\(fault.kind.headline). \(fault.confirmationDetail)"
        } else if st.stopConfirmation == .unconfirmedCheckKettle {
            message = "Stop unconfirmed over Bluetooth. Check the physical kettle."
        } else if st.phase == .cycling {
            message = "Thermistor jump detected. Cycling kettle power."
        } else if st.isLowWaterCaution {
            message = "Heating unusually fast. Check water level."
        } else {
            message = nil
        }
        if let message {
            UIAccessibility.post(notification: .announcement, argument: message)
        }
    }

    // MARK: - Tray Routing

    @ViewBuilder
    private func trayContent(for route: TrayRoute) -> some View {
        switch route {
        case .keypad:
            TempKeypadTray(
                router: tray,
                unit: st.unit,
                onCommit: { newTemp in
                    ble.setTargetTemp(newTemp)
                    tray.dismiss(reduceMotion: reduceMotion)
                },
                onOpenGuide: {
                    tray.push(.brewGuide, reduceMotion: reduceMotion)
                }
            )

        case .brewGuide:
            BrewGuideTray(
                unit: st.unit,
                currentTemp: st.targetTemp,
                onPick: { picked in
                    ble.setTargetTemp(picked)
                    tray.dismiss(reduceMotion: reduceMotion)
                }
            )

        case .safety:
            SafetyTray(
                state: st,
                onLearnMore: { tray.push(.safetyLearn, reduceMotion: reduceMotion) },
                onRequestDisable: { tray.push(.safetyConfirmDisable, reduceMotion: reduceMotion) },
                onEnableGuard: {
                    BettleHaptics.success()
                    ble.setGuardEnabled(true)
                },
                onPrimaryFaultAction: {
                    ble.primaryAction()
                    if ble.state.latchedFault == nil && ble.state.stopConfirmation != .unconfirmedCheckKettle {
                        tray.dismiss(reduceMotion: reduceMotion)
                    }
                },
                onRequestManualPhysicalVerify: {
                    tray.push(.safetyConfirmPhysicalOff, reduceMotion: reduceMotion)
                }
            )

        case .safetyLearn:
            SafetyLearnTray {
                tray.pop(reduceMotion: reduceMotion)
            }

        case .safetyConfirmDisable:
            SafetyConfirmDisableTray(
                onCancel: { tray.pop(reduceMotion: reduceMotion) },
                onConfirmDisable: {
                    BettleHaptics.warning()
                    ble.setGuardEnabled(false)
                    tray.pop(reduceMotion: reduceMotion)
                }
            )

        case .safetyConfirmPhysicalOff:
            SafetyConfirmPhysicalOffTray(
                onCancel: { tray.pop(reduceMotion: reduceMotion) },
                onConfirmOff: {
                    ble.confirmPhysicallyVerifiedOff()
                    tray.dismiss(reduceMotion: reduceMotion)
                }
            )

        case .kettleDetails:
            KettleDetailsTray(
                ble: ble,
                onDismiss: { tray.dismiss(reduceMotion: reduceMotion) }
            )
        }
    }
}
