import XCTest
@testable import T3IsleCore

@MainActor
final class TextEntryTests: XCTestCase {
    func testAnAnswerDraftKeepsItsTextWhenThePrompterEditorAsksToOpen() {
        let entry = TextEntry()
        XCTAssertTrue(entry.begin(.answer))
        entry.text = "Use the blue one"
        XCTAssertFalse(entry.begin(.prompter, text: "Good morning"))
        XCTAssertEqual(entry.kind, .answer)
        XCTAssertEqual(entry.text, "Use the blue one")
        XCTAssertEqual(entry.debugState, DebugState.TextEntry(kind: .answer, characters: 16))
    }

    func testThePrompterEditorOpensOnceTheDraftEnds() {
        let entry = TextEntry()
        XCTAssertTrue(entry.begin(.answer))
        entry.text = "Use the blue one"
        entry.end()
        XCTAssertNil(entry.debugState)
        XCTAssertTrue(entry.begin(.prompter, text: "Good morning"))
        XCTAssertEqual(entry.kind, .prompter)
        XCTAssertEqual(entry.text, "Good morning")
    }

    func testAnAnswerTakesOverFromThePrompterEditor() {
        let entry = TextEntry()
        XCTAssertTrue(entry.begin(.prompter, text: "Good morning"))
        XCTAssertTrue(entry.begin(.answer))
        XCTAssertEqual(entry.kind, .answer)
        XCTAssertEqual(entry.text, "")
    }
}
