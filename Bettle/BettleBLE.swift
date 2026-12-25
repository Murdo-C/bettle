import Foundation
@preconcurrency import CoreBluetooth
import Observation
import WidgetKit
import UIKit
import OSLog

public enum KettleIntentOutcome: Sendable, Equatable {
    case heating(target: Int, unit: TempUnit, confirmed: Bool)
    case holding(target: Int, unit: TempUnit)
    case stoppedConfirmed
    case stopUnconfirmed
    case acknowledged
    case lifted
    case safetyLocked
    case bluetoothOff
    case offline(deviceName: String)

    public var dialogText: String {
        switch self {
        case .heating(let target, let unit, _):
            return "Heating kettle to \(target)\(unit.symbol)."
        case .holding(let target, let unit):
            return "Kettle is holding at \(target)\(unit.symbol)."
        case .stoppedConfirmed:
            return "Kettle turned off."
        case .stopUnconfirmed:
            return "Stop sent, but not confirmed. Check the kettle."
        case .acknowledged:
            return "Safety alert cleared."
        case .lifted:
            return "Place the kettle back on its base first."
        case .safetyLocked:
            return "Safety stop is active. Open Bettle to clear it."
        case .bluetoothOff:
            return "Bluetooth is off."
        case .offline(let name):
            return "Couldn't reach \(name)."
        }
    }
}

private struct MainQueueBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// CoreBluetooth + ActivityKit + WidgetKit shell driving `KettleSafetyCore`.
/// All command authority, stop confirmation, fault latching, multi-pour session budgets,
/// target versioning, and peripheral enrollment rules live in `KettleSafetyCore`.
@MainActor
@Observable
public final class BettleBLE: NSObject {
    public static let shared = BettleBLE()

    public private(set) var liveState: KettleState
    public private(set) var liveTempHistory: [TempPoint] = []
    public private(set) var isConnected: Bool = false
    public private(set) var isForeground: Bool = false
    public private(set) var inlineNotice: String? = nil
    public private(set) var safetyEventSequence: Int = 0

    #if DEBUG
    public enum DebugScenario { case boilRamp, sensorJump, dryBoil, holding }
    private var previewState: KettleState? = nil
    private var previewHistory: [TempPoint] = []
    private var previewTask: Task<Void, Never>? = nil
    public var isPreviewMode: Bool { previewState != nil }
    public var state: KettleState { previewState ?? liveState }
    public var tempHistory: [TempPoint] { isPreviewMode ? previewHistory : liveTempHistory }
    public var canEnterDebugPreview: Bool { core.canEnterDebugPreview }
    #else
    public var isPreviewMode: Bool { false }
    public var state: KettleState { liveState }
    public var tempHistory: [TempPoint] { liveTempHistory }
    public var canEnterDebugPreview: Bool { false }
    #endif

    private var core: KettleSafetyCore
    private let logger = Logger(subsystem: SharedStore.baseBundleID, category: "BLE")
    private let serviceUUID = CBUUID(string: BettleProtocol.serviceUUIDString)
    private let charUUID = CBUUID(string: BettleProtocol.characteristicUUIDString)

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var serialChar: CBCharacteristic?
    private var parser = StaggFrameParser()
    private var sequence: UInt8 = 1

    private var timers: [KettleSafetyCore.TimerKind: Task<Void, Never>] = [:]
    private var cachedFallbackTask: Task<Void, Never>?
    private var reconnectDelayTask: Task<Void, Never>?
    private var idleDisconnectTask: Task<Void, Never>?
    private var noticeClearTask: Task<Void, Never>?

    private var bootStartedAt: CFAbsoluteTime?
    private var btReadyContinuations: [CheckedContinuation<Bool, Never>] = []
    private var stateChangeWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var lastWidgetReloadAt: Date = .distantPast
    private var lastWidgetReloadPhase: KettlePhase?
    private var lastWidgetReloadTarget: Int?

    private override init() {
        let initial = SharedStore.load()
        self.core = KettleSafetyCore(initialState: initial)
        self.liveState = initial
        super.init()
        self.central = CBCentralManager(
            delegate: self,
            queue: nil,
            options: [
                CBCentralManagerOptionRestoreIdentifierKey: "\(SharedStore.baseBundleID).central.v2",
                CBCentralManagerOptionShowPowerAlertKey: true
            ]
        )
    }

    // MARK: - Lifecycle

    public func setForeground(_ active: Bool) {
        isForeground = active
        if active {
            idleDisconnectTask?.cancel()
            NotificationManager.shared.clearReadyNotifications()
            warmConnect()
        } else {
            scheduleIdleDisconnectIfNeeded()
        }
    }

    public func warmConnect() {
        guard central.state == .poweredOn else { return }
        if isConnected && peripheral?.state == .connected && serialChar != nil && core.hasIdentifiedOnCurrentLink {
            return
        }
        if peripheral?.state == .connecting { return }
        startFastConnect(timeoutSeconds: 6.0)
    }

    // MARK: - Public User Actions

    public func primaryAction() {
        #if DEBUG
        if isPreviewMode {
            handlePreviewPrimaryAction()
            return
        }
        #endif
        NotificationManager.shared.requestPermissionIfNeeded()
        idleDisconnectTask?.cancel()
        if !core.state.phase.isActive && !core.state.hasBlockingSafetyInterlock && core.state.phase != .lifted {
            bootStartedAt = CFAbsoluteTimeGetCurrent()
        }
        let effects = core.requestPrimaryAction(now: now())
        apply(effects)
    }

    @discardableResult
    public func performIntentPrimaryAction() async -> KettleIntentOutcome {
        NotificationManager.shared.requestPermissionIfNeeded()
        idleDisconnectTask?.cancel()
        guard await waitForBluetoothReady(timeoutSeconds: 4.0) else {
            apply(core.onBluetoothUnavailable())
            return .bluetoothOff
        }

        if let fault = core.state.latchedFault, fault.isResolvedOff {
            let effects = core.requestPrimaryAction(now: now())
            apply(effects)
            return .acknowledged
        }
        if core.state.hasBlockingSafetyInterlock || core.state.phase.isActive || core.state.phase == .connecting || core.state.phase == .stopping {
            return await turnOffForIntent()
        }
        if core.state.phase == .lifted {
            let effects = core.requestPrimaryAction(now: now())
            apply(effects)
            return .lifted
        }
        return await boilForIntent()
    }

    @discardableResult
    public func boilForIntent(targetTemp: Int? = nil) async -> KettleIntentOutcome {
        NotificationManager.shared.requestPermissionIfNeeded()
        idleDisconnectTask?.cancel()
        guard await waitForBluetoothReady(timeoutSeconds: 4.0) else {
            apply(core.onBluetoothUnavailable())
            return .bluetoothOff
        }
        bootStartedAt = CFAbsoluteTimeGetCurrent()
        let prevGen = core.commandGeneration
        let effects = core.requestBoil(targetOverride: targetTemp, now: now())
        apply(effects)

        // Rejected immediately by safety lock or lifted state
        if core.commandGeneration == prevGen {
            if core.state.latchedFault != nil || core.state.hasUnresolvedStop {
                return .safetyLocked
            }
            if core.state.phase == .lifted || !core.state.onBase {
                return .lifted
            }
            return .offline(deviceName: core.state.deviceName)
        }

        let myGen = core.commandGeneration
        let overallDeadline = Date().addingTimeInterval(8.5)
        var postWriteDeadline: Date? = nil

        while Date() < overallDeadline {
            if core.commandGeneration != myGen { break }
            if core.state.hasBlockingSafetyInterlock { return .safetyLocked }
            if core.state.phase == .lifted { return .lifted }
            if core.state.phase == .offline { return .offline(deviceName: core.state.deviceName) }
            if core.state.phase == .holding {
                return .holding(target: core.state.targetTemp, unit: core.state.unit)
            }
            if core.observedOnInCurrentCommand {
                if core.targetPendingSync {
                    try? await Task.sleep(for: .milliseconds(150))
                }
                return .heating(target: core.state.targetTemp, unit: core.state.unit, confirmed: true)
            }
            if core.onWriteDispatchedGen == myGen {
                if postWriteDeadline == nil {
                    postWriteDeadline = min(overallDeadline, Date().addingTimeInterval(1.5))
                }
                if let pwd = postWriteDeadline, Date() >= pwd {
                    return .heating(target: core.state.targetTemp, unit: core.state.unit, confirmed: false)
                }
                await waitForNextStateChange(until: postWriteDeadline ?? overallDeadline)
            } else {
                await waitForNextStateChange(until: overallDeadline)
            }
        }

        if core.state.hasBlockingSafetyInterlock { return .safetyLocked }
        if core.state.phase == .lifted { return .lifted }
        if core.state.phase == .holding {
            return .holding(target: core.state.targetTemp, unit: core.state.unit)
        }
        if core.observedOnInCurrentCommand || core.onWriteDispatchedGen == myGen {
            return .heating(target: core.state.targetTemp, unit: core.state.unit, confirmed: core.observedOnInCurrentCommand)
        }
        return .offline(deviceName: core.state.deviceName)
    }

    @discardableResult
    public func turnOffForIntent() async -> KettleIntentOutcome {
        idleDisconnectTask?.cancel()
        guard await waitForBluetoothReady(timeoutSeconds: 4.0) else {
            apply(core.onBluetoothUnavailable())
            return .bluetoothOff
        }
        let effects = core.requestStop(forceWireConfirm: true, now: now())
        apply(effects)

        let myGen = core.commandGeneration
        let deadline = Date().addingTimeInterval(8.5)
        while Date() < deadline {
            if core.commandGeneration != myGen { break }
            if core.state.stopConfirmation == .confirmedOff || (core.state.phase == .off && !core.state.hasUnresolvedStop) {
                return .stoppedConfirmed
            }
            if core.state.stopConfirmation == .unconfirmedCheckKettle {
                return .stopUnconfirmed
            }
            if core.state.phase == .offline {
                return .offline(deviceName: core.state.deviceName)
            }
            await waitForNextStateChange(until: deadline)
        }

        if core.state.stopConfirmation == .confirmedOff || (core.state.phase == .off && !core.state.hasUnresolvedStop) {
            return .stoppedConfirmed
        }
        if core.state.phase == .offline {
            return .offline(deviceName: core.state.deviceName)
        }
        return .stopUnconfirmed
    }

    @discardableResult
    public func boil(targetTemp: Int? = nil) async -> Bool {
        switch await boilForIntent(targetTemp: targetTemp) {
        case .heating, .holding: return true
        default: return false
        }
    }

    @discardableResult
    public func turnOff() async -> Bool {
        await turnOffForIntent() == .stoppedConfirmed
    }

    public func setTargetTemp(_ newTemp: Int) {
        #if DEBUG
        if var next = previewState {
            let clamped = max(next.unit.minTarget, min(next.unit.maxTarget, newTemp))
            next.targetTemp = clamped
            previewState = next
            return
        }
        #endif
        let effects = core.requestTarget(newTemp)
        apply(effects)
    }

    public func setGuardEnabled(_ enabled: Bool) {
        #if DEBUG
        if var next = previewState {
            next.guardEnabled = enabled
            if next.latchedFault == nil {
                next.guardArming = enabled ? .standby : .disabled
            }
            previewState = next
            return
        }
        #endif
        let effects = core.setGuardEnabled(enabled, now: now())
        apply(effects)
    }

    public func confirmPhysicallyVerifiedOff() {
        #if DEBUG
        if var next = previewState {
            previewTask?.cancel()
            next.latchedFault = nil
            next.stopConfirmation = .none
            next.phase = next.onBase ? .off : .lifted
            next.currentTemp = nil
            next.guardArming = next.guardEnabled ? .standby : .disabled
            previewState = next
            BettleHaptics.success()
            return
        }
        #endif
        let effects = core.confirmPhysicallyVerifiedOff()
        apply(effects)
    }

    public func forceReconnect() {
        let effects = core.requestTransportReconnect()
        apply(effects)
    }

    public func forgetEnrolledKettle() {
        let effects = core.forgetEnrolledKettle()
        apply(effects)
    }

    // MARK: - Effect Interpreter

    private func apply(_ effects: [KettleSafetyCore.Effect]) {
        syncFromCore()
        var shouldPersist = false
        var forceWidget = false

        for effect in effects {
            switch effect {
            case .connect(let timeout):
                if central.state == .poweredOn {
                    startFastConnect(timeoutSeconds: timeout)
                } else if central.state == .poweredOff || central.state == .unauthorized || central.state == .unsupported {
                    let unavail = core.onBluetoothUnavailable()
                    apply(unavail)
                    return
                }

            case .disconnectAndReconnect:
                central.stopScan()
                cachedFallbackTask?.cancel()
                reconnectDelayTask?.cancel()
                if let p = peripheral {
                    central.cancelPeripheralConnection(p)
                }
                peripheral = nil
                serialChar = nil
                parser.reset()
                reconnectDelayTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(250))
                    guard let self, !Task.isCancelled else { return }
                    self.startFastConnect(timeoutSeconds: 7.0)
                }

            case .writeIdentify(let connGen):
                guard connGen == core.connectionGeneration,
                      let p = peripheral, p.state == .connected,
                      let char = serialChar else { continue }
                p.writeValue(BettleProtocol.identifyPacket, for: char, type: .withoutResponse)

            case .writePower(let on, let cmdGen, let connGen):
                guard connGen == core.connectionGeneration,
                      let p = peripheral, p.state == .connected,
                      let char = serialChar else { continue }
                if on, let t0 = bootStartedAt {
                    let ms = max(1, Int((CFAbsoluteTimeGetCurrent() - t0) * 1000.0))
                    bootStartedAt = nil
                    liveState.lastBootMs = ms
                }
                p.writeValue(BettleProtocol.powerPacket(sequence: nextSeq(), on: on), for: char, type: .withoutResponse)
                core.onWriteDispatched(powerOn: on, commandGen: cmdGen, connectionGen: connGen, now: now())
                syncFromCore()

            case .writeTarget(let temp, let unit, _, let connGen):
                guard connGen == core.connectionGeneration,
                      let p = peripheral, p.state == .connected,
                      let char = serialChar else { continue }
                p.writeValue(BettleProtocol.targetTempPacket(sequence: nextSeq(), temp: temp, unit: unit), for: char, type: .withoutResponse)

            case .scheduleTimer(let kind, let delay, let gen):
                timers[kind]?.cancel()
                timers[kind] = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(Int((delay * 1000.0).rounded())))
                    guard let self, !Task.isCancelled else { return }
                    let nextEffects = self.core.onTimerFired(kind: kind, generation: gen, now: self.now())
                    self.apply(nextEffects)
                }

            case .cancelTimer(let kind):
                timers[kind]?.cancel()
                timers[kind] = nil

            case .haptic(let kind):
                switch kind {
                case .primary: BettleHaptics.primaryAction()
                case .softTick: BettleHaptics.softTick()
                case .success: BettleHaptics.success()
                case .warning: BettleHaptics.warning()
                case .error: BettleHaptics.errorShake()
                }

            case .notifyReady(let target, let unit, let holdOn):
                if !isForeground {
                    NotificationManager.shared.notifyReady(targetTemp: target, unit: unit, holdOn: holdOn)
                }

            case .clearReadyNotification:
                NotificationManager.shared.clearReadyNotifications()

            case .notifyFault(let kind, let reason, let cycles):
                NotificationManager.shared.notifyFault(kind: kind, reason: reason, cyclesCompleted: cycles)

            case .safetyEventTriggered:
                safetyEventSequence += 1

            case .showToast(let text):
                showNotice(text)

            case .persist(let force):
                shouldPersist = true
                if force { forceWidget = true }
            }
        }

        if shouldPersist {
            persistAndSync(forceWidget: forceWidget)
        }
    }

    private func syncFromCore() {
        var next = core.state
        if next.lastBootMs == nil, let existing = liveState.lastBootMs {
            next.lastBootMs = existing
        }
        liveState = next
        liveTempHistory = core.tempHistory
        isConnected = core.isConnected
        notifyStateChangeWaiters()
    }

    // MARK: - Fast BLE Connect (Gate 8 Enrolled Identity Filtering)

    private func startFastConnect(timeoutSeconds: TimeInterval) {
        guard central.state == .poweredOn else { return }
        cachedFallbackTask?.cancel()

        // 1. Check already OS-connected peripherals matching enrolled kettle ONLY (Gate 8)
        let alreadyConnected = central.retrieveConnectedPeripherals(withServices: [serviceUUID])
        if let enrolled = alreadyConnected.first(where: { core.matchesEnrolledPeripheral(uuid: $0.identifier.uuidString, name: $0.name) }) {
            connectTo(enrolled)
            return
        }

        // 2. Active service-filtered scan
        central.scanForPeripherals(
            withServices: [serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )

        // 3. Cached-UUID fallback (faster in background / locked Siri launches where BLE scanning is throttled)
        if let idStr = core.state.cachedPeripheralID, let uuid = UUID(uuidString: idStr) {
            let fallbackMs = isForeground ? 450 : 200
            cachedFallbackTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(fallbackMs))
                guard let self, !Task.isCancelled, !self.isConnected, self.peripheral == nil else { return }
                if let cached = self.central.retrievePeripherals(withIdentifiers: [uuid]).first {
                    self.connectTo(cached)
                }
            }
        }

        // 4. Hard connect timeout
        timers[.connectTimeout]?.cancel()
        let gen = core.commandGeneration
        timers[.connectTimeout] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(timeoutSeconds))
            guard let self, !Task.isCancelled else { return }
            if !self.isConnected || self.serialChar == nil {
                self.central.stopScan()
                if let p = self.peripheral { self.central.cancelPeripheralConnection(p) }
                self.peripheral = nil
                self.serialChar = nil
                let eff = self.core.onTimerFired(kind: .connectTimeout, generation: gen, now: self.now())
                self.apply(eff)
            }
        }
    }

    private func connectTo(_ target: CBPeripheral, discoveredName: String? = nil) {
        let resolvedName = (target.name?.isEmpty == false ? target.name : nil) ?? discoveredName
        guard core.matchesEnrolledPeripheral(uuid: target.identifier.uuidString, name: resolvedName) else {
            logger.warning("Ignoring non-enrolled peripheral: \(resolvedName ?? target.identifier.uuidString, privacy: .public)")
            return
        }
        if peripheral?.identifier == target.identifier && target.state == .connecting {
            return
        }
        peripheral = target
        target.delegate = self

        if target.state == .connected {
            let eff = core.onConnected(peripheralID: target.identifier.uuidString, name: resolvedName, rssi: nil)
            apply(eff)
            if let char = serialChar {
                target.setNotifyValue(true, for: char)
                apply(core.onCharacteristicReady(connectionGen: core.connectionGeneration))
            } else {
                target.discoverServices([serviceUUID])
            }
            return
        }

        central.connect(target, options: nil)
    }

    private func waitForBluetoothReady(timeoutSeconds: TimeInterval) async -> Bool {
        if central.state == .poweredOn { return true }
        if central.state == .poweredOff || central.state == .unauthorized || central.state == .unsupported {
            return false
        }
        return await withCheckedContinuation { cont in
            btReadyContinuations.append(cont)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                guard let self else { return }
                self.resolveBTContinuations(self.central.state == .poweredOn)
            }
        }
    }

    private func resolveBTContinuations(_ ok: Bool) {
        guard !btReadyContinuations.isEmpty else { return }
        let list = btReadyContinuations
        btReadyContinuations.removeAll()
        list.forEach { $0.resume(returning: ok) }
    }

    private func notifyStateChangeWaiters() {
        guard !stateChangeWaiters.isEmpty else { return }
        let waiters = Array(stateChangeWaiters.values)
        stateChangeWaiters.removeAll()
        for cont in waiters {
            cont.resume()
        }
    }

    private func waitForNextStateChange(until deadline: Date) async {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { return }
        let id = UUID()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            stateChangeWaiters[id] = cont
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(max(50, Int((remaining * 1000.0).rounded()))))
                guard let self, let pending = self.stateChangeWaiters.removeValue(forKey: id) else { return }
                pending.resume()
            }
        }
    }

    private func scheduleIdleDisconnectIfNeeded() {
        idleDisconnectTask?.cancel()
        guard !isForeground, !core.state.phase.isActive, core.state.phase != .connecting, !core.state.hasUnresolvedStop else { return }
        idleDisconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.0))
            guard let self, !Task.isCancelled, !self.isForeground, !self.core.state.phase.isActive, !self.core.state.hasUnresolvedStop else { return }
            if let p = self.peripheral {
                self.central.cancelPeripheralConnection(p)
            }
        }
    }

    private func showNotice(_ text: String) {
        guard !core.state.hasBlockingSafetyInterlock, core.state.phase != .cycling else { return }
        inlineNotice = text
        noticeClearTask?.cancel()
        noticeClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3.0))
            guard let self, !Task.isCancelled else { return }
            self.inlineNotice = nil
        }
    }

    private func persistAndSync(forceWidget: Bool) {
        var snapshot = liveState
        snapshot.lastUpdated = Date()
        SharedStore.save(snapshot)
        LiveActivityManager.shared.sync(with: snapshot, force: forceWidget)

        let phaseChanged = lastWidgetReloadPhase != snapshot.phase
        let targetChanged = lastWidgetReloadTarget != snapshot.targetTemp
        let stale = Date().timeIntervalSince(lastWidgetReloadAt) >= 10.0
        if forceWidget || phaseChanged || targetChanged || stale {
            lastWidgetReloadAt = Date()
            lastWidgetReloadPhase = snapshot.phase
            lastWidgetReloadTarget = snapshot.targetTemp
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func nextSeq() -> UInt8 {
        let s = sequence
        sequence &+= 1
        return s
    }

    private func now() -> TimeInterval {
        Date().timeIntervalSince1970
    }

    // MARK: - #if DEBUG Isolated Preview (Zero Swift Exclusivity Conflicts!)

    #if DEBUG
    public func enterDebugPreview() -> Bool {
        guard core.canEnterDebugPreview else {
            showNotice("Preview unavailable while kettle is active or unconfirmed")
            BettleHaptics.errorShake()
            return false
        }
        previewTask?.cancel()
        var demo = KettleState()
        demo.targetTemp = liveState.targetTemp
        demo.unit = liveState.unit
        demo.guardEnabled = liveState.guardEnabled
        demo.guardArming = liveState.guardEnabled ? .standby : .disabled
        demo.deviceName = "PREVIEW"
        demo.lastRSSI = -58
        demo.lastBootMs = 15
        previewHistory = []
        previewState = demo
        BettleHaptics.trayStep()
        return true
    }

    public func exitDebugPreview() {
        previewTask?.cancel()
        previewHistory = []
        previewState = nil
        BettleHaptics.trayStep()
    }

    private func handlePreviewPrimaryAction() {
        guard var next = previewState else { return }
        if let fault = next.latchedFault {
            previewTask?.cancel()
            if fault.isResolvedOff {
                next.latchedFault = nil
                next.stopConfirmation = .none
                next.phase = next.onBase ? .off : .lifted
                next.currentTemp = nil
                next.guardArming = next.guardEnabled ? .standby : .disabled
                previewHistory = []
                previewState = next
                BettleHaptics.success()
            } else {
                var resolved = fault
                resolved.stopConfirmation = .confirmedOff
                next.latchedFault = resolved
                next.stopConfirmation = .confirmedOff
                previewState = next
                BettleHaptics.primaryAction()
            }
            return
        }
        if next.phase == .lifted {
            BettleHaptics.warning()
            return
        }
        if next.phase.isActive || next.phase == .connecting || next.phase == .stopping {
            stopPreview()
        } else {
            startPreviewBoil()
        }
    }

    private func startPreviewBoil() {
        guard var next = previewState else { return }
        previewTask?.cancel()
        next.phase = .connecting
        next.cyclesUsedThisSession = 0
        next.lastJumpDelta = nil
        next.lastGuardMessage = nil
        next.estimatedFillMl = nil
        next.isLowWaterCaution = false
        next.heatingRateCPerSec = nil
        next.estimatedETASeconds = nil
        next.stopConfirmation = .none
        next.guardArming = next.guardEnabled ? .warmingGrace : .disabled
        previewHistory = []
        previewState = next
        BettleHaptics.primaryAction()

        previewTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, var curState = self.previewState else { return }

            let startT = curState.unit == .celsius ? 26 : 79
            var cur = startT
            var stepCount = 0
            let t0 = self.now()
            curState.phase = .heating
            curState.currentTemp = cur
            self.previewHistory = [TempPoint(temp: cur, time: t0)]
            self.previewState = curState

            while let target = self.previewState?.targetTemp, cur < target {
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled, var next = self.previewState, next.phase == .heating else { return }
                stepCount += 1
                let rem = target - cur
                let step = rem > 24 ? 3 : (rem > 8 ? 2 : 1)
                cur = min(target, cur + step)
                next.currentTemp = cur
                self.previewHistory.append(TempPoint(temp: cur, time: t0 + Double(stepCount) * 2.0))
                if stepCount >= 5 {
                    next.estimatedFillMl = 500
                    next.lastMeasuredFillMl = 500
                    next.heatingRateCPerSec = 0.46
                    next.estimatedETASeconds = max(1, Int(Double(target - cur) * 2.1))
                }
                if stepCount >= 8, next.guardEnabled {
                    next.guardArming = .armed
                }
                self.previewState = next
            }

            guard !Task.isCancelled, var done = self.previewState else { return }
            done.phase = .holding
            done.estimatedETASeconds = 0
            done.holdSecondsRemaining = 3600
            self.previewState = done
            BettleHaptics.success()
        }
    }

    private func stopPreview() {
        guard var next = previewState else { return }
        previewTask?.cancel()
        next.phase = .stopping
        next.stopConfirmation = .stopping
        previewState = next
        BettleHaptics.primaryAction()

        previewTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled, var finalState = self.previewState else { return }
            finalState.phase = .off
            finalState.currentTemp = nil
            finalState.holdSecondsRemaining = 0
            finalState.estimatedFillMl = nil
            finalState.isLowWaterCaution = false
            finalState.heatingRateCPerSec = nil
            finalState.estimatedETASeconds = nil
            finalState.stopConfirmation = .confirmedOff
            finalState.guardArming = finalState.guardEnabled ? .standby : .disabled
            self.previewHistory = []
            self.previewState = finalState
        }
    }

    public func triggerDebugScenario(_ scenario: DebugScenario) {
        if !isPreviewMode {
            guard enterDebugPreview() else { return }
        }
        previewTask?.cancel()
        guard var next = previewState else { return }

        switch scenario {
        case .boilRamp:
            startPreviewBoil()

        case .sensorJump:
            next.onBase = true
            next.currentTemp = max(84, next.targetTemp - 2)
            next.estimatedFillMl = 500
            next.cyclesUsedThisSession += 1
            next.lastJumpDelta = -9
            next.lastGuardMessage = "Thermistor drop −9°"

            if next.cyclesUsedThisSession > SensorGuard.maxAutoCycles {
                next.phase = .shutoff
                next.currentTemp = nil
                next.guardArming = .faulted
                next.stopConfirmation = .confirmedOff
                next.latchedFault = LatchedFault(
                    kind: .repeatSensorJump,
                    reason: "Thermistor drop −9° after 2 auto-cycles",
                    delta: -9,
                    cyclesCompleted: SensorGuard.maxAutoCycles,
                    stopConfirmation: .confirmedOff
                )
                previewState = next
                safetyEventSequence += 1
                BettleHaptics.errorShake()
                return
            }

            next.phase = .cycling
            next.guardArming = .cycling
            previewState = next
            safetyEventSequence += 1
            BettleHaptics.warning()

            previewTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.6))
                guard let self, !Task.isCancelled, var resumed = self.previewState, resumed.phase == .cycling else { return }
                resumed.phase = .heating
                resumed.guardArming = .warmingGrace
                resumed.currentTemp = resumed.targetTemp - 1
                resumed.estimatedETASeconds = 8
                self.previewState = resumed

                try? await Task.sleep(for: .seconds(1.4))
                guard !Task.isCancelled, var held = self.previewState, held.phase == .heating else { return }
                held.currentTemp = held.targetTemp
                held.phase = .holding
                held.guardArming = .armed
                held.holdSecondsRemaining = 3598
                self.previewState = held
                BettleHaptics.success()
            }

        case .dryBoil:
            next.onBase = true
            next.currentTemp = nil
            next.phase = .dryBoil
            next.guardArming = .faulted
            next.estimatedFillMl = nil
            next.isLowWaterCaution = false
            next.estimatedETASeconds = nil
            next.lastGuardMessage = "Empty-pot climb (+2.1 °C/s)"
            next.stopConfirmation = .confirmedOff
            next.latchedFault = LatchedFault(
                kind: .dryBoil,
                reason: "Empty-pot climb (+2.1 °C/s)",
                delta: nil,
                cyclesCompleted: 0,
                stopConfirmation: .confirmedOff
            )
            previewHistory = []
            previewState = next
            safetyEventSequence += 1
            BettleHaptics.errorShake()

        case .holding:
            next.latchedFault = nil
            next.stopConfirmation = .none
            next.onBase = true
            next.currentTemp = next.targetTemp
            next.estimatedFillMl = 500
            next.lastMeasuredFillMl = 500
            next.estimatedETASeconds = 0
            next.holdSecondsRemaining = 3542
            next.phase = .holding
            next.guardArming = next.guardEnabled ? .armed : .disabled
            previewState = next
            BettleHaptics.success()
        }
    }
    #endif
}

// MARK: - CBCentralManagerDelegate (Strict Enrolled Identity + Generation Validation)

extension BettleBLE: CBCentralManagerDelegate {
    nonisolated public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let btState = central.state
        MainActor.assumeIsolated {
            if btState == .poweredOn {
                self.resolveBTContinuations(true)
                if self.isForeground || self.core.pendingIntent != .none || self.core.state.hasUnresolvedStop {
                    self.startFastConnect(timeoutSeconds: 7.0)
                }
            } else if btState == .poweredOff || btState == .unauthorized || btState == .unsupported {
                self.resolveBTContinuations(false)
                let eff = self.core.onBluetoothUnavailable()
                self.apply(eff)
            }
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, willRestoreState dict: [String : Any]) {
        let restored = MainQueueBox((dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]) ?? [])
        MainActor.assumeIsolated {
            if let p = restored.value.first(where: { self.core.matchesEnrolledPeripheral(uuid: $0.identifier.uuidString, name: $0.name) }) {
                self.peripheral = p
                p.delegate = self
                if p.state == .connected {
                    let eff = self.core.onConnected(peripheralID: p.identifier.uuidString, name: p.name, rssi: nil)
                    self.apply(eff)
                    p.discoverServices([self.serviceUUID])
                }
            }
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        let rssiVal = RSSI.intValue
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let pBox = MainQueueBox(peripheral)
        MainActor.assumeIsolated {
            let p = pBox.value
            let resolvedName = (p.name?.isEmpty == false ? p.name : nil) ?? advName
            guard self.core.matchesEnrolledPeripheral(uuid: p.identifier.uuidString, name: resolvedName) else { return }
            self.central.stopScan()
            self.cachedFallbackTask?.cancel()
            if rssiVal < 0 && rssiVal > -120 {
                self.liveState.lastRSSI = rssiVal
            }
            self.connectTo(p, discoveredName: resolvedName)
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let pBox = MainQueueBox(peripheral)
        MainActor.assumeIsolated {
            let p = pBox.value
            guard p.identifier == self.peripheral?.identifier else { return }
            self.cachedFallbackTask?.cancel()
            self.parser.reset()
            self.serialChar = nil
            p.delegate = self
            p.readRSSI()
            let eff = self.core.onConnected(peripheralID: p.identifier.uuidString, name: p.name, rssi: nil)
            self.apply(eff)
            p.discoverServices([self.serviceUUID])
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        MainActor.assumeIsolated {
            guard id == self.peripheral?.identifier else { return }
            self.peripheral = nil
            self.serialChar = nil
            let eff = self.core.onConnectFailedOrTimedOut()
            self.apply(eff)
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        let hadError = (error != nil)
        MainActor.assumeIsolated {
            guard id == self.peripheral?.identifier else { return }
            let connGen = self.core.connectionGeneration
            self.peripheral = nil
            self.serialChar = nil
            let eff = self.core.onDisconnected(connectionGen: connGen, hadError: hadError)
            self.apply(eff)
        }
    }
}

// MARK: - CBPeripheralDelegate (Strict Peripheral & Characteristic Ownership Checks)

extension BettleBLE: CBPeripheralDelegate {
    nonisolated public func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        let id = peripheral.identifier
        let val = RSSI.intValue
        let ok = (error == nil)
        MainActor.assumeIsolated {
            guard id == self.peripheral?.identifier, ok, val < 0 && val > -120 else { return }
            self.liveState.lastRSSI = val
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let pBox = MainQueueBox(peripheral)
        MainActor.assumeIsolated {
            let p = pBox.value
            guard p.identifier == self.peripheral?.identifier else { return }
            for s in p.services ?? [] where s.uuid == self.serviceUUID {
                p.discoverCharacteristics([self.charUUID], for: s)
            }
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let pBox = MainQueueBox(peripheral)
        let sBox = MainQueueBox(service)
        MainActor.assumeIsolated {
            let p = pBox.value
            guard p.identifier == self.peripheral?.identifier else { return }
            guard let char = sBox.value.characteristics?.first(where: { $0.uuid == self.charUUID }) else { return }
            self.serialChar = char
            p.setNotifyValue(true, for: char)
            let eff = self.core.onCharacteristicReady(connectionGen: self.core.connectionGeneration)
            self.apply(eff)
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let id = peripheral.identifier
        let uuid = characteristic.uuid
        let notifying = characteristic.isNotifying
        let ok = (error == nil)
        MainActor.assumeIsolated {
            guard ok, notifying, id == self.peripheral?.identifier, uuid == self.charUUID,
                  let p = self.peripheral, p.state == .connected,
                  let char = self.serialChar else { return }
            if !self.core.observedBaseOnCurrentLink {
                p.writeValue(BettleProtocol.identifyPacket, for: char, type: .withoutResponse)
            }
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let id = peripheral.identifier
        let uuid = characteristic.uuid
        let data = (error == nil) ? characteristic.value : nil
        MainActor.assumeIsolated {
            guard id == self.peripheral?.identifier, uuid == self.charUUID, let data, !data.isEmpty else { return }
            let events = self.parser.feed(data)
            let connGen = self.core.connectionGeneration
            for ev in events {
                #if DEBUG
                if case .power(true) = ev, self.isPreviewMode {
                    self.exitDebugPreview()
                    self.showNotice("Live kettle active. Exited preview.")
                }
                #endif
                let eff = self.core.onTelemetry(ev, connectionGen: connGen, now: self.now())
                self.apply(eff)
            }
        }
    }
}
