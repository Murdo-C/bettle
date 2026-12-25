import Foundation
@preconcurrency import CoreBluetooth
import Observation
import WidgetKit
import WatchKit
import OSLog

private struct WatchMainBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Direct CoreBluetooth controller on Apple Watch (`1820` / `2A80`)
/// sharing the EXACT SAME `KettleSafetyCore` state machine as the iPhone app:
/// - Stop dominance, fresh base verification, confirmed stop, latched faults,
///   multi-pour lift-resume (no `OFF_ON_LIFT`!), canonical target versioning, and enrolled ID binding.
@MainActor
@Observable
final class WatchBettleBLE: NSObject {
    static let shared = WatchBettleBLE()

    private(set) var state: KettleState
    private(set) var isConnected: Bool = false

    private var core: KettleSafetyCore
    private let logger = Logger(subsystem: "\(SharedStore.baseBundleID).watch", category: "BLE")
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
    private var crownDebounceTask: Task<Void, Never>?
    private var lastReloadAt: Date = .distantPast

    private override init() {
        let initial = SharedStore.load()
        self.core = KettleSafetyCore(initialState: initial)
        self.state = initial
        super.init()
        self.central = CBCentralManager(delegate: self, queue: nil)
    }

    func setActive(_ active: Bool) {
        if active {
            warmConnect()
        } else if !core.state.phase.isActive && !core.state.hasUnresolvedStop, let p = peripheral {
            central.cancelPeripheralConnection(p)
        }
    }

    func warmConnect() {
        guard central.state == .poweredOn else { return }
        if isConnected && peripheral?.state == .connected && serialChar != nil && core.hasIdentifiedOnCurrentLink {
            return
        }
        if peripheral?.state == .connecting { return }
        startFastConnect(timeoutSeconds: 6.5)
    }

    func primaryAction() {
        let effects = core.requestPrimaryAction(now: now())
        apply(effects)
    }

    func setTargetFromCrown(_ temp: Int) {
        let clamped = max(state.unit.minTarget, min(state.unit.maxTarget, temp))
        guard clamped != state.targetTemp else { return }
        state.targetTemp = clamped

        crownDebounceTask?.cancel()
        crownDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard let self, !Task.isCancelled else { return }
            let eff = self.core.requestTarget(clamped)
            self.apply(eff)
        }
    }

    // MARK: - Effect Execution

    private func apply(_ effects: [KettleSafetyCore.Effect]) {
        state = core.state
        isConnected = core.isConnected
        var shouldPersist = false
        var forceWidget = false

        for effect in effects {
            switch effect {
            case .connect(let timeout):
                if central.state == .poweredOn {
                    startFastConnect(timeoutSeconds: timeout)
                } else {
                    apply(core.onBluetoothUnavailable())
                    return
                }

            case .disconnectAndReconnect:
                central.stopScan()
                cachedFallbackTask?.cancel()
                reconnectDelayTask?.cancel()
                if let p = peripheral { central.cancelPeripheralConnection(p) }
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
                p.writeValue(BettleProtocol.powerPacket(sequence: nextSeq(), on: on), for: char, type: .withoutResponse)
                core.onWriteDispatched(powerOn: on, commandGen: cmdGen, connectionGen: connGen, now: now())
                state = core.state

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
                    self.apply(self.core.onTimerFired(kind: kind, generation: gen, now: self.now()))
                }

            case .cancelTimer(let kind):
                timers[kind]?.cancel()
                timers[kind] = nil

            case .haptic(let kind):
                switch kind {
                case .primary: WKInterfaceDevice.current().play(.start)
                case .softTick: WKInterfaceDevice.current().play(.click)
                case .success: WKInterfaceDevice.current().play(.success)
                case .warning: WKInterfaceDevice.current().play(.notification)
                case .error: WKInterfaceDevice.current().play(.failure)
                }

            case .notifyReady, .clearReadyNotification, .notifyFault, .safetyEventTriggered, .showToast:
                break

            case .persist(let force):
                shouldPersist = true
                if force { forceWidget = true }
            }
        }

        if shouldPersist {
            persistAndSync(forceWidget: forceWidget)
        }
    }

    private func startFastConnect(timeoutSeconds: TimeInterval) {
        guard central.state == .poweredOn else { return }
        cachedFallbackTask?.cancel()

        let already = central.retrieveConnectedPeripherals(withServices: [serviceUUID])
        if let enrolled = already.first(where: { core.matchesEnrolledPeripheral(uuid: $0.identifier.uuidString, name: $0.name) }) {
            connectTo(enrolled)
            return
        }

        central.scanForPeripherals(withServices: [serviceUUID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])

        if let idStr = core.state.cachedPeripheralID, let uuid = UUID(uuidString: idStr) {
            cachedFallbackTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard let self, !Task.isCancelled, !self.isConnected, self.peripheral == nil else { return }
                if let cached = self.central.retrievePeripherals(withIdentifiers: [uuid]).first {
                    self.connectTo(cached)
                }
            }
        }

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
                self.apply(self.core.onTimerFired(kind: .connectTimeout, generation: gen, now: self.now()))
            }
        }
    }

    private func connectTo(_ target: CBPeripheral, discoveredName: String? = nil) {
        let resolvedName = (target.name?.isEmpty == false ? target.name : nil) ?? discoveredName
        guard core.matchesEnrolledPeripheral(uuid: target.identifier.uuidString, name: resolvedName) else { return }
        if peripheral?.identifier == target.identifier && target.state == .connecting { return }
        peripheral = target
        target.delegate = self

        if target.state == .connected {
            apply(core.onConnected(peripheralID: target.identifier.uuidString, name: resolvedName, rssi: nil))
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

    private func nextSeq() -> UInt8 {
        let s = sequence
        sequence &+= 1
        return s
    }

    private func now() -> TimeInterval {
        Date().timeIntervalSince1970
    }

    private func persistAndSync(forceWidget: Bool) {
        var snap = state
        snap.lastUpdated = Date()
        SharedStore.save(snap)
        if forceWidget || Date().timeIntervalSince(lastReloadAt) >= 12.0 {
            lastReloadAt = Date()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

extension WatchBettleBLE: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let st = central.state
        MainActor.assumeIsolated {
            if st == .poweredOn {
                self.startFastConnect(timeoutSeconds: 6.5)
            } else if st == .poweredOff || st == .unauthorized || st == .unsupported {
                self.apply(self.core.onBluetoothUnavailable())
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        let pBox = WatchMainBox(peripheral)
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        MainActor.assumeIsolated {
            let p = pBox.value
            let resolvedName = (p.name?.isEmpty == false ? p.name : nil) ?? advName
            guard self.core.matchesEnrolledPeripheral(uuid: p.identifier.uuidString, name: resolvedName) else { return }
            self.central.stopScan()
            self.cachedFallbackTask?.cancel()
            self.connectTo(p, discoveredName: resolvedName)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let pBox = WatchMainBox(peripheral)
        MainActor.assumeIsolated {
            let p = pBox.value
            guard p.identifier == self.peripheral?.identifier else { return }
            self.cachedFallbackTask?.cancel()
            self.parser.reset()
            self.serialChar = nil
            p.delegate = self
            self.apply(self.core.onConnected(peripheralID: p.identifier.uuidString, name: p.name, rssi: nil))
            p.discoverServices([self.serviceUUID])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        MainActor.assumeIsolated {
            guard id == self.peripheral?.identifier else { return }
            self.peripheral = nil
            self.serialChar = nil
            self.apply(self.core.onConnectFailedOrTimedOut())
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        let hadErr = (error != nil)
        MainActor.assumeIsolated {
            guard id == self.peripheral?.identifier else { return }
            let connGen = self.core.connectionGeneration
            self.peripheral = nil
            self.serialChar = nil
            self.apply(self.core.onDisconnected(connectionGen: connGen, hadError: hadErr))
        }
    }
}

extension WatchBettleBLE: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let pBox = WatchMainBox(peripheral)
        MainActor.assumeIsolated {
            let p = pBox.value
            guard p.identifier == self.peripheral?.identifier else { return }
            for s in p.services ?? [] where s.uuid == self.serviceUUID {
                p.discoverCharacteristics([self.charUUID], for: s)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let pBox = WatchMainBox(peripheral)
        let sBox = WatchMainBox(service)
        MainActor.assumeIsolated {
            let p = pBox.value
            guard p.identifier == self.peripheral?.identifier else { return }
            guard let char = sBox.value.characteristics?.first(where: { $0.uuid == self.charUUID }) else { return }
            self.serialChar = char
            p.setNotifyValue(true, for: char)
            self.apply(self.core.onCharacteristicReady(connectionGen: self.core.connectionGeneration))
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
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

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let id = peripheral.identifier
        let uuid = characteristic.uuid
        let data = (error == nil) ? characteristic.value : nil
        MainActor.assumeIsolated {
            guard id == self.peripheral?.identifier, uuid == self.charUUID, let data, !data.isEmpty else { return }
            let events = self.parser.feed(data)
            let connGen = self.core.connectionGeneration
            for ev in events {
                self.apply(self.core.onTelemetry(ev, connectionGen: connGen, now: self.now()))
            }
        }
    }
}
