import UIKit

@MainActor
enum BettleHaptics {
    static func keyTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.72)
    }

    static func softTick() {
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func presetBounce() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.90)
    }

    static func trayOpen() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.85)
    }

    static func trayStep() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.65)
    }

    static func trayClose() {
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.45)
    }

    static func primaryAction() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 1.0)
    }

    static func errorShake() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
