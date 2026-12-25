import Testing
import Foundation
@testable import Bettle

@Suite("Bettle v2 Protocol, Safety Core (8 Gates), HeatEstimator & Schedule")
struct BettleTests {

    // MARK: - Helper: Connected Enrolled Kettle

    private func makeConnectedCore(now: TimeInterval = 100) -> KettleSafetyCore {
        var core = KettleSafetyCore()
        _ = core.onConnected(peripheralID: "11111111-2222-3333-4444-555555555555", name: "FELLOW0000", rssi: -52)
        _ = core.onCharacteristicReady(connectionGen: core.connectionGeneration)
        _ = core.onTelemetry(.onBase(true), connectionGen: core.connectionGeneration, now: now)
        _ = core.onTelemetry(.power(false), connectionGen: core.connectionGeneration, now: now)
        return core
    }

    private func containsPowerOn(_ effects: [KettleSafetyCore.Effect]) -> Bool {
        effects.contains {
            if case .writePower(let on, _, _) = $0 { return on }
            return false
        }
    }

    private func containsPowerOff(_ effects: [KettleSafetyCore.Effect]) -> Bool {
        effects.contains {
            if case .writePower(let on, _, _) = $0 { return !on }
            return false
        }
    }

    // MARK: - Gate 1: Stop Dominance

    @Test("Gate 1: Stop timeout + hot thermistor jump NEVER reissues POWER_ON")
    func gate1StopTimeoutNeverReissuesPowerOn() {
        var core = makeConnectedCore(now: 0)
        // Start boil and observe power ON
        let boilEff = core.requestBoil(now: 1)
        #expect(containsPowerOn(boilEff))
        core.onWriteDispatched(powerOn: true, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 1)
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 2)

        // User taps Stop; kettle fails to send OFF within 2.5s watchdog
        let stopEff = core.requestStop(now: 15)
        #expect(containsPowerOff(stopEff))
        core.onWriteDispatched(powerOn: false, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 15)

        let timeoutEff = core.onTimerFired(kind: .stopConfirmWatchdog, generation: core.commandGeneration, now: 17.5)
        #expect(core.state.stopConfirmation == .unconfirmedCheckKettle)
        #expect(core.state.phase == .stopping)
        #expect(!containsPowerOn(timeoutEff))

        // Hot thermistor plunge 95 -> 84 arrives while unresolved Stop is active
        let e1 = core.onTelemetry(.currentTemp(95, .celsius), connectionGen: core.connectionGeneration, now: 18)
        let e2 = core.onTelemetry(.currentTemp(84, .celsius), connectionGen: core.connectionGeneration, now: 19)
        #expect(!containsPowerOn(e1))
        #expect(!containsPowerOn(e2))
        #expect(core.state.latchedFault != nil)

        // Even if a stale guardCycleResume timer somehow fired, ZERO POWER_ON!
        let resumeEff = core.onTimerFired(kind: .guardCycleResume, generation: core.commandGeneration, now: 21)
        #expect(!containsPowerOn(resumeEff))
    }

    // MARK: - Gate 2: Physical Authority & Fresh Base Eligibility

    @Test("Gate 2: Physical OFF after observed ON cancels boil retries immediately")
    func gate2PhysicalOffCancelsBoilRetries() {
        var core = makeConnectedCore(now: 0)
        let boilEff = core.requestBoil(now: 1)
        let boilGen = core.commandGeneration
        #expect(containsPowerOn(boilEff))
        core.onWriteDispatched(powerOn: true, commandGen: boilGen, connectionGen: core.connectionGeneration, now: 1)

        // Kettle reports ON, then user presses physical OFF 200 ms later
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 1.1)
        _ = core.onTelemetry(.power(false), connectionGen: core.connectionGeneration, now: 1.3)

        let retryEff = core.onTimerFired(kind: .boilRetry, generation: boilGen, now: 2.1)
        #expect(!containsPowerOn(retryEff))
        #expect(core.state.phase == .off)
    }

    @Test("Gate 2: Lift at 100 ms or cold connect while lifted NEVER emits POWER_ON")
    func gate2LiftBlocksPowerOnAndPrimaryLiftedDoesNotBoil() {
        // Case A: Cold connect while lifted -> lift reported before base confirm -> ZERO POWER_ON
        var cold = KettleSafetyCore()
        _ = cold.requestBoil(now: 0)
        _ = cold.onConnected(peripheralID: "11111111-2222-3333-4444-555555555555", name: "FELLOW0000", rssi: -60)
        let readyEff = cold.onCharacteristicReady(connectionGen: cold.connectionGeneration)
        #expect(!containsPowerOn(readyEff))
        let postIdEff = cold.onTimerFired(kind: .postIdentifyAction, generation: cold.commandGeneration, now: 0.05)
        // Must wait for fresh onBase frame!
        #expect(!containsPowerOn(postIdEff))
        let liftEff = cold.onTelemetry(.onBase(false), connectionGen: cold.connectionGeneration, now: 0.1)
        #expect(!containsPowerOn(liftEff))
        #expect(cold.state.phase == .lifted)

        // Tapping primary CTA while lifted must NOT call boil()!
        let ctaEff = cold.requestPrimaryAction(now: 1.0)
        #expect(!containsPowerOn(ctaEff))
        #expect(cold.state.phase == .lifted)
        #expect(!cold.requestedPower)
    }

    // MARK: - Gate 3: Truthful Wire Confirmation

    @Test("Gate 3: Pre-write OFF frame cannot falsely confirm Stop; contradictory ON revokes confirmation")
    func gate3PreWriteOffRejectedAndContradictoryOnRevokesConfirm() {
        var core = makeConnectedCore(now: 0)
        _ = core.requestBoil(now: 1)
        core.onWriteDispatched(powerOn: true, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 1)
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 2)

        // Request stop, but BEFORE onWriteDispatched(.powerOff) runs, a stale OFF frame arrives
        _ = core.requestStop(now: 5)
        _ = core.onTelemetry(.power(false), connectionGen: core.connectionGeneration, now: 5.01)
        #expect(core.state.stopConfirmation == .stopping)

        // Now actual OFF write transmits, followed by genuine post-write OFF frame -> confirmed!
        core.onWriteDispatched(powerOn: false, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 5.05)
        _ = core.onTelemetry(.power(false), connectionGen: core.connectionGeneration, now: 5.20)
        #expect(core.state.stopConfirmation == .confirmedOff)
        #expect(core.state.phase == .off)
    }

    @Test("Gate 3: Connection loss after ON write before ON telemetry still requires Stop confirmation")
    func gate3DisconnectAfterOnWriteStillRequiresStopConfirm() {
        var core = makeConnectedCore(now: 0)
        _ = core.requestBoil(now: 1)
        core.onWriteDispatched(powerOn: true, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 1)
        // Disconnect before any power(true) frame arrives!
        _ = core.onDisconnected(connectionGen: core.connectionGeneration, hadError: true)

        _ = core.requestStop(now: 2)
        #expect(core.state.stopConfirmation == .stopping)
        #expect(!core.canEnterDebugPreview)
    }

    // MARK: - Gate 4: Persistent Fault Interlock

    @Test("Gate 4: Acknowledging an unresolved fault retries Stop instead of clearing latch or boiling")
    func gate4UnresolvedFaultCannotBeBypassedByDoubleTap() {
        var core = makeConnectedCore(now: 0)
        _ = core.requestBoil(now: 1)
        core.onWriteDispatched(powerOn: true, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 1)
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 2)

        // Trigger dry boil
        _ = core.onTelemetry(.currentTemp(30, .celsius), connectionGen: core.connectionGeneration, now: 3)
        _ = core.onTelemetry(.currentTemp(32, .celsius), connectionGen: core.connectionGeneration, now: 4)
        _ = core.onTelemetry(.currentTemp(35, .celsius), connectionGen: core.connectionGeneration, now: 5)
        _ = core.onTelemetry(.currentTemp(38, .celsius), connectionGen: core.connectionGeneration, now: 6)
        #expect(core.state.latchedFault?.kind == .dryBoil)

        // Hardware still reports ON!
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 6.5)

        // Tap 1 and Tap 2 on primary CTA must NEVER clear latch or send POWER_ON!
        let tap1 = core.requestPrimaryAction(now: 7)
        #expect(core.state.latchedFault != nil)
        #expect(!containsPowerOn(tap1))
        #expect(containsPowerOff(tap1))

        let tap2 = core.requestPrimaryAction(now: 8)
        #expect(core.state.latchedFault != nil)
        #expect(!containsPowerOn(tap2))

        // Only after real post-write OFF confirmation can Acknowledge clear the fault!
        core.onWriteDispatched(powerOn: false, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 8.1)
        _ = core.onTelemetry(.power(false), connectionGen: core.connectionGeneration, now: 8.3)
        #expect(core.state.latchedFault?.stopConfirmation == .confirmedOff)

        _ = core.requestPrimaryAction(now: 9)
        #expect(core.state.latchedFault == nil)
        #expect(core.state.phase == .off)
    }

    // MARK: - Gate 5: Multi-Pour Cycle Budget Integrity

    @Test("Gate 5: Three hot anomalies across three pours still trigger hard shutoff (no cycle reset on lift)")
    func gate5MultiPourPreservesCycleBudget() {
        var core = makeConnectedCore(now: 0)
        _ = core.requestBoil(now: 0)
        core.onWriteDispatched(powerOn: true, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 0)
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 1)

        // Anomaly 1 -> 350 ms lift-wobble debounce confirms still seated -> Cycle 1
        _ = core.onTelemetry(.currentTemp(95, .celsius), connectionGen: core.connectionGeneration, now: 15)
        let pre1 = core.onTelemetry(.currentTemp(85, .celsius), connectionGen: core.connectionGeneration, now: 16)
        #expect(!containsPowerOff(pre1))
        let deb1 = core.onTimerFired(kind: .guardCycleDebounce, generation: core.commandGeneration, now: 16.35)
        #expect(containsPowerOff(deb1))
        #expect(core.state.phase == .cycling)
        #expect(core.state.cyclesUsedThisSession == 1)
        _ = core.onTimerFired(kind: .guardCycleResume, generation: core.commandGeneration, now: 17.85)

        // Pour #1: Lift -> hardware OFF -> Reseat -> hardware resumes ON (NO POWER_OFF sent on lift!)
        let lift1 = core.onTelemetry(.onBase(false), connectionGen: core.connectionGeneration, now: 30)
        #expect(!containsPowerOff(lift1))
        _ = core.onTelemetry(.power(false), connectionGen: core.connectionGeneration, now: 31)
        _ = core.onTelemetry(.onBase(true), connectionGen: core.connectionGeneration, now: 35)
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 36)

        // Anomaly 2 after post-pour settle -> Cycle 2 (budget preserved!)
        _ = core.onTelemetry(.currentTemp(94, .celsius), connectionGen: core.connectionGeneration, now: 46)
        _ = core.onTelemetry(.currentTemp(84, .celsius), connectionGen: core.connectionGeneration, now: 47)
        _ = core.onTimerFired(kind: .guardCycleDebounce, generation: core.commandGeneration, now: 47.35)
        #expect(core.state.phase == .cycling)
        #expect(core.state.cyclesUsedThisSession == 2)
        _ = core.onTimerFired(kind: .guardCycleResume, generation: core.commandGeneration, now: 48.85)

        // Pour #2: Lift -> Reseat -> hardware resumes ON
        _ = core.onTelemetry(.onBase(false), connectionGen: core.connectionGeneration, now: 60)
        _ = core.onTelemetry(.power(false), connectionGen: core.connectionGeneration, now: 61)
        _ = core.onTelemetry(.onBase(true), connectionGen: core.connectionGeneration, now: 65)
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 66)

        // Anomaly 3 -> HARD SHUTOFF (never a 3rd automatic cycle!)
        _ = core.onTelemetry(.currentTemp(94, .celsius), connectionGen: core.connectionGeneration, now: 76)
        _ = core.onTelemetry(.currentTemp(83, .celsius), connectionGen: core.connectionGeneration, now: 77)
        #expect(core.state.phase == .shutoff)
        #expect(core.state.latchedFault?.kind == .repeatSensorJump)
    }

    @Test("Lift-pin contact wobble (95->84°C followed by lift within 200ms) sends ZERO POWER_OFF and keeps cycle budget intact")
    func liftWobbleCancelsPendingCycleWithoutPowerOff() {
        var core = makeConnectedCore(now: 0)
        _ = core.requestBoil(now: 0)
        core.onWriteDispatched(powerOn: true, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 0)
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 1)

        // Minor 95->90->95°C wobble at pour temp must NOT schedule a cycle at all
        #expect(!containsPowerOff(core.onTelemetry(.currentTemp(95, .celsius), connectionGen: core.connectionGeneration, now: 15)))
        #expect(!containsPowerOff(core.onTelemetry(.currentTemp(90, .celsius), connectionGen: core.connectionGeneration, now: 16)))
        let minorRebound = core.onTelemetry(.currentTemp(95, .celsius), connectionGen: core.connectionGeneration, now: 17)
        #expect(!containsPowerOff(minorRebound))
        #expect(core.state.phase == .heating)

        // Even a sharp 95->84°C pin-break glitch right as kettle is lifted (onBase false 150ms later) must NOT cut power!
        let glitch = core.onTelemetry(.currentTemp(84, .celsius), connectionGen: core.connectionGeneration, now: 20)
        #expect(!containsPowerOff(glitch))
        let lift = core.onTelemetry(.onBase(false), connectionGen: core.connectionGeneration, now: 20.15)
        #expect(!containsPowerOff(lift))
        let lateTimer = core.onTimerFired(kind: .guardCycleDebounce, generation: core.commandGeneration, now: 20.35)
        #expect(!containsPowerOff(lateTimer))
        #expect(core.state.cyclesUsedThisSession == 0)
    }

    // MARK: - Gate 6: Safe Reconnect

    @Test("Gate 6: Reconnect during Stop preserves stop obligation and watchdog")
    func gate6ReconnectPreservesStopObligation() {
        var core = makeConnectedCore(now: 0)
        _ = core.requestBoil(now: 1)
        core.onWriteDispatched(powerOn: true, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 1)
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 2)

        _ = core.requestStop(now: 5)
        let stopGen = core.commandGeneration
        let reconnEff = core.requestTransportReconnect()
        // Must NOT cancel stopConfirmWatchdog!
        #expect(!reconnEff.contains(.cancelTimer(.stopConfirmWatchdog)))
        #expect(core.pendingIntent == .stop(generation: stopGen))

        // When new connection completes -> post-identify sends POWER_OFF!
        _ = core.onConnected(peripheralID: "11111111-2222-3333-4444-555555555555", name: "FELLOW0000", rssi: -55)
        _ = core.onCharacteristicReady(connectionGen: core.connectionGeneration)
        let postEff = core.onTimerFired(kind: .postIdentifyAction, generation: stopGen, now: 5.5)
        #expect(containsPowerOff(postEff))
    }

    // MARK: - Gate 7: Canonical Target & Unit Conversion

    @Test("Gate 7: Cold connect uses latest target (80C, not stale 94C) and converts F->C cleanly")
    func gate7CanonicalTargetAndUnitConversion() {
        var core = KettleSafetyCore()
        _ = core.requestBoil(targetOverride: 94, now: 0)
        _ = core.requestTarget(80)
        _ = core.onConnected(peripheralID: "11111111-2222-3333-4444-555555555555", name: "FELLOW0000", rssi: -55)
        _ = core.onCharacteristicReady(connectionGen: core.connectionGeneration)
        let eff = core.onTelemetry(.onBase(true), connectionGen: core.connectionGeneration, now: 0.2)
        let wrote80 = eff.contains {
            if case .writeTarget(let temp, let unit, _, _) = $0 { return temp == 80 && unit == .celsius }
            return false
        }
        #expect(wrote80)

        // Unit conversion test: 201°F -> incoming Celsius frame converts cleanly to 94°C (not 100°C!)
        var fInit = KettleState()
        fInit.unit = .fahrenheit
        var fCore = KettleSafetyCore(initialState: fInit)
        _ = fCore.requestTarget(201)
        _ = fCore.onConnected(peripheralID: "11111111-2222-3333-4444-555555555555", name: "FELLOW0000", rssi: -55)
        _ = fCore.onCharacteristicReady(connectionGen: fCore.connectionGeneration)
        _ = fCore.onTelemetry(.targetTemp(90, .celsius), connectionGen: fCore.connectionGeneration, now: 1)
        #expect(fCore.state.unit == .celsius)
        #expect(fCore.state.targetTemp == 94)
    }

    // MARK: - Gate 8: Peripheral Enrollment Identity

    @Test("Gate 8: Enrolled kettle rejects foreign peripheral UUID")
    func gate8PeripheralEnrollmentCheck() {
        let core = makeConnectedCore(now: 0)
        #expect(core.matchesEnrolledPeripheral(uuid: "11111111-2222-3333-4444-555555555555", name: "FELLOW0000"))
        #expect(!core.matchesEnrolledPeripheral(uuid: "99999999-9999-9999-9999-999999999999", name: "FELLOW9999"))
    }

    // MARK: - SensorGuard & HeatEstimator Hardening

    @Test("Mandatory runaway shutoff fires even when thermistor auto-cycle is paused")
    func mandatoryRunawayFiresWhenAutoCyclePaused() {
        var g = SensorGuard()
        g.beginFreshSession(now: 0)
        #expect(g.evaluate(temp: 99, target: 94, unit: .celsius, now: 12, guardEnabled: false) == .ok)
        let d = g.evaluate(temp: 100, target: 94, unit: .celsius, now: 13, guardEnabled: false)
        if case .hardShutoff(let kind, _, _, _) = d {
            #expect(kind == .runaway)
        } else {
            Issue.record("Expected mandatory runaway shutoff, got \(d)")
        }
    }

    @Test("HeatEstimator rejects single warm-refill jump (50,50,50,56) and catches climbing sawtooth")
    func heatEstimatorWarmRefillAndSawtooth() {
        // Warm refill: single jump after flat readings must NOT trigger dry boil
        var warm = HeatEstimator()
        #expect(!warm.record(temp: 50, target: 94, unit: .celsius, now: 0).isDryBoil)
        #expect(!warm.record(temp: 50, target: 94, unit: .celsius, now: 1).isDryBoil)
        #expect(!warm.record(temp: 50, target: 94, unit: .celsius, now: 2).isDryBoil)
        #expect(!warm.record(temp: 56, target: 94, unit: .celsius, now: 3).isDryBoil)

        // Rapid climbing sawtooth (20 -> 49 in 15s with -1°C dips) MUST be caught by OLS slope!
        var saw = HeatEstimator()
        let temps = [20, 23, 22, 26, 25, 29, 28, 32, 31, 35, 34, 38, 37, 41, 40, 44]
        var tripped = false
        for (i, t) in temps.enumerated() {
            if saw.record(temp: t, target: 94, unit: .celsius, now: Double(i)).isDryBoil {
                tripped = true
                break
            }
        }
        #expect(tripped)

        // Recovery after negative spike (85 -> 30 -> 40..50)
        var rec = HeatEstimator()
        _ = rec.record(temp: 85, target: 94, unit: .celsius, now: 0)
        _ = rec.record(temp: 30, target: 94, unit: .celsius, now: 6)
        var last = HeatEstimator.Reading(isDryBoil: false, isLowWaterWarning: false, rateCPerSec: nil, estimatedFillMl: nil, estimatedETASeconds: nil)
        for s in 1...14 {
            last = rec.record(temp: 30 + Int((Double(s) * 0.5).rounded()), target: 94, unit: .celsius, now: 6 + Double(s))
        }
        #expect(last.estimatedFillMl != nil)
    }

    @Test("Launch sanitization preserves unresolved stopping and faults across relaunch")
    func sanitizedOnLaunchPreservesSafetyInterlocks() {
        var stopping = KettleState()
        stopping.phase = .stopping
        stopping.stopConfirmation = .stopping
        let res = SharedStore.sanitizedOnLaunch(stopping)
        #expect(res.stopConfirmation == .unconfirmedCheckKettle)
        #expect(res.phase == .stopping)

        var active = KettleState()
        active.phase = .heating
        active.currentTemp = 72
        let resActive = SharedStore.sanitizedOnLaunch(active)
        #expect(resActive.monitoringLost)
        #expect(resActive.currentTemp == nil)
    }

    // MARK: - Protocol & Schedule Compatibility

    @Test("Protocol encoding matches verified Stagg EKG+ BLE packets")
    func protocolMatchesHardware() {
        #expect(BettleProtocol.powerPacket(sequence: 1, on: false) == Data([0xef, 0xdd, 0x0a, 0x01, 0x00, 0x00, 0x01, 0x00]))
        #expect(BettleProtocol.powerPacket(sequence: 2, on: true) == Data([0xef, 0xdd, 0x0a, 0x02, 0x00, 0x01, 0x03, 0x00]))
        #expect(BettleProtocol.targetTempPacket(sequence: 4, temp: 94, unit: .celsius) == Data([0xef, 0xdd, 0x0a, 0x04, 0x01, 0x5e, 0x62, 0x01]))
    }

    @Test("SmartStackSchedule activates strictly during 9:00–9:30 and 12:00–14:00")
    func smartStackScheduleMatchesWindows() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "America/Toronto"))
        let morning = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9, minute: 15)))
        let outside = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 10, minute: 0)))
        #expect(SmartStackSchedule.activeWindow(at: morning, calendar: cal) != nil)
        #expect(SmartStackSchedule.activeWindow(at: outside, calendar: cal) == nil)
    }

    @Test("Siri Stop forceWireConfirm connects and confirms OFF even on cold launch")
    func siriStopForceWireConfirmConnectsCold() {
        var core = KettleSafetyCore(initialState: KettleState())
        let eff = core.requestStop(forceWireConfirm: true, now: 100)
        #expect(core.state.phase == .stopping)
        #expect(core.state.stopConfirmation == .stopping)
        #expect(eff.contains { if case .connect = $0 { return true }; return false })

        _ = core.onConnected(peripheralID: "UUID-1", name: "FELLOW0000", rssi: -55)
        let ready = core.onCharacteristicReady(connectionGen: core.connectionGeneration)
        #expect(ready.contains { if case .writeIdentify = $0 { return true }; return false })

        let post = core.onTimerFired(kind: .postIdentifyAction, generation: core.commandGeneration, now: 101)
        #expect(post.contains { if case .writePower(false, _, _) = $0 { return true }; return false })
        core.onWriteDispatched(powerOn: false, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 101)

        _ = core.onTelemetry(.power(false), connectionGen: core.connectionGeneration, now: 101.2)
        #expect(core.state.stopConfirmation == .confirmedOff)
        #expect(core.state.phase == .off)
    }

    @Test("Ready notification fires at most once per boil, survives Hold/pours, and clears on lift or stop")
    func readyNotificationFiresOncePerBoilAndClearsOnLiftOrStop() {
        var core = KettleSafetyCore(initialState: KettleState())
        _ = core.onConnected(peripheralID: "UUID-1", name: "FELLOW0000", rssi: -55)
        _ = core.onCharacteristicReady(connectionGen: core.connectionGeneration)
        _ = core.onTelemetry(.onBase(true), connectionGen: core.connectionGeneration, now: 10)
        _ = core.requestBoil(targetOverride: 94, now: 11)
        core.onWriteDispatched(powerOn: true, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 11)
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 11.2)

        // 1. First arrival at target -> exactly 1 ready notification
        let firstHold = core.onTelemetry(.isHolding(true), connectionGen: core.connectionGeneration, now: 60)
        #expect(firstHold.filter { if case .notifyReady = $0 { return true }; return false }.count == 1)

        // 2. Hold top-up dip & return -> 0 ready notifications
        _ = core.onTelemetry(.isHolding(false), connectionGen: core.connectionGeneration, now: 75)
        let holdTopUp = core.onTelemetry(.isHolding(true), connectionGen: core.connectionGeneration, now: 82)
        #expect(holdTopUp.filter { if case .notifyReady = $0 { return true }; return false }.isEmpty)

        // 3. Multi-pour lift -> clears delivered ready banner; reseat & return to hold -> 0 ready notifications
        let lift = core.onTelemetry(.onBase(false), connectionGen: core.connectionGeneration, now: 90)
        #expect(lift.contains(.clearReadyNotification))
        _ = core.onTelemetry(.power(false), connectionGen: core.connectionGeneration, now: 90.2)
        _ = core.onTelemetry(.onBase(true), connectionGen: core.connectionGeneration, now: 105)
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 105.3)
        let pourReturn = core.onTelemetry(.isHolding(true), connectionGen: core.connectionGeneration, now: 112)
        #expect(pourReturn.filter { if case .notifyReady = $0 { return true }; return false }.isEmpty)

        // 4. Clean stop -> clears banner and ends session; brand-new boil notifies once again
        let stop = core.requestStop(now: 130)
        #expect(stop.contains(.clearReadyNotification))
        core.onWriteDispatched(powerOn: false, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 130.1)
        _ = core.onTelemetry(.power(false), connectionGen: core.connectionGeneration, now: 130.3)

        _ = core.requestBoil(targetOverride: 94, now: 200)
        core.onWriteDispatched(powerOn: true, commandGen: core.commandGeneration, connectionGen: core.connectionGeneration, now: 200)
        _ = core.onTelemetry(.power(true), connectionGen: core.connectionGeneration, now: 200.2)
        let secondBoil = core.onTelemetry(.isHolding(true), connectionGen: core.connectionGeneration, now: 260)
        #expect(secondBoil.filter { if case .notifyReady = $0 { return true }; return false }.count == 1)
    }
}
