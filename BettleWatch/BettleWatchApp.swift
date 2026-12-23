import SwiftUI
import WidgetKit

@main
struct BettleWatchApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var ble = WatchBettleBLE.shared

    var body: some Scene {
        WindowGroup {
            WatchContentView(ble: ble)
        }
        .onChange(of: scenePhase, initial: true) { _, newPhase in
            ble.setActive(newPhase == .active)
            if newPhase == .active {
                WidgetCenter.shared.invalidateRelevance(ofKind: SharedStore.watchComplicationKind)
            }
        }
    }
}
