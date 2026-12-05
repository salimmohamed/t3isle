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
        let following = entry.endWhenUnanswerable(model.$promptReach)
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
        let following = entry.endWhenUnanswerable(model.$promptReach)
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
        await until(entry) { entry.kind == nil }
        following.cancel()
        model.stop()
    }

    func testThePrompterEditorStaysWhenNoQuestionWaits() {
        let reaches = PassthroughSubject<[String: PromptReach], Never>()
        let entry = TextEntry()
        let following = entry.endWhenUnanswerable(reaches)
        XCTAssertTrue(entry.begin(.prompter, text: "Good morning"))
        reaches.send([:])
        XCTAssertEqual(entry.kind, .prompter)
        XCTAssertEqual(entry.text, "Good morning")
        following.cancel()
    }
}

@MainActor
final class AnswerDraftReachTests: XCTestCase {
    private let clock = TestClock()
    private let wsl = LinkedEnvironment(id: "env-wsl", label: "WSL")
    private let entry = TextEntry()
    private var source: FixtureSource!
    private var model: T3IsleModel!
    private var following: AnyCancellable?
    private var reporting: AnyCancellable?

    override func setUp() async throws {
        let local = try WireDecoder.make().decode(ShellSnapshot.self, from: Fixture.data("shell.json"))
        var localQuestion = try WireDecoder.make()
            .decode(ThreadDetailEnvelope.self, from: Fixture.data("detail-question.json")).projection
        for index in localQuestion.runtimeRequests.indices {
            localQuestion.runtimeRequests[index].id = "local-\(localQuestion.runtimeRequests[index].id)"
        }
        for index in localQuestion.turnItems.indices {
            localQuestion.turnItems[index].requestId = localQuestion.turnItems[index].requestId.map { "local-\($0)" }
        }
        let remoteQuestion = try T3ServerClient.relaySnapshot(LinkedFixtures.chunkValues("linked-detail.json"))
        source = FixtureSource(local, projections: ["t-question": localQuestion, "wsl-question": remoteQuestion])
        source.linkedRead = try wslRead()
        model = T3IsleModel(source: source, clock: clock, opener: { _ in })
        following = entry.endWhenUnanswerable(model.$promptReach)
        reporting = model.reportSendFailures(in: entry.$promptId)
        model.start()
    }

    override func tearDown() async throws {
        following?.cancel()
        reporting?.cancel()
        model.stop()
    }

    private func wslRead(questionStatus: String = "waiting") throws -> LinkedRead {
        let threads = try LinkedFixtures.threads(in: wsl).map { shell in
            var shell = shell
            if shell.id == "wsl-question" { shell.status = questionStatus }
            return shell
        }
        return LinkedRead(environments: [wsl], reachable: [wsl.id], answered: [wsl.id], threads: threads,
                          projects: try LinkedFixtures.projects())
    }

    private func draft(on threadId: String) async throws -> PendingPrompt {
        await until(model) { model.prompts.contains { $0.threadId == threadId && !$0.isApproval } }
        let question = try XCTUnwrap(model.prompts.first { $0.threadId == threadId && !$0.isApproval })
        XCTAssertTrue(entry.begin(.answer, promptId: question.id))
        entry.text = "5 retries"
        return question
    }

    private func assertDraftKept(away: Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(entry.kind, .answer, file: file, line: line)
        XCTAssertEqual(entry.text, "5 retries", file: file, line: line)
        XCTAssertEqual(entry.sourceAway, away, file: file, line: line)
    }

    private func dropOut(_ question: PendingPrompt, _ calls: inout AsyncStream<Void>.Iterator) async {
        source.linkedRead = LinkedRead(environments: [wsl])
        await nextLinkedRefresh(clock, &calls)
        await until(model) { !model.prompts.contains { $0.id == question.id } }
    }

    func testAnAnswerDraftKeepsItsTextWhileItsMachineIsUnreachable() async throws {
        var calls = source.linkedCalls.makeAsyncIterator()
        await calls.next()
        let question = try await draft(on: "wsl-question")
        await dropOut(question, &calls)
        assertDraftKept(away: true)
        XCTAssertEqual(model.promptReach[question.id], .away)
    }

    func testAnAnswerDraftStaysWhenItsMachineComesBackWithTheQuestionStillPending() async throws {
        var calls = source.linkedCalls.makeAsyncIterator()
        await calls.next()
        let question = try await draft(on: "wsl-question")
        await dropOut(question, &calls)

        source.linkedRead = try wslRead()
        await nextLinkedRefresh(clock, &calls)
        await until(model) { model.prompts.contains { $0.id == question.id } }
        assertDraftKept(away: false)
    }

    func testAnAnswerDraftStaysWhenItsMachineComesBackButCannotListItsThreadsYet() async throws {
        var calls = source.linkedCalls.makeAsyncIterator()
        await calls.next()
        let question = try await draft(on: "wsl-question")
        await dropOut(question, &calls)

        let other = LinkedEnvironment(id: "env-other", label: "Other")
        var row = try XCTUnwrap(LinkedFixtures.threads(in: other).first { $0.id == "wsl-replied" })
        row.id = "other-row"
        source.linkedRead = LinkedRead(environments: [wsl, other], reachable: [wsl.id, other.id], answered: [other.id],
                                       threads: [row])
        await nextLinkedRefresh(clock, &calls)
        await until(model) { model.threads.contains { $0.id == row.id } }
        assertDraftKept(away: true)

        source.linkedRead = try wslRead()
        await nextLinkedRefresh(clock, &calls)
        await until(model) { model.prompts.contains { $0.id == question.id } }
        assertDraftKept(away: false)
    }

    func testAnAnswerDraftEndsWhenItsMachineComesBackWithTheQuestionAnswered() async throws {
        var calls = source.linkedCalls.makeAsyncIterator()
        await calls.next()
        let question = try await draft(on: "wsl-question")
        await dropOut(question, &calls)

        source.linkedRead = try wslRead(questionStatus: "running")
        await nextLinkedRefresh(clock, &calls)
        await until(entry) { entry.kind == nil }
        XCTAssertEqual(entry.text, "")
    }

    func testAnAnswerDraftEndsWhenItsMachineIsUnlinked() async throws {
        var calls = source.linkedCalls.makeAsyncIterator()
        await calls.next()
        _ = try await draft(on: "wsl-question")
        source.linkedRead = LinkedRead()
        await nextLinkedRefresh(clock, &calls)
        await until(entry) { entry.kind == nil }
    }

    func testAnAnswerDraftKeepsItsTextWhileTheLocalServerIsUnreachable() async throws {
        let question = try await draft(on: "t-question")
        source.push(.disconnected(.unreadable))
        await until(model) { model.connection != .live }
        assertDraftKept(away: true)

        await clock.waitForSleeper(until: clock.now + T3IsleModel.firstReconnectDelay)
        clock.advance(by: T3IsleModel.firstReconnectDelay)
        await until(model) { model.connection == .live }
        XCTAssertTrue(model.prompts.contains { $0.id == question.id })
        assertDraftKept(away: false)
    }

    private func draftLastQuestion(on threadId: String = "t-question") async throws -> PendingPrompt {
        await until(model) { model.prompts.filter { $0.threadId == threadId && !$0.isApproval }.count == 2 }
        let questions = model.prompts.filter { $0.threadId == threadId && !$0.isApproval }
        model.answer(questions[0], with: .choices(["5xx"]))
        XCTAssertTrue(entry.begin(.answer, promptId: questions[1].id))
        entry.text = "5 retries"
        return questions[1]
    }

    private func sendHeld(_ question: PendingPrompt) async {
        source.holdsSends = true
        var sends = source.sends.makeAsyncIterator()
        model.answer(question, with: .text(entry.text))
        _ = await sends.next()
    }

    func testAnAnswerDraftStaysWhileItsSendIsInFlightAndEndsOnceItSucceeds() async throws {
        let question = try await draftLastQuestion()
        await sendHeld(question)
        assertDraftKept(away: false)

        source.settleSend.yield(nil)
        await until(entry) { entry.kind == nil }
        XCTAssertEqual(entry.text, "")
    }

    func testAFailedAnswerSendKeepsTheDraftWithItsText() async throws {
        let question = try await draftLastQuestion()
        await sendHeld(question)

        source.settleSend.yield(T3Failure.http(502, "T3 Code is restarting"))
        await until(model) { model.prompts.contains { $0.id == question.id } }
        assertDraftKept(away: false)
    }

    func testAFailedAnswerSendShowsItsFailureUntilTheNextSendSucceeds() async throws {
        let question = try await draftLastQuestion()
        await sendHeld(question)
        XCTAssertTrue(entry.sending)
        XCTAssertNil(entry.sendableAnswer)
        XCTAssertEqual(entry.debugState, DebugState.TextEntry(kind: .answer, characters: 9, sending: true))

        source.settleSend.yield(T3Failure.http(502, "T3 Code is restarting"))
        await until(entry) { entry.sendFailure != nil }
        XCTAssertEqual(entry.sendFailure, "T3 Code is restarting")
        XCTAssertFalse(entry.sending)
        XCTAssertEqual(entry.sendableAnswer, "5 retries")
        XCTAssertEqual(entry.debugState,
                       DebugState.TextEntry(kind: .answer, characters: 9, failure: "T3 Code is restarting"))

        XCTAssertEqual(model.prompts.filter { $0.requestId == question.requestId }.map(\.id), [question.id])
        model.answer(question, with: .text("5 retries"))
        XCTAssertTrue(entry.sending)
        XCTAssertNil(entry.sendFailure)
        source.settleSend.yield(nil)
        await until(entry) { entry.kind == nil }
    }

    func testAFailedAnswerSendShowsInItsOpenDraftAndNotAsANotice() async throws {
        let question = try await draftLastQuestion()
        await sendHeld(question)

        source.settleSend.yield(T3Failure.http(502, "T3 Code is restarting"))
        await until(entry) { entry.sendFailure != nil }
        XCTAssertEqual(entry.sendFailure, "T3 Code is restarting")
        XCTAssertNil(model.notice)
    }

    func testCancellingADraftClearsItsSendFailure() async throws {
        let question = try await draftLastQuestion()
        await sendHeld(question)
        source.settleSend.yield(T3Failure.http(502, "T3 Code is restarting"))
        await until(entry) { entry.sendFailure != nil }

        entry.end()
        XCTAssertTrue(entry.begin(.answer, promptId: question.id))
        XCTAssertNil(entry.sendFailure)
        XCTAssertEqual(entry.debugState, DebugState.TextEntry(kind: .answer, characters: 0))
    }

    func testAnAnswerSendThatFailsAfterItsDraftIsCancelledShowsAsANoticeOnly() async throws {
        let question = try await draftLastQuestion()
        await sendHeld(question)
        entry.end()

        source.settleSend.yield(T3Failure.http(502, "T3 Code is restarting"))
        await until(model) { model.notice != nil }
        XCTAssertEqual(model.notice?.text, "Couldn't do that: T3 Code is restarting")
        XCTAssertTrue(entry.begin(.answer, promptId: question.id))
        XCTAssertNil(entry.sendFailure)
    }

    func testAFailedAnswerSendShowsInItsDraftAgainOnceTheLocalServerReconnects() async throws {
        let question = try await draftLastQuestion()
        await sendHeld(question)
        source.settleSend.yield(T3Failure.http(502, "T3 Code is restarting"))
        await until(entry) { entry.sendFailure != nil }

        source.push(.disconnected(.unreadable))
        await until(model) { model.connection != .live }
        assertDraftKept(away: true)
        XCTAssertNil(entry.sendFailure)

        await clock.waitForSleeper(until: clock.now + T3IsleModel.firstReconnectDelay)
        clock.advance(by: T3IsleModel.firstReconnectDelay)
        await until(model) { model.connection == .live }
        XCTAssertTrue(model.prompts.contains { $0.id == question.id })
        assertDraftKept(away: false)
        XCTAssertEqual(entry.sendFailure, "T3 Code is restarting")
        XCTAssertEqual(entry.sendableAnswer, "5 retries")
    }

    func testAnApprovalStaysAnsweredWhileItsSendIsInFlightPastTheAnsweredExpiry() async throws {
        await until(model) { model.prompts.contains { $0.threadId == "t-question" && $0.isApproval } }
        let approval = try XCTUnwrap(model.prompts.first { $0.threadId == "t-question" && $0.isApproval })
        source.holdsSends = true
        var sends = source.sends.makeAsyncIterator()
        model.respond(approval, decision: .accept)
        _ = await sends.next()

        clock.advance(by: 46)
        await clock.waitForSleeper(until: clock.now + model.tickInterval)
        XCTAssertFalse(model.prompts.contains { $0.id == approval.id })
        source.settleSend.yield(nil)
    }

    func testAnAnswerDraftKeepsItsTextWhenItsMachineDropsOutWhileItsSendIsInFlight() async throws {
        var calls = source.linkedCalls.makeAsyncIterator()
        await calls.next()
        let question = try await draftLastQuestion(on: "wsl-question")
        await sendHeld(question)
        source.linkedRead = LinkedRead(environments: [wsl])
        await nextLinkedRefresh(clock, &calls)
        await until(model) { !model.threads.contains { $0.id == question.threadId } }
        assertDraftKept(away: false)
        XCTAssertTrue(entry.sending)

        source.settleSend.yield(T3Failure.http(502, "T3 Code is restarting"))
        await until(entry) { !entry.sending }
        assertDraftKept(away: true)
        XCTAssertEqual(model.notice?.text, "Couldn't do that: T3 Code is restarting")
    }

    func testAnAnswerDraftStaysWhenT3IsTurnedOff() async throws {
        _ = try await draft(on: "t-question")
        model.apply(T3Preferences(enabled: false))
        assertDraftKept(away: false)
    }
}
