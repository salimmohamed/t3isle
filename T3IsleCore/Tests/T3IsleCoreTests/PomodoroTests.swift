import Combine
import XCTest
@testable import T3IsleCore

@MainActor
final class PomodoroTests: XCTestCase {
    func testTurningTheSettingOffAndOnBeforeEitherChangeArrivesStillResetsTheTimer() {
        let timer = PomodoroTimer(clock: TestClock())
        let setting = PassthroughSubject<Void, Never>()
        let follower = timer.resetOnEveryChange(of: setting.eraseToAnyPublisher())
        defer { follower.cancel() }
        timer.start()

        setting.send()
        setting.send()

        XCTAssertEqual(timer.phase, .idle)
        XCTAssertFalse(timer.isRunning)
    }

    func testIdleTimerShowsAFullFocusBlock() {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        XCTAssertEqual(timer.phase, .idle)
        XCTAssertFalse(timer.isActive)
        XCTAssertFalse(timer.isRunning)
        XCTAssertEqual(timer.countdown(at: clock.now), "25:00")
    }

    func testFocusRunsIntoABreakAndThenStops() async {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        timer.start()
        XCTAssertEqual(timer.phase, .focus)
        XCTAssertTrue(timer.isRunning)
        let focusEnd = clock.now + PomodoroLengths.standard.focus
        XCTAssertEqual(timer.endsAt, focusEnd)
        await clock.waitForSleepers()
        XCTAssertEqual(clock.deadlines, [focusEnd])

        clock.advance(by: 60)
        XCTAssertEqual(timer.countdown(at: clock.now), "24:00")
        clock.advance(by: 0.5)
        XCTAssertEqual(timer.countdown(at: clock.now), "24:00")

        clock.advance(by: PomodoroLengths.standard.focus - 60.5)
        await until(timer) { timer.phase == .rest }
        let breakEnd = focusEnd + PomodoroLengths.standard.rest
        XCTAssertEqual(timer.endsAt, breakEnd)
        XCTAssertEqual(timer.countdown(at: clock.now), "5:00")
        await clock.waitForSleepers()
        XCTAssertEqual(clock.deadlines, [breakEnd])

        clock.advance(by: PomodoroLengths.standard.rest)
        await until(timer) { timer.phase == .idle }
        XCTAssertNil(timer.endsAt)
        XCTAssertEqual(timer.countdown(at: clock.now), "25:00")
    }

    func testPauseKeepsTheTimeLeftAndResumeCarriesOn() async {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        timer.start()
        await clock.waitForSleepers()
        clock.advance(by: 10 * 60)
        let running = timer.phaseEnd

        timer.pause()
        XCTAssertEqual(timer.phase, .focus)
        XCTAssertTrue(timer.isActive)
        XCTAssertFalse(timer.isRunning)
        XCTAssertEqual(timer.pausedLeft, 15 * 60)
        await running?.value
        XCTAssertTrue(clock.deadlines.isEmpty)

        clock.advance(by: 60 * 60)
        XCTAssertEqual(timer.phase, .focus)
        XCTAssertEqual(timer.countdown(at: clock.now), "15:00")

        timer.start()
        XCTAssertTrue(timer.isRunning)
        XCTAssertNil(timer.pausedLeft)
        await clock.waitForSleepers()
        XCTAssertEqual(clock.deadlines, [clock.now + 15 * 60])
        clock.advance(by: 15 * 60)
        await until(timer) { timer.phase == .rest }
        XCTAssertEqual(timer.endsAt, clock.now + PomodoroLengths.standard.rest)
    }

    func testPausingTheBreakResumesTheBreak() async {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        timer.start()
        await clock.waitForSleepers()
        clock.advance(by: PomodoroLengths.standard.focus)
        await until(timer) { timer.phase == .rest }
        clock.advance(by: 60)
        timer.pause()
        XCTAssertEqual(timer.phase, .rest)
        XCTAssertEqual(timer.countdown(at: clock.now), "4:00")
        timer.start()
        XCTAssertEqual(timer.phase, .rest)
        XCTAssertEqual(timer.endsAt, clock.now + 4 * 60)
    }

    func testResetGoesBackToIdleAndCancelsThePhaseEnd() async {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        timer.start()
        await clock.waitForSleepers()
        clock.advance(by: 5 * 60)
        let running = timer.phaseEnd

        timer.reset()
        XCTAssertEqual(timer.phase, .idle)
        XCTAssertNil(timer.endsAt)
        XCTAssertNil(timer.pausedLeft)
        await running?.value
        XCTAssertTrue(clock.deadlines.isEmpty)

        clock.advance(by: PomodoroLengths.standard.focus)
        XCTAssertEqual(timer.phase, .idle)
        XCTAssertEqual(timer.countdown(at: clock.now), "25:00")
    }

    func testResetWhilePausedAndPauseWhileIdleDoNothingOdd() {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        timer.pause()
        XCTAssertEqual(timer.phase, .idle)
        XCTAssertNil(timer.pausedLeft)
        timer.start()
        timer.pause()
        timer.reset()
        XCTAssertEqual(timer.phase, .idle)
        XCTAssertNil(timer.pausedLeft)
        timer.start()
        XCTAssertEqual(timer.endsAt, clock.now + PomodoroLengths.standard.focus)
    }

    func testAJumpPastTheFocusEndLandsInTheBreakWithTheRightTimeLeft() async {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        timer.start()
        await clock.waitForSleepers()
        let breakEnd = clock.now + PomodoroLengths.standard.focus + PomodoroLengths.standard.rest

        clock.advance(by: PomodoroLengths.standard.focus + 2 * 60)
        await until(timer) { timer.phase == .rest }
        XCTAssertTrue(timer.isRunning)
        XCTAssertEqual(timer.endsAt, breakEnd)
        XCTAssertEqual(timer.countdown(at: clock.now), "3:00")
        await clock.waitForSleepers()
        XCTAssertEqual(clock.deadlines, [breakEnd])
    }

    func testAJumpPastTheFocusAndTheBreakGoesIdleWithoutABreak() async {
        await assertAJumpGoesStraightToIdle(by: 3 * 60 * 60)
    }

    func testAJumpToTheBreakEndGoesIdleWithoutABreak() async {
        await assertAJumpGoesStraightToIdle(by: PomodoroLengths.standard.focus + PomodoroLengths.standard.rest)
    }

    private func assertAJumpGoesStraightToIdle(by jump: TimeInterval, line: UInt = #line) async {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        var published: [PomodoroPhase] = []
        let recorder = timer.$phase.sink { published.append($0) }
        defer { recorder.cancel() }
        timer.start()
        await clock.waitForSleepers()
        let focusEnded = timer.phaseEnd

        clock.advance(by: jump)
        await focusEnded?.value
        XCTAssertEqual(timer.phase, .idle, line: line)
        XCTAssertEqual(published, [.idle, .focus, .idle], line: line)
        XCTAssertFalse(timer.isRunning, line: line)
        XCTAssertNil(timer.pausedLeft, line: line)
        XCTAssertTrue(clock.deadlines.isEmpty, line: line)
    }

    func testAJumpWhilePausedChangesNothing() async {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        timer.start()
        await clock.waitForSleepers()
        clock.advance(by: 10 * 60)
        let running = timer.phaseEnd
        timer.pause()
        await running?.value
        XCTAssertTrue(clock.deadlines.isEmpty)

        clock.advance(by: 3 * 60 * 60)
        XCTAssertEqual(timer.phase, .focus)
        XCTAssertFalse(timer.isRunning)
        XCTAssertEqual(timer.pausedLeft, 15 * 60)
    }

    func testDebugStateNamesThePhaseWhetherItRunsAndTheLengths() {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        XCTAssertEqual(timer.debugState(enabled: false), DebugState.Pomodoro(enabled: false, phase: .idle, running: false,
                                                                                 lengths: .standard))
        timer.start()
        timer.pause()
        timer.lengths = PomodoroLengths(focusMinutes: 1, breakMinutes: 40)
        let state = timer.debugState(enabled: true)
        XCTAssertEqual(state, DebugState.Pomodoro(enabled: true, phase: .focus, running: false,
                                                  lengths: PomodoroLengths(focusMinutes: 1, breakMinutes: 30)))
        XCTAssertEqual(state.focusMinutes, 1)
        XCTAssertEqual(state.breakMinutes, 30)
    }

    func testTheStandardLengthsAreTwentyFiveAndFiveMinutes() {
        let timer = PomodoroTimer(clock: TestClock())
        XCTAssertEqual(timer.lengths, .standard)
        XCTAssertEqual(PomodoroLengths.standard.focusMinutes, 25)
        XCTAssertEqual(PomodoroLengths.standard.breakMinutes, 5)
        XCTAssertEqual(PomodoroLengths.standard.focus, 25 * 60)
        XCTAssertEqual(PomodoroLengths.standard.rest, 5 * 60)
    }

    func testLengthsOutsideTheirBoundsClampToTheNearestBound() {
        let tooShort = PomodoroLengths(focusMinutes: 0, breakMinutes: -4)
        XCTAssertEqual(tooShort.focusMinutes, 1)
        XCTAssertEqual(tooShort.breakMinutes, 1)
        let tooLong = PomodoroLengths(focusMinutes: 500, breakMinutes: 31)
        XCTAssertEqual(tooLong.focusMinutes, 90)
        XCTAssertEqual(tooLong.breakMinutes, 30)
        let inside = PomodoroLengths(focusMinutes: 90, breakMinutes: 1)
        XCTAssertEqual(inside.focusMinutes, 90)
        XCTAssertEqual(inside.breakMinutes, 1)
        XCTAssertGreaterThanOrEqual(PomodoroLengths.longestPhase, tooLong.focus)
        XCTAssertGreaterThanOrEqual(PomodoroLengths.longestPhase, tooLong.rest)
    }

    func testCustomLengthsTimeTheFocusBlockAndTheBreak() async {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        timer.lengths = PomodoroLengths(focusMinutes: 50, breakMinutes: 10)
        XCTAssertEqual(timer.countdown(at: clock.now), "50:00")

        timer.start()
        let focusEnd = clock.now + 50 * 60
        XCTAssertEqual(timer.endsAt, focusEnd)
        await clock.waitForSleepers()
        XCTAssertEqual(clock.deadlines, [focusEnd])

        clock.advance(by: 50 * 60)
        await until(timer) { timer.phase == .rest }
        XCTAssertEqual(timer.endsAt, focusEnd + 10 * 60)
        XCTAssertEqual(timer.countdown(at: clock.now), "10:00")

        clock.advance(by: 10 * 60)
        await until(timer) { timer.phase == .idle }
        XCTAssertEqual(timer.countdown(at: clock.now), "50:00")
    }

    func testChangingTheLengthsKeepsTheRunningPhaseEndAndAppliesFromTheNextPhase() async {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        timer.start()
        let focusEnd = clock.now + 25 * 60
        await clock.waitForSleepers()
        clock.advance(by: 10 * 60)

        timer.lengths = PomodoroLengths(focusMinutes: 10, breakMinutes: 2)
        XCTAssertEqual(timer.phase, .focus)
        XCTAssertEqual(timer.endsAt, focusEnd)
        XCTAssertEqual(timer.countdown(at: clock.now), "15:00")
        XCTAssertEqual(clock.deadlines, [focusEnd])

        clock.advance(by: 15 * 60)
        await until(timer) { timer.phase == .rest }
        XCTAssertEqual(timer.endsAt, focusEnd + 2 * 60)

        timer.lengths = PomodoroLengths(focusMinutes: 20, breakMinutes: 8)
        XCTAssertEqual(timer.endsAt, focusEnd + 2 * 60)
        clock.advance(by: 2 * 60)
        await until(timer) { timer.phase == .idle }
        XCTAssertEqual(timer.countdown(at: clock.now), "20:00")

        timer.start()
        XCTAssertEqual(timer.endsAt, clock.now + 20 * 60)
    }

    func testChangingTheLengthsWhilePausedKeepsTheTimeLeftUntilAReset() async {
        let clock = TestClock()
        let timer = PomodoroTimer(clock: clock)
        timer.start()
        await clock.waitForSleepers()
        clock.advance(by: 10 * 60)
        timer.pause()

        timer.lengths = PomodoroLengths(focusMinutes: 5, breakMinutes: 1)
        XCTAssertEqual(timer.pausedLeft, 15 * 60)
        XCTAssertEqual(timer.countdown(at: clock.now), "15:00")
        timer.start()
        XCTAssertEqual(timer.endsAt, clock.now + 15 * 60)

        timer.reset()
        XCTAssertEqual(timer.countdown(at: clock.now), "5:00")
        timer.start()
        XCTAssertEqual(timer.endsAt, clock.now + 5 * 60)
    }
}
