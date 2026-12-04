import XCTest
@testable import T3IsleCore

final class EventTapSlotTests: XCTestCase {
    func testASecondStartKeepsTheTapTheFirstMade() {
        var slot = EventTapSlot<Int>()
        var made = 0
        slot.fill { made += 1; return made }
        slot.fill { made += 1; return made }
        XCTAssertEqual(made, 1)
        XCTAssertEqual(slot.tap, 1)
    }

    func testStopHandsBackTheTapItMade() {
        var slot = EventTapSlot<Int>()
        slot.fill { 7 }
        XCTAssertEqual(slot.empty(), 7)
        XCTAssertNil(slot.tap)
        XCTAssertNil(slot.empty())
    }

    func testAStartAfterAStopMakesANewTap() {
        var slot = EventTapSlot<Int>()
        slot.fill { 7 }
        _ = slot.empty()
        slot.fill { 8 }
        XCTAssertEqual(slot.tap, 8)
    }

    func testAStartThatFindsNoTrustLeavesTheSlotFreeForTheNextStart() {
        var slot = EventTapSlot<Int>()
        slot.fill { nil }
        slot.fill { 7 }
        XCTAssertEqual(slot.tap, 7)
    }
}
