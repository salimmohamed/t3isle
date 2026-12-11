import Observation
import XCTest
@testable import T3IsleCore

@MainActor
final class HUDReplacementSwitchTests: XCTestCase {
    private func makeRig() -> Rig {
        let rig = Rig()
        addTeardownBlock { @MainActor in await rig.release() }
        return rig
    }

    func testUncheckedBeforeTheFirstRead() {
        let rig = makeRig()
        XCTAssertEqual(rig.hudSwitch.guidance, .unchecked)
        XCTAssertFalse(rig.hudSwitch.guidance.showsReAddHint)
    }

    func testGuidanceFollowsTheNewestRead() async {
        let rig = makeRig()
        let expected: [(AccessibilityRead, AccessibilityGuidance, Bool)] = [
            (.denied, .denied, true),
            (.unreachable, .unreachable, false),
            (.trusted, .trusted, false),
            (.denied, .denied, true),
        ]
        for (number, (read, guidance, showsHint)) in zip(1..., expected) {
            await rig.check(number, read)
            XCTAssertEqual(rig.hudSwitch.guidance, guidance)
            XCTAssertEqual(rig.hudSwitch.guidance.showsReAddHint, showsHint)
        }
    }

    func testGrantedMapsToTrustedOrDenied() {
        XCTAssertEqual(AccessibilityRead(granted: true), .trusted)
        XCTAssertEqual(AccessibilityRead(granted: false), .denied)
    }

    func testUnreachableNoticeOffersNoRequest() {
        XCTAssertFalse(AccessibilityGuidance.unreachable.offersRequest)
        XCTAssertTrue(AccessibilityGuidance.denied.offersRequest)
        XCTAssertTrue(AccessibilityGuidance.unchecked.offersRequest)
    }

    func testAnOlderReadThatAnswersLastIsDropped() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .trusted)
        rig.hudSwitch.check()
        rig.hudSwitch.check()

        await rig.answer(3, .trusted)
        await rig.answer(2, .denied)

        XCTAssertEqual(rig.hudSwitch.guidance, .trusted)
        XCTAssertEqual(rig.outputs, [.startInterceptor])
    }

    func testEachReadCarriesTheTicketItGotWhenItStarted() async {
        let rig = makeRig()
        rig.hudSwitch.check()
        rig.hudSwitch.check()
        rig.hudSwitch.check()
        await rig.trust.arrived(3)
        guard rig.trust.tickets == [1, 2, 3] else {
            return XCTFail("The reader got tickets \(rig.trust.tickets)")
        }

        await rig.answer(3, .trusted)
        await rig.answer(1, .denied)
        await rig.answer(2, .unreachable)
        XCTAssertEqual(rig.hudSwitch.guidance, .trusted)
    }

    func testAnotherUnreachableReadLeavesTheArmedRetryAlone() async {
        let rig = makeRig()
        rig.hudSwitch.hudPane(isOpen: true)
        await rig.answer(1, .unreachable)
        XCTAssertEqual(rig.hudSwitch.nextRetry, rig.clock.now + 1)

        await rig.check(2, .unreachable)
        await rig.check(3, .unreachable)

        XCTAssertEqual(rig.hudSwitch.nextRetry, rig.clock.now + 1)
    }

    func testTheSameReadAgainLeavesGuidanceObserversAlone() async {
        let rig = makeRig()
        await rig.check(1, .trusted)
        let changed = Flag()
        withObservationTracking {
            _ = rig.hudSwitch.guidance
        } onChange: {
            changed.raise()
        }

        await rig.check(2, .trusted)
        XCTAssertFalse(changed.isRaised)

        await rig.check(3, .denied)
        XCTAssertTrue(changed.isRaised)
    }

    func testSwitchingOnWhileTrustedStartsTheInterceptor() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .trusted)
        XCTAssertEqual(rig.outputs, [.startInterceptor])
    }

    func testSwitchingOnWhileDeniedRequestsAccessAndTurnsOff() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .denied)
        XCTAssertEqual(rig.outputs, [.requestAccess, .turnOff])
    }

    func testSwitchingOnWhileUnreachableKeepsTheSavedSwitch() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .unreachable)
        XCTAssertEqual(rig.outputs, [])
        XCTAssertEqual(rig.hudSwitch.nextRetry, rig.clock.now + 1)
    }

    func testSwitchingOnDecidesOnTheNewestRead() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.check(2, .trusted)
        XCTAssertEqual(rig.outputs, [])

        await rig.answer(1, .denied)

        XCTAssertEqual(rig.outputs, [.startInterceptor])
        XCTAssertEqual(rig.hudSwitch.guidance, .trusted)
    }

    func testATrustChangeWhileOnFollowsTheRead() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .unreachable)

        await rig.check(2, .trusted)
        await rig.check(3, .trusted)
        XCTAssertEqual(rig.outputs, [.startInterceptor])

        await rig.check(4, .denied)
        XCTAssertEqual(rig.outputs, [.startInterceptor, .turnOff])

        await rig.check(5, .trusted)
        XCTAssertEqual(rig.outputs, [.startInterceptor, .turnOff])
    }

    func testTrustChangesLeaveASwitchThatIsOffAlone() async {
        let rig = makeRig()
        for (number, read) in zip(1..., AccessibilityRead.allCases + AccessibilityRead.allCases) {
            await rig.check(number, read)
        }
        XCTAssertEqual(rig.outputs, [])
    }

    func testSwitchingOffStopsTheInterceptor() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .trusted)
        rig.hudSwitch.switched(isOn: false)
        XCTAssertEqual(rig.outputs, [.startInterceptor, .stopInterceptor])
    }

    func testOnOffOnDuringOneSlowDeniedReadRequestsAccessOnce() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        rig.hudSwitch.switched(isOn: false)
        rig.hudSwitch.switched(isOn: true)

        await rig.answer(1, .denied)
        XCTAssertEqual(rig.outputs, [.stopInterceptor])
        await rig.answer(2, .denied)

        XCTAssertEqual(rig.outputs, [.stopInterceptor, .requestAccess, .turnOff])
    }

    func testOnOffOnDecidesOnTheReadAfterTheLastSwitchOn() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        rig.hudSwitch.switched(isOn: false)
        rig.hudSwitch.switched(isOn: true)

        await rig.answer(1, .denied)
        await rig.answer(2, .trusted)

        XCTAssertEqual(rig.outputs, [.stopInterceptor, .startInterceptor])
    }

    func testOnOffOnOffEndsOffWithoutARequest() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        rig.hudSwitch.switched(isOn: false)
        rig.hudSwitch.switched(isOn: true)
        rig.hudSwitch.switched(isOn: false)

        await rig.answer(1, .denied)
        await rig.answer(2, .denied)

        XCTAssertEqual(rig.outputs, [.stopInterceptor, .stopInterceptor])
    }

    func testUnreachableReadIsRetriedWithABackoffWhileTheSwitchIsOn() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .unreachable)

        for (index, wait) in [1, 2, 4, 8, 16, 30, 30].enumerated() {
            await rig.retryArmed()
            XCTAssertEqual(rig.clock.deadlines, [rig.clock.now + TimeInterval(wait)])
            await rig.advance(by: TimeInterval(wait))
            await rig.answer(index + 2, .unreachable)
        }
        XCTAssertEqual(rig.outputs, [])
    }

    func testAReachableReadStopsTheRetryAndResetsTheBackoff() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .unreachable)
        await rig.retryArmed()
        await rig.advance(by: 1)
        await rig.answer(2, .unreachable)
        await rig.retryArmed()

        await rig.check(3, .trusted)

        XCTAssertEqual(rig.clock.deadlines, [])
        XCTAssertNil(rig.hudSwitch.nextRetry)
        await rig.check(4, .unreachable)
        XCTAssertEqual(rig.hudSwitch.nextRetry, rig.clock.now + 1)
    }

    func testAnUnreachableReadIsNotRetriedWhileTheSwitchIsOffAndThePaneIsClosed() async {
        let rig = makeRig()
        rig.hudSwitch.check()
        await rig.answer(1, .unreachable)
        XCTAssertNil(rig.hudSwitch.nextRetry)
        XCTAssertEqual(rig.clock.deadlines, [])
    }

    func testTheRetryRunsWhileTheHUDPaneIsOpen() async {
        let rig = makeRig()
        rig.hudSwitch.hudPane(isOpen: true)
        await rig.answer(1, .unreachable)
        await rig.retryArmed(besidePaneChecks: true)
        await rig.advance(by: 1)
        await rig.answer(2, .unreachable)
        await rig.retryArmed(besidePaneChecks: true)
        XCTAssertEqual(rig.hudSwitch.nextRetry, rig.clock.now + 2)

        rig.hudSwitch.hudPane(isOpen: false)

        XCTAssertEqual(rig.clock.deadlines, [])
        XCTAssertNil(rig.hudSwitch.nextRetry)
    }

    func testTheOpenHUDPaneReadsTrustEveryThreeSecondsUntilItCloses() async {
        let rig = makeRig()
        rig.hudSwitch.hudPane(isOpen: true)
        await rig.answer(1, .denied)
        guard rig.hudSwitch.checksPane else {
            return XCTFail("The open pane checks nothing")
        }
        await rig.clock.waitForSleepers()
        XCTAssertEqual(rig.clock.deadlines, [rig.clock.now + 3])

        rig.clock.advance(by: 3)
        await rig.trust.arrived(2)
        await rig.answer(2, .trusted)
        XCTAssertEqual(rig.hudSwitch.guidance, .trusted)
        await rig.clock.waitForSleepers()
        XCTAssertEqual(rig.clock.deadlines, [rig.clock.now + 3])

        rig.hudSwitch.hudPane(isOpen: false)

        XCTAssertFalse(rig.hudSwitch.checksPane)
        XCTAssertEqual(rig.clock.deadlines, [])
    }

    func testTheOpenHUDPaneSkipsACheckWhileAReadIsOut() async {
        let rig = makeRig()
        rig.hudSwitch.hudPane(isOpen: true)
        await rig.trust.arrived(1)
        await rig.clock.waitForSleepers()

        rig.clock.advance(by: 3)
        await rig.clock.waitForSleepers()

        XCTAssertFalse(rig.hudSwitch.readsOut.contains(2))
        await rig.answer(1, .trusted)
        rig.hudSwitch.hudPane(isOpen: false)
    }

    func testTurningTheSwitchOffStopsTheRetryWhileThePaneIsClosed() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .unreachable)
        await rig.retryArmed()

        rig.hudSwitch.switched(isOn: false)

        XCTAssertEqual(rig.clock.deadlines, [])
        XCTAssertNil(rig.hudSwitch.nextRetry)
    }

    func testClosingThePaneKeepsTheRetryWhileTheSwitchIsOn() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .unreachable)
        rig.hudSwitch.hudPane(isOpen: true)
        await rig.answer(2, .unreachable)
        await rig.retryArmed(besidePaneChecks: true)

        rig.hudSwitch.hudPane(isOpen: false)

        XCTAssertEqual(rig.clock.deadlines, [rig.clock.now + 1])
    }

    func testAnUnreachableReadAfterSwitchingOffIsNotRetried() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        rig.hudSwitch.switched(isOn: false)
        await rig.answer(1, .unreachable)
        XCTAssertNil(rig.hudSwitch.nextRetry)
    }

    func testAFailedInstallKeepsReadingTrustUntilARegrantStartsTheInterceptor() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .trusted)
        rig.tapInstalls = false
        rig.hudSwitch.interceptor(isInstalled: false)
        await rig.retryArmed()
        XCTAssertEqual(rig.clock.deadlines, [rig.clock.now + 1])

        await rig.advance(by: 1)
        await rig.answer(2, .denied)
        XCTAssertEqual(rig.outputs, [.startInterceptor])
        XCTAssertEqual(rig.hudSwitch.guidance, .denied)
        await rig.retryArmed()
        XCTAssertEqual(rig.clock.deadlines, [rig.clock.now + 2])

        rig.tapInstalls = true
        await rig.advance(by: 2)
        await rig.answer(3, .trusted)

        XCTAssertEqual(rig.outputs, [.startInterceptor, .startInterceptor])
        XCTAssertNil(rig.hudSwitch.nextRetry)
        XCTAssertEqual(rig.clock.deadlines, [])
    }

    func testAnInstallThatKeepsFailingWhileTrustedBacksOffToThirtySeconds() async {
        let rig = makeRig()
        rig.tapInstalls = false
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .trusted)

        for (index, wait) in [1, 2, 4, 8, 16, 30, 30].enumerated() {
            await rig.retryArmed()
            XCTAssertEqual(rig.clock.deadlines, [rig.clock.now + TimeInterval(wait)])
            await rig.advance(by: TimeInterval(wait))
            await rig.answer(index + 2, .trusted)
        }
        XCTAssertEqual(rig.outputs, Array(repeating: .startInterceptor, count: 8))
    }

    func testSwitchingOffStopsTheRetryForAMissingInterceptor() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .trusted)
        rig.hudSwitch.interceptor(isInstalled: false)
        await rig.retryArmed()

        rig.hudSwitch.switched(isOn: false)

        XCTAssertNil(rig.hudSwitch.nextRetry)
        XCTAssertEqual(rig.clock.deadlines, [])
    }

    func testAnInstalledInterceptorStopsTheRetry() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .trusted)
        rig.hudSwitch.interceptor(isInstalled: false)
        await rig.retryArmed()

        rig.hudSwitch.interceptor(isInstalled: true)

        XCTAssertNil(rig.hudSwitch.nextRetry)
        XCTAssertEqual(rig.clock.deadlines, [])
        XCTAssertEqual(rig.outputs, [.startInterceptor])
    }

    func testAnInstallThatFailsAgainAfterASuccessWaitsOneSecondFirst() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .trusted)
        rig.hudSwitch.interceptor(isInstalled: false)
        await rig.retryArmed()
        await rig.advance(by: 1)
        await rig.answer(2, .denied)
        await rig.retryArmed()
        rig.hudSwitch.interceptor(isInstalled: true)

        rig.hudSwitch.interceptor(isInstalled: false)

        await rig.retryArmed()
        XCTAssertEqual(rig.clock.deadlines, [rig.clock.now + 1])
    }

    func testAnUnreachableReadWhileTheInterceptorIsMissingKeepsTheRetry() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .trusted)
        rig.hudSwitch.interceptor(isInstalled: false)
        await rig.retryArmed()
        await rig.advance(by: 1)

        await rig.answer(2, .unreachable)

        await rig.retryArmed()
        XCTAssertEqual(rig.clock.deadlines, [rig.clock.now + 2])
        XCTAssertEqual(rig.outputs, [.startInterceptor])
    }

    func testClosingThePaneKeepsTheRetryForAMissingInterceptor() async {
        let rig = makeRig()
        rig.hudSwitch.switched(isOn: true)
        await rig.answer(1, .trusted)
        rig.hudSwitch.hudPane(isOpen: true)
        await rig.answer(2, .trusted)
        rig.hudSwitch.interceptor(isInstalled: false)
        await rig.retryArmed(besidePaneChecks: true)

        rig.hudSwitch.hudPane(isOpen: false)

        XCTAssertEqual(rig.clock.deadlines, [rig.clock.now + 1])
    }

    func testAMissingInterceptorIsNotRetriedWhileTheSwitchIsOff() {
        let rig = makeRig()
        rig.hudSwitch.interceptor(isInstalled: false)
        XCTAssertNil(rig.hudSwitch.nextRetry)
        XCTAssertEqual(rig.hudSwitch.readsOut, [])
    }

    func testIsSettledOnceEveryReadHasLanded() async {
        let rig = makeRig()
        XCTAssertTrue(rig.hudSwitch.isSettled)
        rig.hudSwitch.check()
        XCTAssertFalse(rig.hudSwitch.isSettled)
        await rig.answer(1, .trusted)
        XCTAssertTrue(rig.hudSwitch.isSettled)
    }

    func testReleaseAnswersAReadThatNeverGotAnAnswer() async {
        let rig = makeRig()
        rig.hudSwitch.check()
        await rig.trust.arrived(1)

        await rig.release()

        XCTAssertEqual(rig.outputs, [.stopInterceptor])
    }
}

@MainActor
private final class Rig {
    let clock = TestClock()
    let trust = TrustReads()
    let hudSwitch: HUDReplacementSwitch
    private(set) var outputs: [HUDReplacementSwitch.Output] = []
    var tapInstalls = true

    init() {
        hudSwitch = HUDReplacementSwitch(clock: clock) { [trust] in await trust.read($0) }
        hudSwitch.apply = { [unowned self] output in
            outputs.append(output)
            if output == .startInterceptor { hudSwitch.interceptor(isInstalled: tapInstalls) }
        }
    }

    func release() async {
        hudSwitch.hudPane(isOpen: false)
        hudSwitch.switched(isOn: false)
        for number in hudSwitch.readsOut {
            await answer(number, .unreachable)
        }
        XCTAssertEqual(hudSwitch.readsOut, [], "A read outlived the test")
        XCTAssertEqual(clock.deadlines, [], "A sleeper outlived the test")
    }

    func check(_ number: Int, _ read: AccessibilityRead, file: StaticString = #filePath, line: UInt = #line) async {
        hudSwitch.check()
        await answer(number, read, file: file, line: line)
    }

    func answer(_ number: Int, _ read: AccessibilityRead, file: StaticString = #filePath, line: UInt = #line) async {
        guard hudSwitch.readsOut.contains(number) else {
            return XCTFail("Read \(number) never started", file: file, line: line)
        }
        await trust.answer(number, read)
        await hudSwitch.readFinished(number)
    }

    func retryArmed(besidePaneChecks: Bool = false, file: StaticString = #filePath, line: UInt = #line) async {
        guard hudSwitch.nextRetry != nil else {
            return XCTFail("No retry is armed", file: file, line: line)
        }
        await clock.waitForSleepers(besidePaneChecks ? 2 : 1)
    }

    func advance(by seconds: TimeInterval) async {
        clock.advance(by: seconds)
        await hudSwitch.retryRan()
    }
}

@MainActor
private final class TrustReads {
    private(set) var tickets: [Int] = []
    private var waiting: [Int: CheckedContinuation<AccessibilityRead, Never>] = [:]
    private var arrivals: [Int: CheckedContinuation<Void, Never>] = [:]

    func read(_ ticket: AccessibilityReadTicket) async -> AccessibilityRead {
        tickets.append(ticket.number)
        return await withCheckedContinuation { continuation in
            waiting[ticket.number] = continuation
            arrivals.removeValue(forKey: ticket.number)?.resume()
        }
    }

    func arrived(_ number: Int) async {
        guard !tickets.contains(number) else { return }
        await withCheckedContinuation { arrivals[number] = $0 }
    }

    func answer(_ number: Int, _ read: AccessibilityRead) async {
        await arrived(number)
        waiting.removeValue(forKey: number)?.resume(returning: read)
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false

    var isRaised: Bool { lock.withLock { raised } }

    func raise() {
        lock.withLock { raised = true }
    }
}
