import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

public enum KettlePhase: String, Codable, Hashable, Sendable {
    case off
    case connecting
    case stopping
    case heating
    case holding
    case cycling
    case shutoff
    case dryBoil
    case lifted
    case offline

    public var shape: String {
        switch self {
        case .off: return "○"
        case .connecting, .stopping: return "◐"
        case .heating: return "●"
        case .holding: return "◆"
        case .cycling, .shutoff, .dryBoil, .lifted: return "▲"
        case .offline: return "✕"
        }
    }

    public var label: String {
        switch self {
        case .off: return "Off"
        case .connecting: return "Linking"
        case .stopping: return "Stopping"
        case .heating: return "Heating"
        case .holding: return "Holding"
        case .cycling: return "Cycling"
        case .shutoff: return "Stopped"
        case .dryBoil: return "Dry Boil"
        case .lifted: return "Off Base"
        case .offline: return "Offline"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .off: return "circle"
        case .connecting: return "antenna.radiowaves.left.and.right"
        case .stopping: return "stop.circle.fill"
        case .heating: return "flame.fill"
        case .holding: return "checkmark.seal.fill"
        case .cycling: return "arrow.triangle.2.circlepath"
        case .shutoff: return "exclamationmark.shield.fill"
        case .dryBoil: return "exclamationmark.triangle.fill"
        case .lifted: return "arrow.up.circle.fill"
        case .offline: return "wifi.slash"
        }
    }

    public var isActive: Bool {
        switch self {
        case .heating, .holding, .cycling: return true
        default: return false
        }
    }

    public var isFault: Bool {
        self == .shutoff || self == .dryBoil
    }
}

public enum StopConfirmation: String, Codable, Hashable, Sendable {
    case none
    case stopping
    case confirmedOff
    case unconfirmedCheckKettle

    public var shortLabel: String? {
        switch self {
        case .none: return nil
        case .stopping: return "Stopping…"
        case .confirmedOff: return "Off confirmed"
        case .unconfirmedCheckKettle: return "Stop unconfirmed — check kettle"
        }
    }
}

public enum FaultKind: String, Codable, Hashable, Sendable {
    case dryBoil
    case repeatSensorJump
    case runaway

    public var headline: String {
        switch self {
        case .dryBoil: return "Kettle nearly empty — shutoff sent"
        case .repeatSensorJump: return "Stopped after repeat sensor jump"
        case .runaway: return "Stopped — temperature ran past target"
        }
    }
}

public struct LatchedFault: Codable, Equatable, Sendable {
    public var kind: FaultKind
    public var reason: String
    public var delta: Int?
    public var cyclesCompleted: Int
    public var stopConfirmation: StopConfirmation
    public var triggeredAt: Date

    public init(
        kind: FaultKind,
        reason: String,
        delta: Int?,
        cyclesCompleted: Int,
        stopConfirmation: StopConfirmation = .stopping,
        triggeredAt: Date = Date()
    ) {
        self.kind = kind
        self.reason = reason
        self.delta = delta
        self.cyclesCompleted = cyclesCompleted
        self.stopConfirmation = stopConfirmation
        self.triggeredAt = triggeredAt
    }

    public var isResolvedOff: Bool {
        stopConfirmation == .confirmedOff
    }

    public var confirmationDetail: String {
        switch stopConfirmation {
        case .confirmedOff: return "Heater off confirmed by kettle."
        case .stopping: return "Waiting for kettle to confirm power off…"
        case .unconfirmedCheckKettle: return "Stop unconfirmed over Bluetooth — check the physical kettle."
        case .none: return reason
        }
    }
}

public enum GuardArmingState: String, Codable, Equatable, Sendable {
    case disabled
    case standby
    case warmingGrace
    case armed
    case cycling
    case faulted

    public var badgeLabel: String {
        switch self {
        case .disabled: return "Guard Paused"
        case .standby: return "Guard Ready"
        case .warmingGrace: return "Guard Settling"
        case .armed: return "Guard Armed"
        case .cycling: return "Cycling"
        case .faulted: return "Safety Stop"
        }
    }

    public var detailLabel: String {
        switch self {
        case .disabled: return "Auto-cycle paused (runaway & dry stop active)"
        case .standby: return "Standby · Arms on boil"
        case .warmingGrace: return "10 s startup settle window"
        case .armed: return "Armed · Watching hot plunges"
        case .cycling: return "Cycling power (1.5 s off)"
        case .faulted: return "Shutoff latched — confirm off to clear"
        }
    }
}

public enum TempUnit: Int, Codable, Hashable, Sendable {
    case celsius = 0
    case fahrenheit = 1

    public var symbol: String { self == .celsius ? "°C" : "°F" }
    public var shortSymbol: String { "°" }
    public var minTarget: Int { self == .celsius ? 40 : 104 }
    public var maxTarget: Int { self == .celsius ? 100 : 212 }
    public var defaultTarget: Int { self == .celsius ? 94 : 201 }
    public var presets: [Int] { self == .celsius ? [80, 85, 94, 100] : [176, 185, 201, 212] }

    public static func convert(_ value: Int, from: TempUnit, to: TempUnit) -> Int {
        guard from != to else { return value }
        let raw: Double = (from == .celsius)
            ? (Double(value) * 9.0 / 5.0 + 32.0)
            : ((Double(value) - 32.0) * 5.0 / 9.0)
        let rounded = Int(raw.rounded())
        return max(to.minTarget, min(to.maxTarget, rounded))
    }
}

public struct TempPoint: Codable, Equatable, Sendable {
    public let temp: Int
    public let time: TimeInterval

    public init(temp: Int, time: TimeInterval) {
        self.temp = temp
        self.time = time
    }
}

public struct BrewPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let tempC: Int
    public let tempF: Int
    public let icon: String
    public let note: String

    public func temp(for unit: TempUnit) -> Int {
        unit == .celsius ? tempC : tempF
    }

    public static let all: [BrewPreset] = [
        BrewPreset(id: "matcha", name: "Matcha", tempC: 80, tempF: 176, icon: "leaf.fill", note: "Sweet green tea"),
        BrewPreset(id: "oolong", name: "Oolong", tempC: 85, tempF: 185, icon: "wind", note: "Floral clarity"),
        BrewPreset(id: "pourover", name: "Pour-Over", tempC: 94, tempF: 201, icon: "drop.fill", note: "Daily V60"),
        BrewPreset(id: "boil", name: "Boil", tempC: 100, tempF: 212, icon: "flame.fill", note: "Full rolling")
    ]
}

public struct KettleState: Codable, Equatable, Sendable {
    public var version: Int = 3
    public var phase: KettlePhase = .off
    /// Live measured water temperature; `nil` when off, disconnected/stale, or fault-stopped.
    public var currentTemp: Int? = nil
    public var targetTemp: Int = 94
    public var unit: TempUnit = .celsius
    public var holdSwitchOn: Bool = true
    public var holdSecondsRemaining: Int = 0
    public var onBase: Bool = true
    public var wasActiveBeforeLift: Bool = false
    public var deviceName: String = "Stagg EKG+"
    public var cachedPeripheralID: String? = nil
    public var lastRSSI: Int? = nil
    public var lastBootMs: Int? = nil
    public var guardEnabled: Bool = true
    public var guardArming: GuardArmingState = .standby
    public var cyclesUsedThisSession: Int = 0
    public var lastJumpDelta: Int? = nil
    public var lastGuardMessage: String? = nil
    public var latchedFault: LatchedFault? = nil
    public var stopConfirmation: StopConfirmation = .none
    public var monitoringLost: Bool = false
    public var estimatedFillMl: Int? = nil
    public var lastMeasuredFillMl: Int? = nil
    public var isLowWaterCaution: Bool = false
    public var heatingRateCPerSec: Double? = nil
    public var estimatedETASeconds: Int? = nil
    public var lastUpdated: Date = Date()

    public static let defaultState = KettleState()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 3
        phase = try c.decodeIfPresent(KettlePhase.self, forKey: .phase) ?? .off
        currentTemp = try c.decodeIfPresent(Int.self, forKey: .currentTemp)
        targetTemp = try c.decodeIfPresent(Int.self, forKey: .targetTemp) ?? 94
        unit = try c.decodeIfPresent(TempUnit.self, forKey: .unit) ?? .celsius
        holdSwitchOn = try c.decodeIfPresent(Bool.self, forKey: .holdSwitchOn) ?? true
        holdSecondsRemaining = try c.decodeIfPresent(Int.self, forKey: .holdSecondsRemaining) ?? 0
        onBase = try c.decodeIfPresent(Bool.self, forKey: .onBase) ?? true
        wasActiveBeforeLift = try c.decodeIfPresent(Bool.self, forKey: .wasActiveBeforeLift) ?? false
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? "Stagg EKG+"
        cachedPeripheralID = try c.decodeIfPresent(String.self, forKey: .cachedPeripheralID)
        lastRSSI = try c.decodeIfPresent(Int.self, forKey: .lastRSSI)
        lastBootMs = try c.decodeIfPresent(Int.self, forKey: .lastBootMs)
        guardEnabled = try c.decodeIfPresent(Bool.self, forKey: .guardEnabled) ?? true
        guardArming = try c.decodeIfPresent(GuardArmingState.self, forKey: .guardArming) ?? (guardEnabled ? .standby : .disabled)
        cyclesUsedThisSession = try c.decodeIfPresent(Int.self, forKey: .cyclesUsedThisSession) ?? 0
        lastJumpDelta = try c.decodeIfPresent(Int.self, forKey: .lastJumpDelta)
        lastGuardMessage = try c.decodeIfPresent(String.self, forKey: .lastGuardMessage)
        latchedFault = try c.decodeIfPresent(LatchedFault.self, forKey: .latchedFault)
        stopConfirmation = try c.decodeIfPresent(StopConfirmation.self, forKey: .stopConfirmation) ?? .none
        monitoringLost = try c.decodeIfPresent(Bool.self, forKey: .monitoringLost) ?? false
        estimatedFillMl = try c.decodeIfPresent(Int.self, forKey: .estimatedFillMl)
        lastMeasuredFillMl = try c.decodeIfPresent(Int.self, forKey: .lastMeasuredFillMl)
        isLowWaterCaution = try c.decodeIfPresent(Bool.self, forKey: .isLowWaterCaution) ?? false
        heatingRateCPerSec = try c.decodeIfPresent(Double.self, forKey: .heatingRateCPerSec)
        estimatedETASeconds = try c.decodeIfPresent(Int.self, forKey: .estimatedETASeconds)
        lastUpdated = try c.decodeIfPresent(Date.self, forKey: .lastUpdated) ?? Date()
    }

    public var hasUnresolvedStop: Bool {
        stopConfirmation == .stopping || stopConfirmation == .unconfirmedCheckKettle
    }

    public var hasBlockingSafetyInterlock: Bool {
        latchedFault != nil || stopConfirmation == .unconfirmedCheckKettle
    }

    public var formattedHold: String {
        let s = max(0, holdSecondsRemaining)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    public var computedETASeconds: Int? {
        if let learned = estimatedETASeconds { return max(0, learned) }
        guard let cur = currentTemp else { return nil }
        let diff = max(0, targetTemp - cur)
        if diff == 0 { return 0 }
        let nominalRate: Double = unit == .celsius ? 0.50 : 0.90
        return Int((Double(diff) / nominalRate).rounded())
    }

    public var estimatedETA: String {
        guard let sec = computedETASeconds else { return "Measuring…" }
        if sec == 0 { return "At temp" }
        let m = sec / 60
        let r = sec % 60
        if estimatedETASeconds != nil {
            return String(format: "%d:%02d", m, r)
        }
        return m > 0 ? String(format: "~%dm %02ds", m, r) : "~\(r)s"
    }

    public var readyInETA: String {
        guard let sec = computedETASeconds else { return "Measuring…" }
        if sec == 0 { return "At temp" }
        let m = sec / 60
        let r = sec % 60
        if estimatedETASeconds != nil {
            return String(format: "Ready in %d:%02d", m, r)
        }
        return m > 0 ? String(format: "Ready ~%dm %02ds", m, r) : "Ready ~\(r)s"
    }

    public var progressFraction: Double {
        switch phase {
        case .holding: return 1.0
        case .heating, .cycling:
            guard let cur = currentTemp else { return 0.05 }
            let base = unit == .celsius ? 20.0 : 68.0
            let span = max(1.0, Double(targetTemp) - base)
            return min(1.0, max(0.05, (Double(cur) - base) / span))
        default:
            return 0.0
        }
    }

    public var stabilityContext: String {
        if let fault = latchedFault {
            return fault.stopConfirmation.shortLabel ?? fault.kind.headline
        }
        if stopConfirmation == .stopping || stopConfirmation == .unconfirmedCheckKettle {
            return stopConfirmation.shortLabel ?? "Stopping…"
        }
        if monitoringLost {
            return "Bluetooth lost — monitoring paused"
        }
        switch phase {
        case .cycling:
            if let d = lastJumpDelta {
                let sign = d < 0 ? "−" : "+"
                return "Jump \(sign)\(abs(d))° · Cycle \(cyclesUsedThisSession)/\(SensorGuard.maxAutoCycles)"
            }
            return "Cycling \(cyclesUsedThisSession)/\(SensorGuard.maxAutoCycles)"
        case .heating:
            if cyclesUsedThisSession > 0 {
                return "Cycled \(cyclesUsedThisSession)× · Steady"
            }
            if guardArming == .warmingGrace {
                return "Guard settling"
            }
            return guardEnabled ? "Guard armed · Steady" : "Auto-cycle paused"
        case .holding:
            return cyclesUsedThisSession > 0 ? "Cycled \(cyclesUsedThisSession)× · Steady" : "Steady"
        case .lifted:
            return wasActiveBeforeLift ? "Paused for pour" : "Kettle lifted off base"
        case .offline:
            return "\(deviceName) out of range"
        case .connecting:
            return "Connecting to \(deviceName)…"
        case .stopping:
            return "Waiting for kettle off confirmation…"
        case .off:
            if stopConfirmation == .confirmedOff {
                return "Off confirmed"
            }
            return onBase ? "Seated on base" : "Lifted off base"
        case .shutoff, .dryBoil:
            return lastGuardMessage ?? "Safety shutoff"
        }
    }

    public var shortActionVerb: String {
        if let fault = latchedFault {
            return fault.isResolvedOff ? "Reset" : "Stop"
        }
        if stopConfirmation == .unconfirmedCheckKettle { return "Stop" }
        switch phase {
        case .connecting, .stopping: return "…"
        case .heating, .holding, .cycling: return "Off"
        case .lifted: return "Lifted"
        case .offline: return "Retry"
        case .dryBoil, .shutoff: return "Reset"
        case .off: return "Boil"
        }
    }

    public var formattedRSSI: String? {
        guard let rssi = lastRSSI else { return nil }
        return rssi < 0 ? "−\(abs(rssi)) dBm" : "\(rssi) dBm"
    }

    public var formattedBootLatency: String? {
        guard let ms = lastBootMs else { return nil }
        if ms < 20 { return "< 20 ms" }
        return String(format: "%.2f s", Double(ms) / 1000.0)
    }

    public var matchedPreset: BrewPreset? {
        BrewPreset.all.first { $0.temp(for: unit) == targetTemp }
    }

    #if canImport(ActivityKit) && os(iOS)
    public func toActivityState() -> KettleAttributes.ContentState {
        KettleAttributes.ContentState(
            phase: phase,
            currentTemp: currentTemp,
            targetTemp: targetTemp,
            unit: unit,
            holdSecondsRemaining: holdSecondsRemaining,
            holdSwitchOn: holdSwitchOn,
            onBase: onBase,
            cyclesUsed: cyclesUsedThisSession,
            lastJumpDelta: lastJumpDelta,
            estimatedFillMl: estimatedFillMl,
            estimatedETASeconds: estimatedETASeconds
        )
    }
    #endif
}

#if canImport(ActivityKit) && os(iOS)
public struct KettleAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public var phase: KettlePhase
        public var currentTemp: Int?
        public var targetTemp: Int
        public var unit: TempUnit
        public var holdSecondsRemaining: Int
        public var holdSwitchOn: Bool
        public var onBase: Bool
        public var cyclesUsed: Int
        public var lastJumpDelta: Int?
        public var estimatedFillMl: Int?
        public var estimatedETASeconds: Int?

        public init(
            phase: KettlePhase,
            currentTemp: Int?,
            targetTemp: Int,
            unit: TempUnit = .celsius,
            holdSecondsRemaining: Int,
            holdSwitchOn: Bool,
            onBase: Bool,
            cyclesUsed: Int,
            lastJumpDelta: Int?,
            estimatedFillMl: Int? = nil,
            estimatedETASeconds: Int? = nil
        ) {
            self.phase = phase
            self.currentTemp = currentTemp
            self.targetTemp = targetTemp
            self.unit = unit
            self.holdSecondsRemaining = holdSecondsRemaining
            self.holdSwitchOn = holdSwitchOn
            self.onBase = onBase
            self.cyclesUsed = cyclesUsed
            self.lastJumpDelta = lastJumpDelta
            self.estimatedFillMl = estimatedFillMl
            self.estimatedETASeconds = estimatedETASeconds
        }

        public var formattedHold: String {
            let s = max(0, holdSecondsRemaining)
            return String(format: "%02d:%02d", s / 60, s % 60)
        }

        public var estimatedETA: String {
            if let learned = estimatedETASeconds {
                if learned <= 0 { return "At temp" }
                return String(format: "%d:%02d", learned / 60, learned % 60)
            }
            guard let cur = currentTemp else { return "\(targetTemp)\(unit.symbol)" }
            let diff = max(0, targetTemp - cur)
            if diff == 0 { return "At temp" }
            let rate: Double = unit == .celsius ? 0.50 : 0.90
            let sec = Int((Double(diff) / rate).rounded())
            let m = sec / 60
            let r = sec % 60
            return m > 0 ? String(format: "~%dm %02ds", m, r) : "~\(r)s"
        }

        public var progressFraction: Double {
            switch phase {
            case .holding: return 1.0
            case .heating, .cycling:
                guard let cur = currentTemp else { return 0.05 }
                let base = unit == .celsius ? 20.0 : 68.0
                let span = max(1.0, Double(targetTemp) - base)
                return min(1.0, max(0.05, (Double(cur) - base) / span))
            default: return 0.0
            }
        }
    }

    public var deviceName: String

    public init(deviceName: String) {
        self.deviceName = deviceName
    }
}
#endif

/// Atomic Codable persistence shared across App, Widgets, Live Activity, and Watch via App Group.
public enum SharedStore {
    public static let baseBundleID: String = {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "BettleAppGroup") as? String,
           configured.hasPrefix("group."),
           !configured.contains("$(") {
            return String(configured.dropFirst("group.".count))
        }
        let bid = Bundle.main.bundleIdentifier ?? "com.example.bettle"
        return bid
            .replacingOccurrences(of: ".watchkitapp.widgets", with: "")
            .replacingOccurrences(of: ".watchkitapp", with: "")
            .replacingOccurrences(of: ".widgets", with: "")
            .replacingOccurrences(of: ".uitests", with: "")
            .replacingOccurrences(of: ".tests", with: "")
    }()

    public static let appGroupID: String = "group.\(baseBundleID)"
    public static let widgetKind: String = "\(baseBundleID).widget"
    public static let watchComplicationKind: String = "\(baseBundleID).watch.complication"
    private static let fileName = "kettle_state.json"
    private static let backupFileName = "kettle_state.backup.json"
    private static let defaultsKey = "bettle.kettleState.v3"
    private static let legacyDefaultsKey = "bettle.kettleState.v2"

    public static func containerDirectory(fileManager: FileManager = .default) -> URL {
        if let groupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return groupURL
        }
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let dir = appSupport.appendingPathComponent("Bettle", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func load(from directory: URL? = nil, fileManager: FileManager = .default) -> KettleState {
        let dir = directory ?? containerDirectory(fileManager: fileManager)
        let primary = dir.appendingPathComponent(fileName)
        let backup = dir.appendingPathComponent(backupFileName)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let data = try? Data(contentsOf: primary) {
            if var decoded = try? decoder.decode(KettleState.self, from: data) {
                migrateEnrolledIDIfNeeded(&decoded, directory: directory, decoder: decoder)
                return sanitizedOnLaunch(decoded)
            }
            let quarantined = dir.appendingPathComponent("kettle_state.corrupt.\(Int(Date().timeIntervalSince1970)).json")
            try? fileManager.moveItem(at: primary, to: quarantined)
        }

        if let data = try? Data(contentsOf: backup),
           var decoded = try? decoder.decode(KettleState.self, from: data) {
            migrateEnrolledIDIfNeeded(&decoded, directory: directory, decoder: decoder)
            return sanitizedOnLaunch(decoded)
        }

        if directory == nil, let defaults = UserDefaults(suiteName: appGroupID) {
            if let data = defaults.data(forKey: defaultsKey),
               var decoded = try? decoder.decode(KettleState.self, from: data) {
                migrateEnrolledIDIfNeeded(&decoded, directory: directory, decoder: decoder)
                return sanitizedOnLaunch(decoded)
            }
            if let legacy = defaults.data(forKey: legacyDefaultsKey),
               let decoded = try? decoder.decode(KettleState.self, from: legacy) {
                return sanitizedOnLaunch(decoded)
            }
        }

        return KettleState.defaultState
    }

    private static func migrateEnrolledIDIfNeeded(_ state: inout KettleState, directory: URL?, decoder: JSONDecoder) {
        guard directory == nil, state.cachedPeripheralID == nil,
              let defaults = UserDefaults(suiteName: appGroupID),
              let legacyData = defaults.data(forKey: legacyDefaultsKey),
              let legacy = try? decoder.decode(KettleState.self, from: legacyData),
              let legacyID = legacy.cachedPeripheralID, !legacyID.isEmpty else { return }
        state.cachedPeripheralID = legacyID
        if !legacy.deviceName.isEmpty {
            state.deviceName = legacy.deviceName
        }
    }

    public static func save(_ state: KettleState, to directory: URL? = nil, fileManager: FileManager = .default) {
        let dir = directory ?? containerDirectory(fileManager: fileManager)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let primary = dir.appendingPathComponent(fileName)
        let backup = dir.appendingPathComponent(backupFileName)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(state) else { return }

        if fileManager.fileExists(atPath: primary.path) {
            try? fileManager.removeItem(at: backup)
            try? fileManager.copyItem(at: primary, to: backup)
        }
        try? data.write(to: primary, options: .atomic)

        if directory == nil, let defaults = UserDefaults(suiteName: appGroupID) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    /// Safe cold-launch sanitization:
    /// - Preserves latched faults; escalates interrupted `.stopping` fault confirmation to `.unconfirmedCheckKettle`.
    /// - Escalates interrupted ordinary `.stopping` to `.unconfirmedCheckKettle` (never silently clears to `.off`).
    /// - Marks interrupted active sessions (`heating`/`holding`/`cycling`) as `monitoringLost` with `currentTemp = nil`
    ///   until live BLE reconnects and reports true hardware state.
    public static func sanitizedOnLaunch(_ state: KettleState) -> KettleState {
        var copy = state
        if var fault = copy.latchedFault {
            if fault.stopConfirmation == .stopping {
                fault.stopConfirmation = .unconfirmedCheckKettle
            }
            copy.latchedFault = fault
            copy.stopConfirmation = fault.stopConfirmation
            copy.phase = fault.kind == .dryBoil ? .dryBoil : .shutoff
            copy.currentTemp = nil
            copy.guardArming = .faulted
            return copy
        }

        if copy.phase == .stopping || copy.stopConfirmation == .stopping || copy.stopConfirmation == .unconfirmedCheckKettle {
            copy.phase = .stopping
            copy.currentTemp = nil
            copy.stopConfirmation = .unconfirmedCheckKettle
            copy.monitoringLost = true
            copy.guardArming = copy.guardEnabled ? .standby : .disabled
            return copy
        }

        if copy.phase.isActive {
            copy.currentTemp = nil
            copy.heatingRateCPerSec = nil
            copy.monitoringLost = true
            return copy
        }

        if copy.phase == .connecting || copy.phase == .offline {
            copy.phase = .off
            copy.currentTemp = nil
            copy.stopConfirmation = .none
            copy.monitoringLost = false
            copy.guardArming = copy.guardEnabled ? .standby : .disabled
        }
        return copy
    }
}
