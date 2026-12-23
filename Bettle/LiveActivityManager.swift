import Foundation
import ActivityKit
import OSLog

@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private let logger = Logger(subsystem: SharedStore.baseBundleID, category: "LiveActivity")
    private var lastUpdateAt: Date = .distantPast
    private var lastPushedState: KettleAttributes.ContentState?

    private init() {}

    func sync(with state: KettleState, force: Bool = false) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let contentState = state.toActivityState()
        let hasExisting = !Activity<KettleAttributes>.activities.isEmpty

        if state.phase == .off {
            guard hasExisting else { return }
            lastPushedState = nil
            Task {
                let finalContent = ActivityContent(state: contentState, staleDate: nil)
                for activity in Activity<KettleAttributes>.activities {
                    await activity.end(finalContent, dismissalPolicy: .immediate)
                }
            }
            return
        }

        if !hasExisting {
            guard state.phase == .connecting || state.phase.isActive || state.phase == .shutoff || state.phase == .dryBoil || state.phase == .lifted else {
                return
            }
            let attributes = KettleAttributes(deviceName: state.deviceName)
            let content = ActivityContent(state: contentState, staleDate: Date().addingTimeInterval(30))
            do {
                _ = try Activity<KettleAttributes>.request(attributes: attributes, content: content, pushType: nil)
                lastPushedState = contentState
                lastUpdateAt = Date()
                logger.info("Started Live Activity in phase \(state.phase.rawValue, privacy: .public)")
            } catch {
                logger.error("Live Activity request failed: \(error.localizedDescription, privacy: .public)")
            }
            return
        }

        if !force, contentState == lastPushedState, Date().timeIntervalSince(lastUpdateAt) < 15 {
            return
        }
        lastPushedState = contentState
        lastUpdateAt = Date()

        let stale = Date().addingTimeInterval(state.phase.isActive ? 20 : 120)
        Task {
            let content = ActivityContent(state: contentState, staleDate: stale)
            for activity in Activity<KettleAttributes>.activities {
                await activity.update(content)
            }
        }
    }

    func endAll() {
        guard !Activity<KettleAttributes>.activities.isEmpty else { return }
        lastPushedState = nil
        Task {
            for activity in Activity<KettleAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
