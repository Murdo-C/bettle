import SwiftUI

@main
struct BettleApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var ble = BettleBLE.shared

    init() {
        BettleShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(ble: ble)
        }
        .onChange(of: scenePhase, initial: true) { _, newPhase in
            ble.setForeground(newPhase == .active)
        }
    }
}
