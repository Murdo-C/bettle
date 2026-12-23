import Foundation

/// Physically grounded anti-overboil guard for an aging Stagg EKG+ thermistor.
///
/// Safety invariants:
/// 1. Mandatory runaway protection: >= max(target+4°C, 99°C) for 2 consecutive readings ALWAYS
///    triggers hard shutoff, even when optional thermistor auto-cycle recovery is paused.
/// 2. Session cycle budget (max 2 auto-cycles) persists across multi-pour lifts, reseats, and
///    temporary BLE reconnects via `resumeWindow(...)`; only `beginFreshSession(...)` resets it.
/// 3. Optional auto-cycle only arms above 82°C (180°F) after the settle grace window.
public struct SensorGuard: Sendable {
    public struct Sample: Equatable, Sendable {
        public let temp: Int
        public let time: TimeInterval
        public init(temp: Int, time: TimeInterval) {
            self.temp = temp
            self.time = time
        }
    }

    public enum Decision: Equatable, Sendable {
        case ok
        case warnOnly(reason: String, deltaC: Int)
        case cycleKettle(reason: String, deltaC: Int, cycleNumber: Int)
        case hardShutoff(kind: FaultKind, reason: String, deltaC: Int, cyclesCompleted: Int)
    }

    public static let maxAutoCycles = 2
    public static let armingGraceSeconds: TimeInterval = 10.0
    public static let postCycleGraceSeconds: TimeInterval = 8.0
    public static let cycleOffDurationSeconds: TimeInterval = 1.5
    public static let hotArmingFloorC: Int = 82

    public private(set) var cyclesUsed: Int = 0
    public private(set) var armedAfter: TimeInterval = 0
    private var samples: [Sample] = []
    private var runawayStreak: Int = 0

    public init() {}

    public func isInGrace(now: TimeInterval) -> Bool {
        armedAfter > 0 && now < armedAfter
    }

    /// Call ONLY when a genuinely new boil session starts after a verified clean session end.
    public mutating func beginFreshSession(now: TimeInterval) {
        cyclesUsed = 0
        runawayStreak = 0
        samples.removeAll(keepingCapacity: true)
        armedAfter = now + Self.armingGraceSeconds
    }

    /// Call after an automatic cycle, pour lift/reseat, or BLE reconnect — preserves `cyclesUsed`!
    public mutating func resumeWindow(now: TimeInterval, graceSeconds: TimeInterval = postCycleGraceSeconds) {
        runawayStreak = 0
        samples.removeAll(keepingCapacity: true)
        armedAfter = now + graceSeconds
    }

    /// Back-compat alias preserving existing session cycle count.
    public mutating func resetWindow(now: TimeInterval, graceSeconds: TimeInterval = armingGraceSeconds) {
        resumeWindow(now: now, graceSeconds: graceSeconds)
    }

    /// Call ONLY when a pending debounced auto-cycle is cancelled before cutting power (e.g. lift-contact wobble).
    public mutating func cancelPendingCycle() {
        cyclesUsed = max(0, cyclesUsed - 1)
    }

    /// Call ONLY when the heating session has cleanly ended (verified off).
    public mutating func endSession() {
        samples.removeAll(keepingCapacity: true)
        cyclesUsed = 0
        runawayStreak = 0
        armedAfter = 0
    }

    public mutating func evaluate(
        temp: Int,
        target: Int,
        unit: TempUnit,
        now: TimeInterval,
        guardEnabled: Bool,
        allowAutoCycle: Bool = true
    ) -> Decision {
        let minPlausible = unit == .celsius ? 5 : 40
        guard temp >= minPlausible else { return .ok }

        samples.append(Sample(temp: temp, time: now))
        samples.removeAll { now - $0.time > 12.0 }

        let scale: Double = unit == .celsius ? 1.0 : 1.8
        let runawayMargin = Int((4.0 * scale).rounded())
        let boilCeiling = unit == .celsius ? 99 : 210
        let safeTargetCap = unit == .celsius ? 96 : 205

        // 1. MANDATORY Runaway Overboil Check (enforced even if auto-cycle is paused or in grace!)
        if target <= safeTargetCap && temp >= max(target + runawayMargin, boilCeiling) {
            runawayStreak += 1
            if runawayStreak >= 2 {
                let completed = cyclesUsed
                samples.removeAll(keepingCapacity: true)
                runawayStreak = 0
                return .hardShutoff(
                    kind: .runaway,
                    reason: "Temperature climbed past target (\(temp)\(unit.symbol))",
                    deltaC: temp - target,
                    cyclesCompleted: completed
                )
            }
            return .ok
        } else {
            runawayStreak = 0
        }

        // 2. Respect startup / post-pour / post-cycle settle grace for plunge detection
        guard now >= armedAfter else { return .ok }
        guard samples.count >= 2 else { return .ok }

        let hotFloor = unit == .celsius ? Self.hotArmingFloorC : 180
        let dropConfirmLimit = Int((6.0 * scale).rounded())
        let dropMinorConfirm = Int((3.0 * scale).rounded())
        let dropExtremeLimit = Int((8.0 * scale).rounded())
        let oscillationLimit = Int((7.0 * scale).rounded())

        let recent6s = samples.filter { now - $0.time <= 6.5 }
        guard let peak6s = recent6s.map(\.temp).max(), peak6s >= hotFloor else {
            return .ok
        }

        // 3. Confirmed Hot Plunge
        let dropFromPeak = temp - peak6s
        if dropFromPeak <= -dropExtremeLimit {
            return decideJump(
                reason: "Thermistor drop \(fmtDelta(dropFromPeak, unit))",
                deltaC: dropFromPeak,
                guardEnabled: guardEnabled,
                allowAutoCycle: allowAutoCycle,
                now: now
            )
        }
        if dropFromPeak <= -dropConfirmLimit {
            let prev = samples[samples.count - 2]
            if (prev.temp - peak6s) <= -dropMinorConfirm {
                return decideJump(
                    reason: "Thermistor drop \(fmtDelta(dropFromPeak, unit))",
                    deltaC: dropFromPeak,
                    guardEnabled: guardEnabled,
                    allowAutoCycle: allowAutoCycle,
                    now: now
                )
            }
        }

        // 4. Wild Hot Oscillation
        if samples.count >= 3,
           let minSample = samples.min(by: { $0.temp < $1.temp }),
           let minIdx = samples.firstIndex(of: minSample) {
            let beforeMin = samples[..<minIdx].map(\.temp).max()
            let afterMin = samples[(minIdx + 1)...].map(\.temp).max()
            if let b = beforeMin, let a = afterMin,
               b >= hotFloor,
               (b - minSample.temp) >= oscillationLimit,
               (a - minSample.temp) >= oscillationLimit {
                return decideJump(
                    reason: "Sensor oscillation (\(b)→\(minSample.temp)→\(a)\(unit.symbol))",
                    deltaC: minSample.temp - b,
                    guardEnabled: guardEnabled,
                    allowAutoCycle: allowAutoCycle,
                    now: now
                )
            }
        }

        return .ok
    }

    private mutating func decideJump(
        reason: String,
        deltaC: Int,
        guardEnabled: Bool,
        allowAutoCycle: Bool,
        now: TimeInterval
    ) -> Decision {
        guard guardEnabled else {
            return .warnOnly(reason: reason, deltaC: deltaC)
        }
        // If auto-cycle is inhibited (e.g., user already requested Stop) or budget exhausted -> hard shutoff ONLY!
        if !allowAutoCycle || cyclesUsed >= Self.maxAutoCycles {
            let completed = cyclesUsed
            samples.removeAll(keepingCapacity: true)
            runawayStreak = 0
            return .hardShutoff(kind: .repeatSensorJump, reason: reason, deltaC: deltaC, cyclesCompleted: completed)
        }
        cyclesUsed += 1
        resumeWindow(now: now, graceSeconds: Self.cycleOffDurationSeconds + Self.postCycleGraceSeconds)
        return .cycleKettle(reason: reason, deltaC: deltaC, cycleNumber: cyclesUsed)
    }

    private func fmtDelta(_ d: Int, _ unit: TempUnit) -> String {
        let sign = d < 0 ? "−" : "+"
        return "\(sign)\(abs(d))\(unit.symbol)"
    }
}
