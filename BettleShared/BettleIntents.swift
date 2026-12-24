#if os(iOS)
import AppIntents
import Foundation

/// Runs inside the main iOS app process in the background (conforms to `LiveActivityIntent`)
/// and routes widget / Live Activity taps through `BettleBLE.shared` so safety interlocks
/// and wire confirmation apply identically across every surface.
public struct ToggleKettleIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Toggle Kettle"
    public static let description = IntentDescription("Turns your Stagg EKG+ kettle on or off, respecting safety locks.")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        #if !WIDGET_EXTENSION
        let outcome = await BettleBLE.shared.performIntentPrimaryAction()
        return .result(dialog: IntentDialog(stringLiteral: outcome.dialogText))
        #else
        return .result(dialog: "")
        #endif
    }
}

#if !WIDGET_EXTENSION
/// Siri, Spotlight, and Shortcuts intents live strictly in the host app target (never duplicated
/// into the Widget extension where CoreBluetooth cannot run). Conforming to `LiveActivityIntent`
/// keeps background execution inside `Bettle.app` and permits starting a Live Activity from Siri.
public struct BoilKettleIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Boil Kettle"
    public static let description = IntentDescription("Connects over Bluetooth and heats your Stagg EKG+ kettle unless a safety fault is active.")

    @Parameter(title: "Target Temperature")
    public var targetTemp: Int?

    public init() {
        self.targetTemp = nil
    }

    public init(targetTemp: Int?) {
        self.targetTemp = targetTemp
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await BettleBLE.shared.boilForIntent(targetTemp: targetTemp)
        return .result(dialog: IntentDialog(stringLiteral: outcome.dialogText))
    }
}

public struct StopKettleIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Turn Off Kettle"
    public static let description = IntentDescription("Connects over Bluetooth and turns off your Stagg EKG+ kettle.")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await BettleBLE.shared.turnOffForIntent()
        return .result(dialog: IntentDialog(stringLiteral: outcome.dialogText))
    }
}

public struct BettleShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: BoilKettleIntent(),
            phrases: [
                "Boil \(.applicationName)",
                "Boil with \(.applicationName)",
                "Boil kettle with \(.applicationName)",
                "Start \(.applicationName)",
                "Heat water with \(.applicationName)"
            ],
            shortTitle: "Boil Kettle",
            systemImageName: "flame.fill"
        )
        AppShortcut(
            intent: StopKettleIntent(),
            phrases: [
                "Turn off \(.applicationName)",
                "Stop \(.applicationName)",
                "Turn off kettle with \(.applicationName)"
            ],
            shortTitle: "Turn Off Kettle",
            systemImageName: "power"
        )
    }
}
#endif
#endif
