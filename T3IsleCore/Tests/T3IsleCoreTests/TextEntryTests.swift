import Combine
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

    func testAnAnswerDraftStaysWhenASiblingQuestionIsAnswered() async throws {
        let clock = TestClock()
        let source = ReplaySource(scenario: try Scenario.named("showcase"), clock: clock)
        let model = T3IsleModel(source: source, isDemo: true, clock: clock, opener: { _ in })
        let entry = TextEntry()
        let following = entry.endWhenUnanswerable(model.$prompts)
        model.start()
        await until(model) { model.prompts.count >= 4 }
        let questions = model.prompts.filter { !$0.isApproval }
        XCTAssertEqual(questions.map(\.title), ["Retries", "Backoff"])
        XCTAssertTrue(entry.begin(.answer, promptId: questions[1].id))
        entry.text = "2 minutes"

        model.answer(questions[0], with: .choices(["5xx"]))
        XCTAssertEqual(entry.kind, .answer)
        XCTAssertEqual(entry.text, "2 minutes")

        model.answer(questions[1], with: .text("2 minutes"))
        XCTAssertNil(entry.kind)
        following.cancel()
        model.stop()
    }

    func testThePrompterEditorStaysWhenNoQuestionWaits() {
        let prompts = PassthroughSubject<[PendingPrompt], Never>()
        let entry = TextEntry()
        let following = entry.endWhenUnanswerable(prompts)
        XCTAssertTrue(entry.begin(.prompter, text: "Good morning"))
        prompts.send([])
        XCTAssertEqual(entry.kind, .prompter)
        XCTAssertEqual(entry.text, "Good morning")
        following.cancel()
    }
}
