import Foundation
import UserNotifications
import OSLog

@MainActor
final class NotificationManager {
    static let shared = NotificationManager()
    private let logger = Logger(subsystem: SharedStore.baseBundleID, category: "Notify")
    private var requested = false

    private init() {}

    func requestPermissionIfNeeded() {
        guard !requested else { return }
        requested = true
        Task {
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                logger.info("Notification permission granted=\(granted)")
            } catch {
                logger.error("Notification auth error: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func notifyReady(targetTemp: Int, unit: TempUnit, holdOn: Bool) {
        let content = UNMutableNotificationContent()
        content.title = "Kettle ready · \(targetTemp)\(unit.symbol)"
        content.body = holdOn ? "Holding at \(targetTemp)\(unit.symbol) for 60 minutes." : "Reached \(targetTemp)\(unit.symbol)."
        content.sound = .default
        content.interruptionLevel = .timeSensitive

        let req = UNNotificationRequest(
            identifier: "bettle.ready.\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }

    /// Truthful fault notifications sourced directly from `FaultKind` (never assumes 2 auto-cycles on runaway!).
    func notifyFault(kind: FaultKind, reason: String, cyclesCompleted: Int) {
        let content = UNMutableNotificationContent()
        switch kind {
        case .dryBoil:
            content.title = "Bettle stopped a dry boil"
            content.body = "\(reason). Heater off sent immediately — check the kettle."
        case .runaway:
            content.title = "Bettle stopped runaway heat"
            content.body = "\(reason). Heater off sent immediately to prevent overboil."
        case .repeatSensorJump:
            content.title = "Bettle stopped your kettle"
            content.body = cyclesCompleted > 0
                ? "\(reason). Turned off after \(cyclesCompleted) auto-cycle\(cyclesCompleted == 1 ? "" : "s") to prevent overboil."
                : "\(reason). Turned off to prevent overboil."
        }
        content.sound = .default
        content.interruptionLevel = .timeSensitive

        let req = UNNotificationRequest(
            identifier: "bettle.fault.\(kind.rawValue).\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }
}
