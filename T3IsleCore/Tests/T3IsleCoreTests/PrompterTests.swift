import XCTest
@testable import T3IsleCore

@MainActor
final class PrompterTests: XCTestCase {
    private func loaded(length: Double = 600) -> (TestClock, Prompter) {
        let clock = TestClock()
        let prompter = Prompter(clock: clock)
        prompter.setText("Good morning, and thanks for joining.")
        prompter.setLength(length)
        return (clock, prompter)
    }

    func testStartsAtTheTopPausedAtTheStartingSpeed() {
        let clock = TestClock()
        let prompter = Prompter(clock: clock)
        XCTAssertEqual(prompter.text, "")
        XCTAssertFalse(prompter.isPlaying)
        XCTAssertFalse(prompter.canPlay)
        XCTAssertFalse(prompter.holdsNotch)
        XCTAssertEqual(prompter.speed, Prompter.speeds[Prompter.startingSpeed])
        XCTAssertEqual(prompter.offset(at: clock.now), 0)
    }

    func testPlayScrollsAtTheSetSpeed() async {
        let (clock, prompter) = loaded()
        prompter.play()
        XCTAssertTrue(prompter.isPlaying)
        clock.advance(by: 10)
        XCTAssertEqual(prompter.offset(at: clock.now), 10 * prompter.speed)
        clock.advance(by: 0.5)
        XCTAssertEqual(prompter.offset(at: clock.now), 10.5 * prompter.speed)
    }

    func testPauseHoldsThePosition() async {
        let (clock, prompter) = loaded()
        prompter.play()
        await clock.waitForSleepers()
        clock.advance(by: 4)
        let running = prompter.reachEnd
        prompter.pause()
        XCTAssertFalse(prompter.isPlaying)
        await running?.value
        XCTAssertTrue(clock.deadlines.isEmpty)
        clock.advance(by: 60)
        XCTAssertEqual(prompter.offset(at: clock.now), 4 * prompter.speed)

        prompter.play()
        clock.advance(by: 2)
        XCTAssertEqual(prompter.offset(at: clock.now), 6 * prompter.speed)
    }

    func testSpeedChangesTakeEffectAtOnce() async {
        let (clock, prompter) = loaded()
        let slow = prompter.speed
        prompter.play()
        clock.advance(by: 5)
        prompter.faster()
        let fast = prompter.speed
        XCTAssertGreaterThan(fast, slow)
        XCTAssertTrue(prompter.isPlaying)
        XCTAssertEqual(prompter.offset(at: clock.now), 5 * slow)
        clock.advance(by: 2)
        XCTAssertEqual(prompter.offset(at: clock.now), 5 * slow + 2 * fast)
        await clock.waitForSleepers()
        XCTAssertEqual(clock.deadlines, [clock.now + (600 - 5 * slow - 2 * fast) / fast])

        prompter.slower()
        prompter.slower()
        XCTAssertLessThan(prompter.speed, slow)
        clock.advance(by: 1)
        XCTAssertEqual(prompter.offset(at: clock.now), 5 * slow + 2 * fast + prompter.speed)
    }

    func testSpeedStopsAtTheSlowestAndFastestSteps() {
        let prompter = Prompter(clock: TestClock())
        for _ in Prompter.speeds { prompter.slower() }
        XCTAssertTrue(prompter.isSlowest)
        XCTAssertEqual(prompter.speed, Prompter.speeds.first)
        for _ in Prompter.speeds { prompter.faster() }
        XCTAssertTrue(prompter.isFastest)
        XCTAssertEqual(prompter.speed, Prompter.speeds.last)
    }

    func testBackToTopResetsAndPauses() async {
        let (clock, prompter) = loaded()
        prompter.play()
        await clock.waitForSleepers()
        clock.advance(by: 8)
        let running = prompter.reachEnd
        prompter.backToTop()
        XCTAssertFalse(prompter.isPlaying)
        XCTAssertEqual(prompter.offset(at: clock.now), 0)
        await running?.value
        XCTAssertTrue(clock.deadlines.isEmpty)
    }

    func testTheEndOfTheTextStopsIt() async {
        let (clock, prompter) = loaded(length: 100)
        prompter.play()
        await clock.waitForSleepers()
        XCTAssertEqual(clock.deadlines, [clock.now + 100 / prompter.speed])
        clock.advance(by: 100 / prompter.speed - 1)
        XCTAssertTrue(prompter.isPlaying)
        clock.advance(by: 1)
        await until(prompter) { !prompter.isPlaying }
        XCTAssertEqual(prompter.offset(at: clock.now), 100)
        clock.advance(by: 30)
        XCTAssertEqual(prompter.offset(at: clock.now), 100)
    }

    func testTheNotchStaysHeldWhilePlayingAndBrieflyAfterTheEnd() async {
        let (clock, prompter) = loaded(length: 100)
        prompter.play()
        XCTAssertTrue(prompter.holdsNotch)
        clock.advance(by: 100 / prompter.speed)
        await until(prompter) { !prompter.isPlaying }
        XCTAssertTrue(prompter.holdsNotch)
        await clock.waitForSleepers()
        XCTAssertEqual(clock.deadlines, [clock.now + Prompter.endLinger])
        clock.advance(by: Prompter.endLinger)
        await until(prompter) { !prompter.holdsNotch }
        XCTAssertTrue(clock.deadlines.isEmpty)
    }

    func testPausingAtTheEndLetsTheNotchGoAtOnce() async {
        let (clock, prompter) = loaded(length: 100)
        prompter.play()
        clock.advance(by: 100 / prompter.speed)
        await until(prompter) { !prompter.isPlaying }
        await clock.waitForSleepers()
        let lingering = prompter.reachEnd
        prompter.pause()
        XCTAssertFalse(prompter.holdsNotch)
        await lingering?.value
        XCTAssertTrue(clock.deadlines.isEmpty)
        XCTAssertEqual(prompter.offset(at: clock.now), 100)
    }

    func testPauseAndBackToTopLetTheNotchGo() {
        let (_, prompter) = loaded()
        prompter.play()
        prompter.pause()
        XCTAssertFalse(prompter.holdsNotch)
        prompter.play()
        prompter.backToTop()
        XCTAssertFalse(prompter.holdsNotch)
    }

    func testPlayingAtTheEndStartsAgainFromTheTop() async {
        let (clock, prompter) = loaded(length: 100)
        prompter.play()
        clock.advance(by: 100 / prompter.speed)
        await until(prompter) { !prompter.isPlaying }
        prompter.play()
        XCTAssertTrue(prompter.isPlaying)
        XCTAssertEqual(prompter.offset(at: clock.now), 0)
    }

    func testNothingToScrollCannotPlay() {
        let (_, prompter) = loaded(length: 0)
        prompter.play()
        XCTAssertFalse(prompter.isPlaying)
    }

    func testEmptiedTextCannotPlayOnItsOldLength() {
        let (_, prompter) = loaded()
        prompter.setText("")
        XCTAssertFalse(prompter.canPlay)
        prompter.play()
        XCTAssertFalse(prompter.isPlaying)
        XCTAssertFalse(prompter.holdsNotch)
    }

    func testNewTextStartsPausedAtTheTop() async {
        let (clock, prompter) = loaded()
        prompter.play()
        clock.advance(by: 3)
        prompter.setText("Second take.")
        XCTAssertFalse(prompter.isPlaying)
        XCTAssertFalse(prompter.holdsNotch)
        XCTAssertNil(prompter.reachEnd)
        XCTAssertEqual(prompter.offset(at: clock.now), 0)
    }

    func testShorterTextWhilePlayingStopsAtItsNewEnd() async {
        let (clock, prompter) = loaded()
        prompter.play()
        clock.advance(by: 5)
        let reached = prompter.offset(at: clock.now)
        prompter.setLength(reached - 10)
        XCTAssertFalse(prompter.isPlaying)
        XCTAssertEqual(prompter.offset(at: clock.now), reached - 10)
    }

    func testLongerTextWhilePlayingMovesTheEnd() async {
        let (clock, prompter) = loaded(length: 100)
        prompter.play()
        clock.advance(by: 1)
        prompter.setLength(300)
        XCTAssertTrue(prompter.isPlaying)
        await clock.waitForSleepers()
        XCTAssertEqual(clock.deadlines, [clock.now + (300 - prompter.speed) / prompter.speed])
    }

    func testClearForgetsTheTextAndSpeed() {
        let (clock, prompter) = loaded()
        prompter.faster()
        prompter.play()
        clock.advance(by: 2)
        prompter.clear()
        XCTAssertEqual(prompter.text, "")
        XCTAssertFalse(prompter.isPlaying)
        XCTAssertFalse(prompter.canPlay)
        XCTAssertEqual(prompter.speedStep, Prompter.startingSpeed)
        XCTAssertEqual(prompter.offset(at: clock.now), 0)
    }

    func testDebugStateReadsTheCurrentOffset() {
        let (clock, prompter) = loaded()
        prompter.play()
        clock.advance(by: 3)
        XCTAssertEqual(prompter.debugState(enabled: true),
                       DebugState.Prompter(enabled: true, characters: 37, playing: true, speed: 20, offset: 60, length: 600))
    }
}
