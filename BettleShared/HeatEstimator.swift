import Foundation

/// Physics-based OLS heating-rate estimator, Low-Water Caution, and Dry-Kettle Hard Shutoff
/// calibrated for a 1200 W Fellow Stagg EKG+ (manufacturer minimum fill: 333 ml).
///
/// Effective thermal transfer: ~1050 W, vessel thermal mass: ~180 J/°C, water: 4.184 J/(g·°C).
/// Verified live: ~700 ml -> +0.33 °C/s (theoretical: 0.338 °C/s).
/// Physical ceilings:
///   333 ml (Fellow MIN line) -> 0.67 °C/s
///   200 ml (below min)       -> 1.03 °C/s
///   150 ml (bare bottom)     -> 1.30 °C/s
///   0–130 ml (empty/dry)     -> 1.45–4.0+ °C/s
///
/// Robustness properties:
/// - Prunes stale samples BEFORE glitch filtering (no permanent lockup after negative spike).
/// - Uses Ordinary Least Squares (OLS) slope so ±1°C sawtooth dithering cannot evade dry-boil detection.
/// - Requires >= 3 distinct upward temperature steps across >= 3.0s so a single warm-refill jump (50,50,50,56)
///   cannot false-trigger dry boil.
public struct HeatEstimator: Sendable {
    public struct Sample: Equatable, Sendable {
        public let tempC: Double
        public let time: TimeInterval
        public init(tempC: Double, time: TimeInterval) {
            self.tempC = tempC
            self.time = time
        }
    }

    public struct Reading: Equatable, Sendable {
        public let isDryBoil: Bool
        public let isLowWaterWarning: Bool
        public let rateCPerSec: Double?
        public let estimatedFillMl: Int?
        public let estimatedETASeconds: Int?
    }

    public static let effectiveWatts: Double = 1050.0
    public static let vesselHeatCapacityJPerC: Double = 180.0
    public static let waterSpecificHeat: Double = 4.184
    public static let fellowMinFillMl: Int = 333

    // Two-tier dry-kettle hard shutoff (OLS slope + distinct positive-step check)
    public static let fastDryRateCPerSec: Double = 1.75       // >= +6°C, >= 3 distinct rising steps, >= 2.8s
    public static let fastDryMinDeltaC: Double = 6.0
    public static let sustainedDryRateCPerSec: Double = 1.45  // >= +8°C, >= 4 distinct rising steps, >= 4.5s
    public static let sustainedDryMinDeltaC: Double = 8.0

    // Early low-water warning (< ~175 ml, well below Fellow 333 ml min fill)
    public static let lowWaterRateCPerSec: Double = 1.15
    public static let startupIgnoreSeconds: TimeInterval = 1.5

    private var samples: [Sample] = []
    private var sessionStartTime: TimeInterval?
    private var sessionStartTempC: Double?
    private var activeClimbStartTime: TimeInterval?
    private var smoothedRateCPerSec: Double?
    private var lockedFillMl: Int?

    public init() {}

    public mutating func reset() {
        samples.removeAll(keepingCapacity: true)
        sessionStartTime = nil
        sessionStartTempC = nil
        activeClimbStartTime = nil
        smoothedRateCPerSec = nil
        lockedFillMl = nil
    }

    public mutating func record(temp: Int, target: Int, unit: TempUnit, now: TimeInterval) -> Reading {
        let minPlausible = unit == .celsius ? 5 : 40
        guard temp >= minPlausible else {
            return Reading(
                isDryBoil: false,
                isLowWaterWarning: false,
                rateCPerSec: smoothedRateCPerSec,
                estimatedFillMl: lockedFillMl,
                estimatedETASeconds: nil
            )
        }

        let tempC: Double = unit == .celsius ? Double(temp) : (Double(temp) - 32.0) * 5.0 / 9.0
        let targetC: Double = unit == .celsius ? Double(target) : (Double(target) - 32.0) * 5.0 / 9.0

        // ALWAYS prune stale samples first so an old high reading can never wedge the buffer!
        samples.removeAll { now - $0.time > 18.0 }

        if sessionStartTime == nil {
            sessionStartTime = now
            sessionStartTempC = tempC
        }

        // Reject only extreme single-sample downward thermistor glitches (>= 4°C plunge),
        // keeping ±1–2°C integer dithering and allowing recovery if a real cooldown persists.
        if let last = samples.last, tempC < last.tempC - 4.0 {
            if let tLast = samples.last?.time, (now - tLast) > 4.0 {
                // Sustained new baseline (e.g. cold refill) — rebase cleanly!
                samples.removeAll(keepingCapacity: true)
                sessionStartTime = now
                sessionStartTempC = tempC
                activeClimbStartTime = nil
                smoothedRateCPerSec = nil
                lockedFillMl = nil
            } else {
                return makeReading(isDry: false, isLowWater: false, currentC: tempC, targetC: targetC)
            }
        }

        if activeClimbStartTime == nil, let startT = sessionStartTempC, tempC >= startT + 1.0 {
            activeClimbStartTime = now
        }

        samples.append(Sample(tempC: tempC, time: now))

        var lowWaterAlert = false

        // 1. Two-Tier OLS Dry-Kettle & Low-Water Speed Limit Check
        if let t0 = sessionStartTime, (now - t0) >= Self.startupIgnoreSeconds, samples.count >= 4 {
            // Fast 2.8–6.5s window (>= 1.75 °C/s, >= +6°C, >= 3 distinct upward steps)
            let fastWindow = samples.filter { now - $0.time <= 6.5 }
            if let stats = windowStats(fastWindow),
               stats.dt >= 2.8,
               stats.netDelta >= Self.fastDryMinDeltaC,
               stats.positiveSteps >= 3,
               stats.olsRate >= Self.fastDryRateCPerSec {
                return Reading(isDryBoil: true, isLowWaterWarning: true, rateCPerSec: stats.olsRate, estimatedFillMl: 50, estimatedETASeconds: nil)
            }

            // Sustained 4.5–10s window (>= 1.45 °C/s hard shutoff; >= 1.15 °C/s low-water warning)
            let sustainedWindow = samples.filter { now - $0.time <= 10.0 }
            if let stats = windowStats(sustainedWindow), stats.dt >= 4.5 {
                if stats.netDelta >= Self.sustainedDryMinDeltaC &&
                   stats.positiveSteps >= 4 &&
                   stats.olsRate >= Self.sustainedDryRateCPerSec {
                    return Reading(isDryBoil: true, isLowWaterWarning: true, rateCPerSec: stats.olsRate, estimatedFillMl: 50, estimatedETASeconds: nil)
                }
                if stats.dt >= 5.0 &&
                   stats.netDelta >= 6.0 &&
                   stats.positiveSteps >= 4 &&
                   stats.olsRate >= Self.lowWaterRateCPerSec {
                    lowWaterAlert = true
                }
            }
        }

        // 2. Steady-State OLS Heating Slope & Water Fill Estimate
        let climbFloor = activeClimbStartTime ?? sessionStartTime ?? now
        let activeSamples = samples.filter { $0.time >= climbFloor && now - $0.time <= 14.0 }
        let totalClimb = tempC - (sessionStartTempC ?? tempC)
        let nearSetpoint = (targetC - tempC) <= 6.0

        if let stats = windowStats(activeSamples),
           stats.dt >= 6.0,
           stats.netDelta >= 2.5,
           totalClimb >= 3.0,
           !nearSetpoint {
            let rawRate = stats.olsRate
            if rawRate >= 0.16 && rawRate <= 1.40 {
                if let prev = smoothedRateCPerSec {
                    smoothedRateCPerSec = prev * 0.60 + rawRate * 0.40
                } else {
                    smoothedRateCPerSec = rawRate
                }
                if let r = smoothedRateCPerSec {
                    let rawMl = ((Self.effectiveWatts / r) - Self.vesselHeatCapacityJPerC) / Self.waterSpecificHeat
                    let clamped = max(150.0, min(900.0, rawMl))
                    lockedFillMl = Int((clamped / 50.0).rounded()) * 50
                }
            }
        }

        return makeReading(isDry: false, isLowWater: lowWaterAlert, currentC: tempC, targetC: targetC)
    }

    private struct WindowStats {
        let dt: TimeInterval
        let netDelta: Double
        let positiveSteps: Int
        let olsRate: Double
    }

    /// Computes OLS regression slope and distinct upward transitions from the first moving sample onward.
    private func windowStats(_ window: [Sample]) -> WindowStats? {
        guard window.count >= 2, let first = window.first, let last = window.last else { return nil }
        // Trim leading identical flat samples so (50, 50, 50, 56) measures only the real climb segment
        var startIdx = 0
        while startIdx + 1 < window.count && window[startIdx + 1].tempC == window[startIdx].tempC {
            startIdx += 1
        }
        let slice = Array(window[startIdx...])
        guard slice.count >= 2, let sFirst = slice.first, let sLast = slice.last else { return nil }

        let dt = sLast.time - sFirst.time
        guard dt > 0.25 else { return nil }

        var positiveSteps = 0
        for (a, b) in zip(slice, slice.dropFirst()) {
            if b.tempC > a.tempC { positiveSteps += 1 }
        }

        let n = Double(slice.count)
        let meanT = slice.reduce(0.0) { $0 + $1.time } / n
        let meanY = slice.reduce(0.0) { $0 + $1.tempC } / n
        var num = 0.0
        var den = 0.0
        for s in slice {
            let dx = s.time - meanT
            num += dx * (s.tempC - meanY)
            den += dx * dx
        }
        guard den > 1e-6 else { return nil }
        let ols = num / den
        let netDelta = sLast.tempC - sFirst.tempC
        _ = (first, last)
        return WindowStats(dt: dt, netDelta: netDelta, positiveSteps: positiveSteps, olsRate: ols)
    }

    private func makeReading(isDry: Bool, isLowWater: Bool, currentC: Double, targetC: Double) -> Reading {
        let remainingC = max(0.0, targetC - currentC)
        var etaSec: Int? = nil
        if let rate = smoothedRateCPerSec, rate > 0.1 {
            let taperPad = remainingC > 0 ? min(10.0, remainingC * 0.8) : 0.0
            etaSec = Int((remainingC / rate + taperPad).rounded())
        }
        return Reading(
            isDryBoil: isDry,
            isLowWaterWarning: isLowWater,
            rateCPerSec: smoothedRateCPerSec,
            estimatedFillMl: lockedFillMl,
            estimatedETASeconds: etaSec
        )
    }
}
