#if os(iOS)
import AppIntents
import Foundation

/// Runs inside the main iOS app process in the background (conforms to `LiveActivityIntent`)
/// and routes every action through `BettleBLE.shared` so safety interlocks & fault latches
/// are enforced identically across Widgets, Live Activity, Siri, and the main app.
public struct ToggleKettleIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Toggle Kettle"
    public static let description = IntentDescription("Turns your Stagg EKG+ kettle on or off, respecting safety locks.")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        _ = await BettleBLE.shared.performIntentPrimaryAction()
        #endif
        return .result()
    }
}

public struct BoilKettleIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Boil Kettle"
    public static let description = IntentDescription("Connects and heats your Stagg EKG+ kettle unless a safety fault is latched.")

    @Parameter(title: "Target Temperature")
    public var targetTemp: Int?

    public init() {
        self.targetTemp = nil
    }

    public init(targetTemp: Int?) {
        self.targetTemp = targetTemp
    }

    @MainActor
    public func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        _ = await BettleBLE.shared.boil(targetTemp: targetTemp)
        #endif
        return .result()
    }
}

public struct StopKettleIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Turn Off Kettle"
    public static let description = IntentDescription("Immediately turns off your Stagg EKG+ kettle.")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        _ = await BettleBLE.shared.turnOff()
        #endif
        return .result()
    }
}

public struct BettleShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: BoilKettleIntent(),
            phrases: [
                "Boil with \(.applicationName)",
                "Start \(.applicationName)",
                "Heat kettle with \(.applicationName)"
            ],
            shortTitle: "Boil Kettle",
            systemImageName: "flame"
        )
        AppShortcut(
            intent: StopKettleIntent(),
            phrases: [
                "Turn off \(.applicationName)",
                "Stop \(.applicationName)"
            ],
            shortTitle: "Turn Off Kettle",
            systemImageName: "power"
        )
    }
}
#endif
