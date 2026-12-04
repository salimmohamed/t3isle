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

    func testAnAnswerDraftEndsWhenItsQuestionIsAnsweredInT3Code() async throws {
        let clock = TestClock()
        let source = ReplaySource(scenario: try Scenario.named("question-answered"), clock: clock)
        let model = T3IsleModel(source: source, clock: clock, opener: { _ in })
        let entry = TextEntry()
        let following = entry.endWhenUnanswerable(model.$prompts)
        model.start()
        await until(model) { model.needsAttention }
        let question = try XCTUnwrap(model.prompts.first)
        XCTAssertTrue(entry.begin(.answer, promptId: question.id))
        entry.text = "Use the blue one"

        clock.advance(by: 20)
        await until(entry) { entry.kind == nil }

        XCTAssertEqual(entry.text, "")
        XCTAssertNil(entry.debugState)
        XCTAssertTrue(entry.begin(.prompter, text: "Good morning"))
        following.cancel()
        model.stop()
    }

    func testThePrompterEditorStaysWhenNoQuestionWaits() {
        let entry = TextEntry()
        XCTAssertTrue(entry.begin(.prompter, text: "Good morning"))
        entry.endUnlessPending([])
        XCTAssertEqual(entry.kind, .prompter)
        XCTAssertEqual(entry.text, "Good morning")
    }
}
