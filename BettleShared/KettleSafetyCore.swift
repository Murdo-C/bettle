import Foundation

/// Pure-Swift, deterministic safety & hardware state machine shared across iPhone App,
/// App Intents, Widgets, Apple Watch, and automated adversarial tests.
///
/// Enforces eight core safety invariants by construction:
/// 1. Stop dominance (`stopInhibitionActive` blocks ALL future ON paths until a deliberate, eligible user boil)
/// 2. Physical authority (physical OFF after observed ON & lift immediately invalidate retries; every ON checks base)
/// 3. Truthful wire confirmation (rejects pre-write OFF, tracks `powerMayHaveReachedHardware`, revokes on contradictory ON)
/// 4. Persistent fault interlock (acknowledging cannot clear unresolved/ON faults; survives relaunch)
/// 5. Multi-pour session integrity (3 anomalies across 3 pours still trigger hard shutoff; base independent of power)
/// 6. Safe reconnect (preserves Stop/fault watchdogs and obligations; marks monitoring lost during active boil)
/// 7. Canonical target versioning + C/F conversion (no stale target writes or unit clamping bugs)
/// 8. Strict enrolled peripheral identity & connection-generation callback filtering
public struct KettleSafetyCore: Sendable {
    public enum TimerKind: String, Hashable, Sendable {
        case postIdentifyAction
        case baseVerifyTimeout
        case boilRetry
        case stopRetry
        case stopReIdentify
        case stopConfirmWatchdog
        case guardCycleDebounce
        case guardCycleResume
        case connectTimeout
    }

    public enum HapticKind: Equatable, Sendable {
        case primary, softTick, success, warning, error
    }

    public enum Effect: Equatable, Sendable {
        case connect(timeoutSeconds: TimeInterval)
        case disconnectAndReconnect
        case writeIdentify(connectionGen: UInt64)
        case writePower(on: Bool, commandGen: UInt64, connectionGen: UInt64)
        case writeTarget(temp: Int, unit: TempUnit, targetVersion: UInt64, connectionGen: UInt64)
        case scheduleTimer(kind: TimerKind, delaySeconds: TimeInterval, generation: UInt64)
        case cancelTimer(TimerKind)
        case haptic(HapticKind)
        case notifyReady(targetTemp: Int, unit: TempUnit, holdOn: Bool)
        case clearReadyNotification
        case notifyFault(kind: FaultKind, reason: String, cyclesCompleted: Int)
        case safetyEventTriggered
        case showToast(String)
        case persist(forceWidget: Bool)
    }

    public enum PendingIntent: Equatable, Sendable {
        case none
        case boil(generation: UInt64)
        case stop(generation: UInt64)
    }

    public private(set) var state: KettleState
    public private(set) var tempHistory: [TempPoint] = []
    public private(set) var isConnected: Bool = false
    public private(set) var connectionGeneration: UInt64 = 0
    public private(set) var hasIdentifiedOnCurrentLink: Bool = false

    public private(set) var commandGeneration: UInt64 = 0
    public private(set) var targetVersion: UInt64 = 0
    public private(set) var requestedPower: Bool = false
    public private(set) var stopInhibitionActive: Bool = false
    public private(set) var powerMayHaveReachedHardware: Bool = false
    public private(set) var observedHardwarePower: Bool = false
    public private(set) var observedOnInCurrentCommand: Bool = false
    public private(set) var observedBaseOnCurrentLink: Bool = false
    public private(set) var targetPendingSync: Bool = false
    public private(set) var pendingIntent: PendingIntent = .none
    public private(set) var onWriteDispatchedGen: UInt64? = nil

    // Wire confirmation guards (Gate 3)
    private var offWriteDispatchedGen: UInt64? = nil
    private var offWriteDispatchedConnGen: UInt64? = nil
    private var stopRetriesRemaining: Int = 0
    private var lastBoilDispatchedAt: TimeInterval = 0
    private var readyNotifiedThisSession: Bool = false

    // Logical session tracking across pours & temporary reconnects (Gate 5)
    private var logicalSessionActive: Bool = false
    private var pendingGuardCycle: (reason: String, delta: Int, cycleNum: Int)? = nil
    private var sensorGuard = SensorGuard()
    private var heatEstimator = HeatEstimator()

    public init(initialState: KettleState = KettleState()) {
        self.state = initialState
        if initialState.latchedFault != nil || initialState.hasUnresolvedStop {
            self.stopInhibitionActive = true
            self.powerMayHaveReachedHardware = true
        }
    }

    // MARK: - Gate 8: Peripheral Identity Enrollment Check

    public func matchesEnrolledPeripheral(uuid: String, name: String?) -> Bool {
        if let enrolledUUID = state.cachedPeripheralID, !enrolledUUID.isEmpty {
            return uuid.caseInsensitiveCompare(enrolledUUID) == .orderedSame
        }
        guard let name, !name.isEmpty else { return false }
        let upper = name.uppercased()
        if !state.deviceName.isEmpty && upper == state.deviceName.uppercased() {
            return true
        }
        return upper.hasPrefix("FELLOW") || upper.hasPrefix("STAGG")
    }

    public mutating func forgetEnrolledKettle() -> [Effect] {
        guard !state.phase.isActive && !powerMayHaveReachedHardware && !state.hasBlockingSafetyInterlock else {
            return [.showToast("Turn off kettle before unpairing"), .haptic(.error)]
        }
        state.cachedPeripheralID = nil
        state.deviceName = "Stagg EKG+"
        return [.disconnectAndReconnect, .persist(forceWidget: false)]
    }

    /// Preview / Debug Lab eligibility (strictly requires known idle/off hardware — never unknown or active!).
    public var canEnterDebugPreview: Bool {
        !requestedPower &&
        !observedHardwarePower &&
        !powerMayHaveReachedHardware &&
        !state.phase.isActive &&
        state.phase != .connecting &&
        state.phase != .stopping &&
        !state.hasBlockingSafetyInterlock &&
        !state.monitoringLost
    }

    // MARK: - User & Intent Commands

    public mutating func requestPrimaryAction(now: TimeInterval) -> [Effect] {
        // 1. Faulted state: Acknowledge ONLY if confirmed off; otherwise Retry Stop!
        if state.latchedFault != nil {
            return requestAcknowledgeOrRetryFault(now: now)
        }
        // 2. Unresolved stop: Retry Stop!
        if state.stopConfirmation == .unconfirmedCheckKettle || state.phase == .stopping {
            return requestStop(now: now)
        }
        // 3. Lifted: NEVER fall through to boil!
        if state.phase == .lifted {
            return [.haptic(.warning), .showToast("Place kettle back on base")]
        }
        // 4. Active or connecting: authoritative Stop!
        if state.phase.isActive || state.phase == .connecting {
            return requestStop(now: now)
        }
        // 5. Otherwise: deliberate user Boil!
        return requestBoil(targetOverride: nil, now: now)
    }

    public mutating func requestBoil(targetOverride: Int? = nil, now: TimeInterval) -> [Effect] {
        // Gate 4 & Gate 3: Never allow Boil over an active fault or unresolved stop!
        if state.latchedFault != nil || state.hasUnresolvedStop {
            return [.haptic(.error), .showToast("Resolve safety stop before boiling")]
        }
        // Gate 2: Never start if kettle is known lifted!
        if !state.onBase {
            state.phase = .lifted
            return [.haptic(.warning), .showToast("Place kettle back on base"), .persist(forceWidget: true)]
        }

        var effects: [Effect] = [
            .cancelTimer(.postIdentifyAction),
            .cancelTimer(.baseVerifyTimeout),
            .cancelTimer(.boilRetry),
            .cancelTimer(.stopRetry),
            .cancelTimer(.stopReIdentify),
            .cancelTimer(.stopConfirmWatchdog),
            .cancelTimer(.guardCycleDebounce),
            .cancelTimer(.guardCycleResume)
        ]
        pendingGuardCycle = nil

        // Apply optional target override canonically (Gate 7)
        if let desired = targetOverride {
            let clamped = max(state.unit.minTarget, min(state.unit.maxTarget, desired))
            if clamped != state.targetTemp {
                state.targetTemp = clamped
                targetVersion &+= 1
                targetPendingSync = true
            }
        }

        commandGeneration &+= 1
        let gen = commandGeneration
        stopInhibitionActive = false
        requestedPower = true
        observedOnInCurrentCommand = false
        onWriteDispatchedGen = nil
        offWriteDispatchedGen = nil
        offWriteDispatchedConnGen = nil

        // Start a brand-new logical session only if previous session cleanly ended (Gate 5)
        if !logicalSessionActive {
            logicalSessionActive = true
            readyNotifiedThisSession = false
            sensorGuard.beginFreshSession(now: now)
            state.cyclesUsedThisSession = 0
            effects.append(.clearReadyNotification)
        } else {
            sensorGuard.resumeWindow(now: now, graceSeconds: SensorGuard.armingGraceSeconds)
        }

        state.stopConfirmation = .none
        state.monitoringLost = false
        state.wasActiveBeforeLift = false
        state.lastJumpDelta = nil
        state.lastGuardMessage = nil
        state.estimatedFillMl = nil
        state.isLowWaterCaution = false
        state.heatingRateCPerSec = nil
        state.estimatedETASeconds = nil
        tempHistory.removeAll()
        heatEstimator.reset()

        if isConnected {
            effects.append(.haptic(.primary))
            if hasIdentifiedOnCurrentLink && observedBaseOnCurrentLink {
                state.phase = .heating
                state.guardArming = state.guardEnabled ? .warmingGrace : .disabled
                effects.append(contentsOf: emitPowerOnIfPermitted(gen: gen, now: now))
                if targetPendingSync {
                    effects.append(.writeTarget(temp: state.targetTemp, unit: state.unit, targetVersion: targetVersion, connectionGen: connectionGeneration))
                }
                effects.append(.scheduleTimer(kind: .boilRetry, delaySeconds: 1.0, generation: gen))
            } else if hasIdentifiedOnCurrentLink {
                // Connected & identified, re-trigger IDENTIFY so kettle immediately sends fresh onBase snapshot
                state.phase = .connecting
                pendingIntent = .boil(generation: gen)
                effects.append(.writeIdentify(connectionGen: connectionGeneration))
                effects.append(.scheduleTimer(kind: .baseVerifyTimeout, delaySeconds: 1.5, generation: gen))
            } else {
                state.phase = .connecting
                pendingIntent = .boil(generation: gen)
                effects.append(.writeIdentify(connectionGen: connectionGeneration))
                hasIdentifiedOnCurrentLink = true
                effects.append(.scheduleTimer(kind: .postIdentifyAction, delaySeconds: 0.045, generation: gen))
            }
            effects.append(.persist(forceWidget: true))
            return effects
        }

        // Cold connect
        state.phase = .connecting
        pendingIntent = .boil(generation: gen)
        effects.append(.haptic(.primary))
        effects.append(.connect(timeoutSeconds: 7.5))
        effects.append(.persist(forceWidget: true))
        return effects
    }

    /// Gate 1 & Gate 3: Authoritative Stop. Immediately inhibits all future ON paths until a fresh user Boil.
    public mutating func requestStop(forceWireConfirm: Bool = false, now: TimeInterval) -> [Effect] {
        commandGeneration &+= 1
        let gen = commandGeneration
        stopInhibitionActive = true
        requestedPower = false
        observedOnInCurrentCommand = false
        readyNotifiedThisSession = false
        onWriteDispatchedGen = nil
        offWriteDispatchedGen = nil
        offWriteDispatchedConnGen = nil
        heatEstimator.reset()

        var effects: [Effect] = [
            .cancelTimer(.postIdentifyAction),
            .cancelTimer(.baseVerifyTimeout),
            .cancelTimer(.boilRetry),
            .cancelTimer(.guardCycleDebounce),
            .cancelTimer(.guardCycleResume),
            .cancelTimer(.stopRetry),
            .cancelTimer(.stopReIdentify),
            .cancelTimer(.stopConfirmWatchdog),
            .clearReadyNotification,
            .haptic(.primary)
        ]
        pendingGuardCycle = nil

        let needsWireConfirm = forceWireConfirm || observedHardwarePower || powerMayHaveReachedHardware || state.latchedFault != nil

        // If hardware was never energized (e.g. cancelled during cold connect before ON was sent) -> immediate clean Off!
        if !needsWireConfirm {
            pendingIntent = .none
            logicalSessionActive = false
            sensorGuard.endSession()
            state.phase = state.onBase ? .off : .lifted
            state.currentTemp = nil
            state.holdSecondsRemaining = 0
            state.estimatedFillMl = nil
            state.isLowWaterCaution = false
            state.heatingRateCPerSec = nil
            state.estimatedETASeconds = nil
            state.stopConfirmation = .none
            state.monitoringLost = false
            state.wasActiveBeforeLift = false
            state.guardArming = state.guardEnabled ? .standby : .disabled
            effects.append(.persist(forceWidget: true))
            return effects
        }

        // Hardware may be energized -> send authoritative OFF and require post-transmission confirmation!
        if state.latchedFault == nil {
            state.phase = .stopping
        }
        state.stopConfirmation = .stopping
        if var fault = state.latchedFault {
            fault.stopConfirmation = .stopping
            state.latchedFault = fault
        }
        state.wasActiveBeforeLift = false
        stopRetriesRemaining = 3

        if isConnected {
            pendingIntent = .stop(generation: gen)
            if hasIdentifiedOnCurrentLink {
                effects.append(.writePower(on: false, commandGen: gen, connectionGen: connectionGeneration))
                effects.append(.scheduleTimer(kind: .stopRetry, delaySeconds: 0.16, generation: gen))
                effects.append(.scheduleTimer(kind: .stopReIdentify, delaySeconds: 0.85, generation: gen))
            } else {
                effects.append(.writeIdentify(connectionGen: connectionGeneration))
                hasIdentifiedOnCurrentLink = true
                effects.append(.scheduleTimer(kind: .postIdentifyAction, delaySeconds: 0.045, generation: gen))
            }
            effects.append(.scheduleTimer(kind: .stopConfirmWatchdog, delaySeconds: 2.5, generation: gen))
        } else {
            pendingIntent = .stop(generation: gen)
            effects.append(.connect(timeoutSeconds: 5.0))
            effects.append(.scheduleTimer(kind: .stopConfirmWatchdog, delaySeconds: 2.5, generation: gen))
        }

        effects.append(.persist(forceWidget: true))
        return effects
    }

    /// Gate 4: Primary fault action. If off is confirmed and hardware is not ON -> resets latch cleanly.
    /// If off is NOT confirmed (or hardware still reports ON) -> triggers authoritative Retry Stop!
    public mutating func requestAcknowledgeOrRetryFault(now: TimeInterval) -> [Effect] {
        guard let fault = state.latchedFault else { return [] }
        guard fault.isResolvedOff && !observedHardwarePower else {
            return requestStop(now: now)
        }
        return clearResolvedFault()
    }

    /// Explicit 2-step user confirmation (inside Safety Tray ONLY) that they physically verified the kettle is off
    /// when Bluetooth cannot reach it. Never wired to single-tap primary CTA!
    public mutating func confirmPhysicallyVerifiedOff() -> [Effect] {
        observedHardwarePower = false
        powerMayHaveReachedHardware = false
        pendingIntent = .none
        logicalSessionActive = false
        sensorGuard.endSession()
        heatEstimator.reset()
        tempHistory.removeAll()
        state.latchedFault = nil
        state.stopConfirmation = .none
        state.monitoringLost = false
        state.lastGuardMessage = nil
        state.lastJumpDelta = nil
        state.estimatedFillMl = nil
        state.isLowWaterCaution = false
        state.heatingRateCPerSec = nil
        state.estimatedETASeconds = nil
        state.currentTemp = nil
        state.phase = state.onBase ? .off : .lifted
        state.guardArming = state.guardEnabled ? .standby : .disabled
        return [
            .cancelTimer(.stopConfirmWatchdog),
            .cancelTimer(.stopRetry),
            .cancelTimer(.stopReIdentify),
            .cancelTimer(.guardCycleResume),
            .haptic(.success),
            .persist(forceWidget: true)
        ]
    }

    private mutating func clearResolvedFault() -> [Effect] {
        logicalSessionActive = false
        powerMayHaveReachedHardware = false
        sensorGuard.endSession()
        heatEstimator.reset()
        tempHistory.removeAll()
        state.latchedFault = nil
        state.stopConfirmation = .none
        state.monitoringLost = false
        state.lastGuardMessage = nil
        state.lastJumpDelta = nil
        state.estimatedFillMl = nil
        state.isLowWaterCaution = false
        state.heatingRateCPerSec = nil
        state.estimatedETASeconds = nil
        state.currentTemp = nil
        state.phase = state.onBase ? .off : .lifted
        state.guardArming = state.guardEnabled ? .standby : .disabled
        return [.haptic(.success), .persist(forceWidget: true)]
    }

    /// Gate 7: Canonical versioned target update (no stale captured target overrides!).
    public mutating func requestTarget(_ newTemp: Int) -> [Effect] {
        let clamped = max(state.unit.minTarget, min(state.unit.maxTarget, newTemp))
        let raisedWhileHolding = (state.phase == .holding && clamped > state.targetTemp)
        state.targetTemp = clamped
        targetVersion &+= 1
        targetPendingSync = true

        var effects: [Effect] = [.persist(forceWidget: true)]
        if raisedWhileHolding {
            readyNotifiedThisSession = false
            effects.append(.clearReadyNotification)
        }
        if isConnected && hasIdentifiedOnCurrentLink {
            effects.append(.writeTarget(temp: clamped, unit: state.unit, targetVersion: targetVersion, connectionGen: connectionGeneration))
        }
        return effects
    }

    public mutating func setGuardEnabled(_ enabled: Bool, now: TimeInterval) -> [Effect] {
        state.guardEnabled = enabled
        if state.latchedFault == nil {
            if !enabled {
                state.guardArming = .disabled
            } else if state.phase == .heating || state.phase == .holding {
                state.guardArming = sensorGuard.isInGrace(now: now) ? .warmingGrace : .armed
            } else {
                state.guardArming = .standby
            }
        }
        return [.persist(forceWidget: false)]
    }

    // MARK: - Transport Lifecycle (Gate 6 & Gate 8)

    /// Gate 6: Transport reconnect NEVER drops safety obligations, stop watchdogs, or latched faults!
    public mutating func requestTransportReconnect() -> [Effect] {
        var effects: [Effect] = [.cancelTimer(.guardCycleResume)]

        // If cycling was in flight, cancel the scheduled auto-resume ON cleanly so UI never wedges in .cycling!
        if state.phase == .cycling {
            state.phase = .heating
            state.monitoringLost = true
            state.currentTemp = nil
        } else if state.phase.isActive {
            state.monitoringLost = true
            state.currentTemp = nil
        }

        // Preserve stop obligation across the new connection!
        if state.hasUnresolvedStop || state.latchedFault != nil {
            if case .stop = pendingIntent {
                // keep existing pending stop
            } else if state.hasUnresolvedStop || (state.latchedFault?.isResolvedOff == false) {
                pendingIntent = .stop(generation: commandGeneration)
            }
        }

        isConnected = false
        hasIdentifiedOnCurrentLink = false
        observedBaseOnCurrentLink = false
        effects.append(.disconnectAndReconnect)
        effects.append(.persist(forceWidget: true))
        return effects
    }

    public mutating func onBluetoothUnavailable() -> [Effect] {
        isConnected = false
        hasIdentifiedOnCurrentLink = false
        observedBaseOnCurrentLink = false
        pendingGuardCycle = nil
        var effects: [Effect] = [.cancelTimer(.guardCycleDebounce), .cancelTimer(.guardCycleResume)]

        if case .boil = pendingIntent {
            pendingIntent = .none
            requestedPower = false
            if state.latchedFault == nil { state.phase = .offline }
            effects.append(.showToast("Bluetooth is off"))
            effects.append(.haptic(.error))
        } else if state.hasUnresolvedStop || (state.latchedFault?.isResolvedOff == false) {
            state.stopConfirmation = .unconfirmedCheckKettle
            if var f = state.latchedFault {
                f.stopConfirmation = .unconfirmedCheckKettle
                state.latchedFault = f
            }
            effects.append(.safetyEventTriggered)
            effects.append(.haptic(.error))
        } else if state.phase.isActive {
            state.monitoringLost = true
            state.currentTemp = nil
        }
        effects.append(.persist(forceWidget: true))
        return effects
    }

    public mutating func onConnected(peripheralID: String, name: String?, rssi: Int?) -> [Effect] {
        connectionGeneration &+= 1
        isConnected = true
        hasIdentifiedOnCurrentLink = false
        observedBaseOnCurrentLink = false
        state.cachedPeripheralID = peripheralID
        if let name, !name.isEmpty { state.deviceName = name }
        if let rssi, rssi < 0 && rssi > -120 { state.lastRSSI = rssi }
        state.monitoringLost = false
        return [.cancelTimer(.connectTimeout)]
    }

    public mutating func onCharacteristicReady(connectionGen: UInt64) -> [Effect] {
        guard isConnected, connectionGen == connectionGeneration else { return [] }
        hasIdentifiedOnCurrentLink = true
        var effects: [Effect] = [.writeIdentify(connectionGen: connectionGen)]

        switch pendingIntent {
        case .boil(let gen) where gen == commandGeneration && !stopInhibitionActive && requestedPower:
            effects.append(.scheduleTimer(kind: .postIdentifyAction, delaySeconds: 0.045, generation: gen))
        case .stop(let gen) where gen == commandGeneration:
            effects.append(.scheduleTimer(kind: .postIdentifyAction, delaySeconds: 0.045, generation: gen))
        default:
            if targetPendingSync {
                effects.append(.scheduleTimer(kind: .postIdentifyAction, delaySeconds: 0.045, generation: commandGeneration))
            }
        }
        return effects
    }

    public mutating func onDisconnected(connectionGen: UInt64, hadError: Bool) -> [Effect] {
        guard connectionGen == connectionGeneration else { return [] }
        isConnected = false
        hasIdentifiedOnCurrentLink = false
        observedBaseOnCurrentLink = false
        pendingGuardCycle = nil

        var effects: [Effect] = [.cancelTimer(.guardCycleDebounce), .cancelTimer(.guardCycleResume)]

        if state.phase == .cycling {
            state.phase = .heating
            state.monitoringLost = true
            state.currentTemp = nil
            effects.append(.connect(timeoutSeconds: 8.0))
        } else if state.phase.isActive {
            state.monitoringLost = true
            state.currentTemp = nil
            if hadError {
                effects.append(.connect(timeoutSeconds: 8.0))
            }
        } else if state.hasUnresolvedStop || (state.latchedFault?.isResolvedOff == false) {
            state.monitoringLost = true
            pendingIntent = .stop(generation: commandGeneration)
            effects.append(.connect(timeoutSeconds: 6.0))
        }

        effects.append(.persist(forceWidget: true))
        return effects
    }

    public mutating func onConnectFailedOrTimedOut() -> [Effect] {
        isConnected = false
        hasIdentifiedOnCurrentLink = false
        observedBaseOnCurrentLink = false
        var effects: [Effect] = []

        switch pendingIntent {
        case .boil(let gen) where gen == commandGeneration:
            pendingIntent = .none
            requestedPower = false
            logicalSessionActive = false
            if state.latchedFault == nil { state.phase = .offline }
            effects.append(.showToast("\(state.deviceName) out of range"))
            effects.append(.haptic(.error))
        case .stop(let gen) where gen == commandGeneration:
            state.stopConfirmation = .unconfirmedCheckKettle
            if var f = state.latchedFault {
                f.stopConfirmation = .unconfirmedCheckKettle
                state.latchedFault = f
            }
            effects.append(.safetyEventTriggered)
            effects.append(.haptic(.error))
        default:
            if state.phase.isActive {
                state.monitoringLost = true
                state.currentTemp = nil
            }
        }
        effects.append(.persist(forceWidget: true))
        return effects
    }

    /// Record exact moment a write is actually transmitted on the wire (Gate 3).
    public mutating func onWriteDispatched(powerOn: Bool, commandGen: UInt64, connectionGen: UInt64, now: TimeInterval) {
        guard connectionGen == connectionGeneration else { return }
        if powerOn {
            powerMayHaveReachedHardware = true
            lastBoilDispatchedAt = now
            if commandGen == commandGeneration {
                onWriteDispatchedGen = commandGen
            }
        } else if commandGen == commandGeneration {
            offWriteDispatchedGen = commandGen
            offWriteDispatchedConnGen = connectionGen
        }
    }

    // MARK: - Timers (All Generation-Checked)

    public mutating func onTimerFired(kind: TimerKind, generation: UInt64, now: TimeInterval) -> [Effect] {
        switch kind {
        case .postIdentifyAction:
            guard isConnected, hasIdentifiedOnCurrentLink, generation == commandGeneration else { return [] }
            switch pendingIntent {
            case .boil(let gen) where gen == commandGeneration:
                guard !stopInhibitionActive, requestedPower, state.latchedFault == nil else {
                    pendingIntent = .none
                    return []
                }
                // Gate 2: Require fresh affirmative onBase telemetry on THIS connection before energizing!
                guard observedBaseOnCurrentLink else {
                    return [.scheduleTimer(kind: .baseVerifyTimeout, delaySeconds: 1.5, generation: gen)]
                }
                pendingIntent = .none
                guard state.onBase else {
                    requestedPower = false
                    state.phase = .lifted
                    return [.haptic(.warning), .showToast("Place kettle back on base"), .persist(forceWidget: true)]
                }
                var eff = emitPowerOnIfPermitted(gen: gen, now: now)
                if !eff.isEmpty {
                    state.phase = .heating
                    state.guardArming = state.guardEnabled ? .warmingGrace : .disabled
                    if targetPendingSync {
                        eff.append(.writeTarget(temp: state.targetTemp, unit: state.unit, targetVersion: targetVersion, connectionGen: connectionGeneration))
                    }
                    eff.append(.scheduleTimer(kind: .boilRetry, delaySeconds: 1.0, generation: gen))
                    eff.append(.persist(forceWidget: true))
                }
                return eff

            case .stop(let gen) where gen == commandGeneration:
                return [
                    .writePower(on: false, commandGen: gen, connectionGen: connectionGeneration),
                    .scheduleTimer(kind: .stopRetry, delaySeconds: 0.16, generation: gen),
                    .scheduleTimer(kind: .stopReIdentify, delaySeconds: 0.85, generation: gen)
                ]

            default:
                if targetPendingSync {
                    return [.writeTarget(temp: state.targetTemp, unit: state.unit, targetVersion: targetVersion, connectionGen: connectionGeneration)]
                }
                return []
            }

        case .baseVerifyTimeout:
            guard generation == commandGeneration, case .boil(let gen) = pendingIntent, gen == generation else { return [] }
            pendingIntent = .none
            requestedPower = false
            logicalSessionActive = false
            if state.latchedFault == nil { state.phase = .offline }
            return [.showToast("Could not verify kettle on base"), .haptic(.error), .persist(forceWidget: true)]

        case .boilRetry:
            // Gate 1 & Gate 2: NEVER retry ON if stopped, lifted, faulted, or hardware already turned ON!
            guard generation == commandGeneration,
                  !stopInhibitionActive,
                  requestedPower,
                  !observedOnInCurrentCommand,
                  !observedHardwarePower,
                  state.onBase,
                  state.latchedFault == nil,
                  isConnected else { return [] }
            var eff: [Effect] = [.writeIdentify(connectionGen: connectionGeneration)]
            eff.append(contentsOf: emitPowerOnIfPermitted(gen: generation, now: now))
            return eff

        case .stopRetry:
            guard generation == commandGeneration,
                  isConnected,
                  state.stopConfirmation == .stopping else { return [] }
            return [.writePower(on: false, commandGen: generation, connectionGen: connectionGeneration)]

        case .stopReIdentify:
            guard generation == commandGeneration,
                  isConnected,
                  state.stopConfirmation == .stopping else { return [] }
            return [
                .writeIdentify(connectionGen: connectionGeneration),
                .writePower(on: false, commandGen: generation, connectionGen: connectionGeneration)
            ]

        case .stopConfirmWatchdog:
            // Gate 1 & Gate 3: NEVER restore `.heating` on stop timeout! Keep unresolved stop interlock!
            guard generation == commandGeneration else { return [] }
            guard state.stopConfirmation == .stopping || (state.latchedFault?.stopConfirmation == .stopping) else {
                return []
            }
            state.stopConfirmation = .unconfirmedCheckKettle
            if var fault = state.latchedFault {
                fault.stopConfirmation = .unconfirmedCheckKettle
                state.latchedFault = fault
            } else {
                state.phase = .stopping
            }
            return [.safetyEventTriggered, .haptic(.error), .persist(forceWidget: true)]

        case .guardCycleDebounce:
            guard let pending = pendingGuardCycle else { return [] }
            pendingGuardCycle = nil
            // Confirm kettle is STILL seated on base after 350 ms (not a lift-pin contact wobble!)
            guard generation == commandGeneration,
                  !stopInhibitionActive,
                  requestedPower,
                  state.latchedFault == nil,
                  !state.hasUnresolvedStop,
                  isConnected,
                  state.onBase else {
                sensorGuard.cancelPendingCycle()
                return []
            }
            commandGeneration &+= 1
            let gen = commandGeneration
            state.phase = .cycling
            state.guardArming = .cycling
            state.cyclesUsedThisSession = pending.cycleNum
            state.lastJumpDelta = pending.delta
            state.lastGuardMessage = pending.reason
            heatEstimator.reset()

            return [
                .cancelTimer(.boilRetry),
                .cancelTimer(.guardCycleResume),
                .safetyEventTriggered,
                .haptic(.warning),
                .writePower(on: false, commandGen: gen, connectionGen: connectionGeneration),
                .scheduleTimer(kind: .guardCycleResume, delaySeconds: SensorGuard.cycleOffDurationSeconds, generation: gen),
                .persist(forceWidget: true)
            ]

        case .guardCycleResume:
            // Gate 1 & Gate 2: NEVER send auto-cycle ON if stopped, lifted, faulted, or user no longer wants heat!
            guard generation == commandGeneration,
                  !stopInhibitionActive,
                  requestedPower,
                  state.phase == .cycling,
                  state.latchedFault == nil,
                  state.stopConfirmation == .none,
                  isConnected,
                  state.onBase else {
                if state.phase == .cycling && state.latchedFault == nil {
                    state.phase = state.onBase ? .off : .lifted
                    return [.persist(forceWidget: true)]
                }
                return []
            }
            var eff = emitPowerOnIfPermitted(gen: generation, now: now)
            if !eff.isEmpty {
                state.phase = .heating
                state.guardArming = .warmingGrace
                eff.append(.persist(forceWidget: true))
            }
            return eff

        case .connectTimeout:
            return onConnectFailedOrTimedOut()
        }
    }

    // MARK: - Telemetry Events (Gate 2, 3, 5, 7)

    public mutating func onTelemetry(_ event: KettleEvent, connectionGen: UInt64, now: TimeInterval) -> [Effect] {
        guard connectionGen == connectionGeneration else { return [] }
        state.monitoringLost = false
        var effects: [Effect] = []

        switch event {
        case .power(let isOn):
            observedHardwarePower = isOn

            // 1. Latched Fault Power Handling (Gate 3 & Gate 4 — NEVER ignore power frames!)
            if var fault = state.latchedFault {
                if !isOn {
                    // Confirm OFF only AFTER OFF write was dispatched on THIS connection (or if power never reached HW)
                    let validOffConfirm = (offWriteDispatchedGen == commandGeneration && offWriteDispatchedConnGen == connectionGeneration) || !powerMayHaveReachedHardware
                    if validOffConfirm {
                        fault.stopConfirmation = .confirmedOff
                        state.latchedFault = fault
                        state.stopConfirmation = .confirmedOff
                        powerMayHaveReachedHardware = false
                        pendingIntent = .none
                        effects.append(.cancelTimer(.stopConfirmWatchdog))
                        effects.append(.cancelTimer(.stopRetry))
                        effects.append(.cancelTimer(.stopReIdentify))
                    }
                } else {
                    // Contradictory ON during fault! Immediately REVOKE confirmedOff and retry OFF!
                    powerMayHaveReachedHardware = true
                    if fault.stopConfirmation == .confirmedOff || fault.stopConfirmation == .none {
                        fault.stopConfirmation = .stopping
                        stopRetriesRemaining = 3
                    }
                    if stopRetriesRemaining > 0, isConnected {
                        stopRetriesRemaining -= 1
                        effects.append(.writePower(on: false, commandGen: commandGeneration, connectionGen: connectionGeneration))
                    } else {
                        fault.stopConfirmation = .unconfirmedCheckKettle
                        effects.append(.safetyEventTriggered)
                    }
                    state.latchedFault = fault
                    state.stopConfirmation = fault.stopConfirmation
                }
                effects.append(.persist(forceWidget: true))
                return effects
            }

            // 2. Active Stopping / Unconfirmed Stop Handling (Gate 1 & Gate 3)
            if state.hasUnresolvedStop || state.phase == .stopping {
                if !isOn {
                    let validOffConfirm = (offWriteDispatchedGen == commandGeneration && offWriteDispatchedConnGen == connectionGeneration) || !powerMayHaveReachedHardware
                    if validOffConfirm {
                        powerMayHaveReachedHardware = false
                        pendingIntent = .none
                        logicalSessionActive = false
                        sensorGuard.endSession()
                        heatEstimator.reset()
                        tempHistory.removeAll()
                        state.phase = state.onBase ? .off : .lifted
                        state.currentTemp = nil
                        state.holdSecondsRemaining = 0
                        state.estimatedFillMl = nil
                        state.isLowWaterCaution = false
                        state.heatingRateCPerSec = nil
                        state.estimatedETASeconds = nil
                        state.stopConfirmation = .confirmedOff
                        state.guardArming = state.guardEnabled ? .standby : .disabled
                        effects.append(.cancelTimer(.stopConfirmWatchdog))
                        effects.append(.cancelTimer(.stopRetry))
                        effects.append(.cancelTimer(.stopReIdentify))
                        effects.append(.persist(forceWidget: true))
                    }
                } else if stopRetriesRemaining > 0, isConnected {
                    stopRetriesRemaining -= 1
                    effects.append(.writePower(on: false, commandGen: commandGeneration, connectionGen: connectionGeneration))
                }
                return effects
            }

            // 3. During active 1.5 s Guard auto-cycle, ignore transient power toggle while waiting on cycle timer
            if state.phase == .cycling {
                return []
            }

            // 4. Normal Power Telemetry
            if isOn {
                powerMayHaveReachedHardware = true
                if requestedPower {
                    observedOnInCurrentCommand = true
                }
                // Physical button press ON after stop was already confirmed off, or hardware HOLD resume after pour lift
                if state.stopConfirmation == .confirmedOff || state.phase == .off || (state.phase == .lifted && state.onBase && state.latchedFault == nil && !state.hasUnresolvedStop) {
                    stopInhibitionActive = false
                    requestedPower = true
                    observedOnInCurrentCommand = true
                    state.stopConfirmation = .none
                }

                // Gate 5: Keep base position independent from power! Never claim `.heating` while off base!
                if !state.onBase {
                    state.phase = .lifted
                    effects.append(.persist(forceWidget: true))
                    return effects
                }

                if state.phase == .off || state.phase == .connecting || state.phase == .offline || state.phase == .lifted {
                    let wasLiftedPour = (state.phase == .lifted && logicalSessionActive)
                    state.phase = .heating
                    state.wasActiveBeforeLift = false
                    heatEstimator.reset()
                    state.estimatedFillMl = nil
                    state.isLowWaterCaution = false
                    state.heatingRateCPerSec = nil
                    state.estimatedETASeconds = nil
                    // Clear chart across session boundaries (both external new boils AND pours!)
                    tempHistory.removeAll()

                    if !logicalSessionActive {
                        logicalSessionActive = true
                        readyNotifiedThisSession = false
                        sensorGuard.beginFreshSession(now: now)
                        state.cyclesUsedThisSession = 0
                        effects.append(.clearReadyNotification)
                    } else if wasLiftedPour {
                        // Gate 5: Preserve cyclesUsed and readyNotifiedThisSession across multi-pour lift & resume!
                        sensorGuard.resumeWindow(now: now, graceSeconds: SensorGuard.postCycleGraceSeconds)
                    } else {
                        sensorGuard.resumeWindow(now: now, graceSeconds: SensorGuard.armingGraceSeconds)
                    }
                    state.guardArming = state.guardEnabled ? .warmingGrace : .disabled
                    effects.append(.persist(forceWidget: true))
                }
            } else {
                // Gate 2: Physical OFF on base after observed ON immediately invalidates retries & inhibits ON!
                // When already lifted off base during a pour, do not confuse a pour pause with pressing physical Stop.
                if observedOnInCurrentCommand && state.onBase {
                    requestedPower = false
                    stopInhibitionActive = true
                    observedOnInCurrentCommand = false
                    powerMayHaveReachedHardware = false
                    commandGeneration &+= 1
                    effects.append(.cancelTimer(.boilRetry))
                } else if !state.onBase {
                    effects.append(.cancelTimer(.boilRetry))
                } else {
                    // Only ignore initial pre-ON stale OFF heartbeat for 1.8 s while waiting for first ON confirm
                    let withinInitialConnectGrace = requestedPower && (state.phase == .connecting || (now - lastBoilDispatchedAt) < 1.8)
                    if withinInitialConnectGrace {
                        return []
                    }
                }

                powerMayHaveReachedHardware = false
                if state.onBase {
                    // Clean off while seated on base ends logical session
                    logicalSessionActive = false
                    readyNotifiedThisSession = false
                    sensorGuard.endSession()
                    state.cyclesUsedThisSession = 0
                    effects.append(.clearReadyNotification)
                }
                // If lifted (off base during a pour!), keep logicalSessionActive = true so cycle budget survives!
                if state.phase != .off && state.phase != .lifted {
                    state.phase = state.onBase ? .off : .lifted
                    state.currentTemp = nil
                    state.holdSecondsRemaining = 0
                    state.estimatedFillMl = nil
                    state.isLowWaterCaution = false
                    state.heatingRateCPerSec = nil
                    state.estimatedETASeconds = nil
                    heatEstimator.reset()
                    tempHistory.removeAll()
                    state.guardArming = state.guardEnabled ? .standby : .disabled
                    effects.append(.persist(forceWidget: true))
                }
            }

        case .holdSwitch(let isOn):
            if state.holdSwitchOn != isOn {
                state.holdSwitchOn = isOn
                effects.append(.persist(forceWidget: true))
            }

        case .targetTemp(let hwTemp, let hwUnit):
            // Gate 7: Convert canonical target if kettle unit differs!
            if hwUnit != state.unit {
                state.targetTemp = TempUnit.convert(state.targetTemp, from: state.unit, to: hwUnit)
                state.unit = hwUnit
            }
            if targetPendingSync {
                if hwTemp == state.targetTemp {
                    targetPendingSync = false
                } else if isConnected && hasIdentifiedOnCurrentLink {
                    effects.append(.writeTarget(temp: state.targetTemp, unit: state.unit, targetVersion: targetVersion, connectionGen: connectionGeneration))
                }
            } else if state.targetTemp != hwTemp {
                state.targetTemp = max(hwUnit.minTarget, min(hwUnit.maxTarget, hwTemp))
                effects.append(.persist(forceWidget: true))
            }

        case .currentTemp(let temp, let hwUnit):
            if hwUnit != state.unit {
                state.targetTemp = TempUnit.convert(state.targetTemp, from: state.unit, to: hwUnit)
                state.unit = hwUnit
            }
            let minPlausible = hwUnit == .celsius ? 5 : 40
            if temp < minPlausible {
                if !state.phase.isActive { state.currentTemp = nil }
                return effects
            }

            if state.latchedFault == nil && !state.hasUnresolvedStop {
                state.currentTemp = temp
                if state.phase.isActive {
                    // Store real timestamped points (keeping plateaus every >= 1.0 s for truthful time-axis chart!)
                    let shouldAppend: Bool
                    if let last = tempHistory.last {
                        shouldAppend = (last.temp != temp) || ((now - last.time) >= 1.0)
                    } else {
                        shouldAppend = true
                    }
                    if shouldAppend {
                        tempHistory.append(TempPoint(temp: temp, time: now))
                        if tempHistory.count > 120 { tempHistory.removeFirst() }
                    }
                }
            }

            // Run Dry-Kettle & Slope estimator across .heating, .holding, AND .cycling whenever onBase == true!
            if (state.phase == .heating || state.phase == .holding || state.phase == .cycling || state.hasUnresolvedStop) && state.onBase && state.latchedFault == nil {
                let heat = heatEstimator.record(temp: temp, target: state.targetTemp, unit: hwUnit, now: now)
                if heat.isDryBoil {
                    let rateText = heat.rateCPerSec.map { String(format: "+%.1f °C/s", $0) } ?? "≥1.45 °C/s"
                    effects.append(contentsOf: triggerFault(kind: .dryBoil, reason: "Empty-pot climb (\(rateText))", delta: nil, cyclesCompleted: state.cyclesUsedThisSession, now: now))
                    return effects
                }
                if state.phase == .heating {
                    if heat.isLowWaterWarning && !state.isLowWaterCaution {
                        state.isLowWaterCaution = true
                        effects.append(.safetyEventTriggered)
                        effects.append(.haptic(.warning))
                    }
                    state.estimatedFillMl = heat.estimatedFillMl
                    if let ml = heat.estimatedFillMl {
                        state.lastMeasuredFillMl = ml
                    }
                    state.heatingRateCPerSec = heat.rateCPerSec
                    state.estimatedETASeconds = heat.estimatedETASeconds
                }
            }

            // Run SensorGuard whenever kettle is energized on base (even during unresolved Stop — with allowAutoCycle = false!)
            if (state.phase == .heating || state.phase == .holding || state.hasUnresolvedStop) && state.onBase && state.latchedFault == nil {
                let allowCycle = !stopInhibitionActive && requestedPower && !state.hasUnresolvedStop
                if state.guardEnabled {
                    state.guardArming = sensorGuard.isInGrace(now: now) ? .warmingGrace : .armed
                } else {
                    state.guardArming = .disabled
                }
                let decision = sensorGuard.evaluate(
                    temp: temp,
                    target: state.targetTemp,
                    unit: hwUnit,
                    now: now,
                    guardEnabled: state.guardEnabled,
                    allowAutoCycle: allowCycle
                )
                effects.append(contentsOf: applyGuardDecision(decision, now: now))
            }
            effects.append(.persist(forceWidget: false))

        case .holdSeconds(let secs):
            if state.holdSecondsRemaining != secs {
                state.holdSecondsRemaining = secs
                effects.append(.persist(forceWidget: false))
            }

        case .isHolding(let holding):
            guard state.latchedFault == nil, !state.hasUnresolvedStop, state.phase != .cycling, state.phase != .off, state.onBase else {
                return effects
            }
            if holding && state.phase != .holding {
                state.phase = .holding
                if !readyNotifiedThisSession {
                    readyNotifiedThisSession = true
                    effects.append(.notifyReady(targetTemp: state.targetTemp, unit: state.unit, holdOn: state.holdSwitchOn))
                    effects.append(.haptic(.success))
                }
                effects.append(.persist(forceWidget: true))
            } else if !holding && state.phase == .holding {
                // Hold top-up pulse: never reset readyNotifiedThisSession so Hold doesn't re-notify!
                state.phase = .heating
                effects.append(.persist(forceWidget: true))
            }

        case .onBase(let onBase):
            let prev = state.onBase
            state.onBase = onBase
            observedBaseOnCurrentLink = true

            if !onBase {
                // Multi-pour V60 support: NEVER send POWER_OFF on lift!
                // Gate 2: Immediately cancel any pending Boil retry or auto-cycle resume ON while lifted!
                let wasActive = state.phase.isActive || state.phase == .connecting
                if wasActive {
                    state.wasActiveBeforeLift = true
                }
                if state.phase == .connecting || (requestedPower && !observedOnInCurrentCommand) {
                    requestedPower = false
                    pendingIntent = .none
                    commandGeneration &+= 1
                }
                if pendingGuardCycle != nil {
                    pendingGuardCycle = nil
                    sensorGuard.cancelPendingCycle()
                }
                effects.append(.cancelTimer(.baseVerifyTimeout))
                effects.append(.cancelTimer(.boilRetry))
                effects.append(.cancelTimer(.guardCycleDebounce))
                effects.append(.cancelTimer(.guardCycleResume))
                effects.append(.clearReadyNotification)
                heatEstimator.reset()
                // Clear current session fill so old fill isn't displayed as live during/after pour
                state.estimatedFillMl = nil
                state.heatingRateCPerSec = nil
                state.isLowWaterCaution = false
                tempHistory.removeAll()

                // Gate 4: Never clear a latched fault or unresolved stop just because kettle was lifted!
                if state.latchedFault == nil && !state.hasUnresolvedStop && state.phase != .lifted {
                    state.phase = .lifted
                    state.currentTemp = nil
                    effects.append(.haptic(.softTick))
                    effects.append(.persist(forceWidget: true))
                }
            } else {
                effects.append(.cancelTimer(.baseVerifyTimeout))
                // If a cold-start boil was waiting on fresh affirmative onBase telemetry -> fire immediately!
                if case .boil(let gen) = pendingIntent,
                   gen == commandGeneration,
                   hasIdentifiedOnCurrentLink,
                   !stopInhibitionActive,
                   requestedPower,
                   state.latchedFault == nil {
                    pendingIntent = .none
                    var eff = emitPowerOnIfPermitted(gen: gen, now: now)
                    if !eff.isEmpty {
                        state.phase = .heating
                        state.guardArming = state.guardEnabled ? .warmingGrace : .disabled
                        if targetPendingSync {
                            eff.append(.writeTarget(temp: state.targetTemp, unit: state.unit, targetVersion: targetVersion, connectionGen: connectionGeneration))
                        }
                        eff.append(.scheduleTimer(kind: .boilRetry, delaySeconds: 1.0, generation: gen))
                        eff.append(.persist(forceWidget: true))
                        effects.append(contentsOf: eff)
                    }
                } else if !prev && onBase {
                    // Reseated after pour: preserve SensorGuard cycle budget (Gate 5) and reset fill estimator!
                    sensorGuard.resumeWindow(now: now, graceSeconds: SensorGuard.postCycleGraceSeconds)
                    heatEstimator.reset()
                    tempHistory.removeAll()
                    if state.latchedFault == nil && !state.hasUnresolvedStop && state.phase == .lifted {
                        if observedHardwarePower {
                            state.phase = .heating
                            state.guardArming = state.guardEnabled ? .warmingGrace : .disabled
                        } else {
                            state.phase = .off
                            state.currentTemp = nil
                            state.guardArming = state.guardEnabled ? .standby : .disabled
                        }
                        state.wasActiveBeforeLift = false
                        effects.append(.persist(forceWidget: true))
                    }
                }
            }

        case .statusAck, .preAuthInfo, .auxTimer, .auxFlag:
            break
        }

        return effects
    }

    // MARK: - Internal Guarded Helpers

    /// Single choke-point for EVERY `POWER_ON` transmission across the entire app (Gate 1 & Gate 2).
    private mutating func emitPowerOnIfPermitted(gen: UInt64, now: TimeInterval) -> [Effect] {
        guard !stopInhibitionActive,
              requestedPower,
              state.latchedFault == nil,
              !state.hasUnresolvedStop,
              isConnected,
              hasIdentifiedOnCurrentLink,
              observedBaseOnCurrentLink,
              state.onBase,
              commandGeneration == gen else {
            return []
        }
        powerMayHaveReachedHardware = true
        lastBoilDispatchedAt = now
        return [.writePower(on: true, commandGen: gen, connectionGen: connectionGeneration)]
    }

    private mutating func applyGuardDecision(_ decision: SensorGuard.Decision, now: TimeInterval) -> [Effect] {
        switch decision {
        case .ok:
            return []

        case .warnOnly(let reason, let delta):
            state.lastJumpDelta = delta
            state.lastGuardMessage = reason
            return [.showToast(reason), .haptic(.warning), .persist(forceWidget: true)]

        case .cycleKettle(let reason, let delta, let cycleNum):
            // Double-check Stop dominance before ever scheduling a cycle resume!
            guard !stopInhibitionActive, requestedPower, !state.hasUnresolvedStop else {
                return triggerFault(kind: .repeatSensorJump, reason: reason, delta: delta, cyclesCompleted: cycleNum, now: now)
            }
            // Wait 350 ms to verify kettle wasn't just lifted off its base contact pins before cutting power!
            pendingGuardCycle = (reason: reason, delta: delta, cycleNum: cycleNum)
            return [.scheduleTimer(kind: .guardCycleDebounce, delaySeconds: 0.35, generation: commandGeneration)]

        case .hardShutoff(let kind, let reason, let delta, let cyclesCompleted):
            return triggerFault(kind: kind, reason: reason, delta: delta, cyclesCompleted: cyclesCompleted, now: now)
        }
    }

    private mutating func triggerFault(
        kind: FaultKind,
        reason: String,
        delta: Int?,
        cyclesCompleted: Int,
        now: TimeInterval
    ) -> [Effect] {
        commandGeneration &+= 1
        let gen = commandGeneration
        stopInhibitionActive = true
        requestedPower = false
        observedOnInCurrentCommand = false
        readyNotifiedThisSession = false
        onWriteDispatchedGen = nil
        offWriteDispatchedGen = nil
        offWriteDispatchedConnGen = nil
        heatEstimator.reset()
        tempHistory.removeAll()

        state.phase = (kind == .dryBoil) ? .dryBoil : .shutoff
        state.currentTemp = nil
        state.guardArming = .faulted
        state.estimatedFillMl = nil
        state.isLowWaterCaution = false
        state.heatingRateCPerSec = nil
        state.estimatedETASeconds = nil
        state.lastJumpDelta = delta
        state.lastGuardMessage = reason
        state.stopConfirmation = .stopping
        state.latchedFault = LatchedFault(
            kind: kind,
            reason: reason,
            delta: delta,
            cyclesCompleted: cyclesCompleted,
            stopConfirmation: .stopping
        )
        stopRetriesRemaining = 3
        pendingIntent = .stop(generation: gen)

        pendingGuardCycle = nil
        var effects: [Effect] = [
            .cancelTimer(.postIdentifyAction),
            .cancelTimer(.boilRetry),
            .cancelTimer(.guardCycleDebounce),
            .cancelTimer(.guardCycleResume),
            .cancelTimer(.stopRetry),
            .cancelTimer(.stopReIdentify),
            .cancelTimer(.stopConfirmWatchdog),
            .clearReadyNotification,
            .safetyEventTriggered,
            .haptic(.error),
            .notifyFault(kind: kind, reason: reason, cyclesCompleted: cyclesCompleted)
        ]

        if isConnected {
            effects.append(.writePower(on: false, commandGen: gen, connectionGen: connectionGeneration))
            effects.append(.scheduleTimer(kind: .stopRetry, delaySeconds: 0.16, generation: gen))
            effects.append(.scheduleTimer(kind: .stopReIdentify, delaySeconds: 0.85, generation: gen))
        } else {
            effects.append(.connect(timeoutSeconds: 5.0))
        }
        effects.append(.scheduleTimer(kind: .stopConfirmWatchdog, delaySeconds: 2.5, generation: gen))
        effects.append(.persist(forceWidget: true))
        return effects
    }
}
