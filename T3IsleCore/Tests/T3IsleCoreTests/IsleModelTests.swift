import Combine
import XCTest
@testable import T3IsleCore

@MainActor
final class IsleModelTests: XCTestCase {
    private let clock = TestClock()

    private func startedModel() async throws -> T3IsleModel {
        let source = ReplaySource(scenario: try Scenario.named("showcase"), clock: clock)
        let model = T3IsleModel(source: source, isDemo: true, clock: clock, opener: { _ in })
        model.start()
        await until(model) { model.prompts.count >= 4 }
        return model
    }

    private func updatedAt(_ threadId: String, in model: T3IsleModel) -> Date? {
        model.threads.first { $0.id == threadId }?.updatedAt
    }

    func testDemoProducesInboxPromptsAndAgents() async throws {
        let model = try await startedModel()
        XCTAssertEqual(model.threads.first?.mood, .needsYou)
        XCTAssertTrue(model.threads.contains { $0.isSnoozed })
        XCTAssertEqual(Set(model.agentGroups.map(\.title)), ["web", "payments-api", "infra"])
        XCTAssertEqual(model.providers.count, 2)
        model.stop()
    }

    func testApprovalIsRemovedOptimistically() async throws {
        let model = try await startedModel()
        let approval = try XCTUnwrap(model.prompts.first { $0.isApproval })
        let before = model.prompts.count
        let sent = updatedAt(approval.threadId, in: model)
        model.respond(approval, decision: .accept)
        XCTAssertEqual(model.prompts.count, before - 1)
        XCTAssertFalse(model.prompts.contains { $0.id == approval.id })
        await until(model) { updatedAt(approval.threadId, in: model) != sent }
        XCTAssertFalse(model.prompts.contains { $0.id == approval.id })
        model.stop()
    }

    func testMultiQuestionRequestSubmitsAfterLastAnswer() async throws {
        let model = try await startedModel()
        let questions = model.prompts.filter { !$0.isApproval }
        XCTAssertEqual(questions.count, 2)
        XCTAssertEqual(questions.map(\.title), ["Retries", "Backoff"])
        let sent = updatedAt(questions[0].threadId, in: model)
        model.answer(questions[0], with: .choices(["5xx"]))
        XCTAssertEqual(model.prompts.filter { !$0.isApproval }.map(\.id), [questions[1].id])
        model.answer(questions[1], with: .text("2 minutes"))
        XCTAssertTrue(model.prompts.filter { !$0.isApproval }.isEmpty)
        await until(model) { updatedAt(questions[0].threadId, in: model) != sent }
        XCTAssertTrue(model.prompts.filter { !$0.isApproval }.isEmpty)
        model.stop()
    }

    func testSettleHidesThreadAndUndoRestoresIt() async throws {
        let model = try await startedModel()
        let thread = try XCTUnwrap(model.threads.first { $0.mood == .replied || $0.mood == .failed })
        model.settle(thread)
        XCTAssertFalse(model.threads.contains { $0.id == thread.id })
        XCTAssertNotNil(model.notice?.undo)
        model.undo()
        XCTAssertTrue(model.threads.contains { $0.id == thread.id })
        model.stop()
    }

    func testClosedPresenceIsAlertWhileQuestionsWait() async throws {
        let model = try await startedModel()
        XCTAssertEqual(model.closedPresence, .alert)
        model.stop()
    }

    func testClosedPresenceClearsWhenDisabled() async throws {
        let model = try await startedModel()
        let (observed, seen) = AsyncStream<ClosedPresence>.makeStream()
        let observer = model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { seen.yield(model.closedPresence) }
        model.apply(T3Preferences(enabled: false))
        _ = await observed.first { $0 == ClosedPresence.none }
        XCTAssertEqual(model.closedPresence, .none)
        observer.cancel()
        model.apply(T3Preferences(enabled: true))
        await until(model) { model.connection == .live }
        XCTAssertEqual(model.closedPresence, .alert)
        model.stop()
    }

    func testApplyingTheDefaultPreferencesStartsAModelThatNeverStarted() async throws {
        let source = ReplaySource(scenario: try Scenario.named("showcase"), clock: clock)
        let model = T3IsleModel(source: source, isDemo: true, clock: clock, opener: { _ in })
        model.apply(T3Preferences())
        await until(model) { model.prompts.count >= 4 }
        XCTAssertEqual(model.connection, .live)
        model.stop()
    }

    func testApplyingTurnedOffPreferencesTwiceKeepsTheModelStopped() async throws {
        let model = try await startedModel()
        let off = T3Preferences(enabled: false)

        model.apply(off)
        model.apply(off)

        XCTAssertFalse(model.isRunning)
        XCTAssertEqual(model.debugState(enabled: false, source: .demo, replay: nil).connection, .off)
    }

    func testDebugStateNamesTheRowLabelOfEachLinkedThread() async throws {
        let source = ReplaySource(scenario: try Scenario.named("linked-rows"), clock: clock)
        let model = T3IsleModel(source: source, isDemo: true, clock: clock, opener: { _ in })
        model.start()
        await until(model) { source.current?.finished == true && model.isCaughtUp(threads: source.threads, providers: source.providers()) }
        model.stop()

        let threads = model.debugState(enabled: true, source: .replay, replay: nil).threads
        let labels = Dictionary(uniqueKeysWithValues: threads.map { ($0.id, [$0.environment, $0.machine]) })
        XCTAssertEqual(labels, ["linked-long": ["Server-PC 1 WSL", "1 WSL"], "linked-short": ["Server-PC 2 WSL", "2 WSL"],
                                "linked-mainpc": ["MainPC", "MainPC"], "linked-local": [nil, nil]])
    }

    func testInterruptMarksCardStopping() async throws {
        let model = try await startedModel()
        let card = try XCTUnwrap(model.allCards.first { $0.state == .working })
        model.interrupt(card.id)
        XCTAssertEqual(model.allCards.first { $0.id == card.id }?.state, .stopping)
        model.stop()
    }
}

final class FixtureSource: T3Source, @unchecked Sendable {
    private let opening: [ShellUpdate]
    private var details: [String: ThreadProjection]
    var projections: [String: ThreadProjection] {
        get { lock.withLock { details } }
        set { lock.withLock { details = newValue } }
    }
    private var continuation: AsyncStream<ShellUpdate>.Continuation?

    init(_ snapshot: ShellSnapshot, projections: [String: ThreadProjection] = [:]) {
        opening = [.snapshot(snapshot)]
        details = projections
    }

    init(opening: [ShellUpdate]) {
        self.opening = opening
        details = [:]
    }

    func push(_ update: ShellUpdate) {
        continuation?.yield(update)
    }

    func updates() async -> AsyncStream<ShellUpdate> {
        let (stream, continuation) = AsyncStream<ShellUpdate>.makeStream()
        self.continuation = continuation
        for update in opening { continuation.yield(update) }
        return stream
    }

    func detail(threadId: String, in environment: String?) async throws -> ThreadProjection {
        if let environment {
            lock.withLock { environments[threadId] = environment }
            linkedDetailRead.yield(threadId)
        }
        guard let projection = projections[threadId] else { throw CancellationError() }
        return projection
    }

    var limits: [ProviderLimits] = []
    private var read: LinkedRead? = LinkedRead()
    var linkedRead: LinkedRead? {
        get { lock.withLock { read } }
        set { lock.withLock { read = newValue } }
    }
    private let lock = NSLock()
    private var environments: [String: String] = [:]
    var detailEnvironments: [String: String] { lock.withLock { environments } }
    let (linkedCalls, linkedCalled) = AsyncStream<Void>.makeStream()
    let (linkedDetailReads, linkedDetailRead) = AsyncStream<String>.makeStream()
    let (sends, sending) = AsyncStream<String?>.makeStream()
    let (sendOutcomes, settleSend) = AsyncStream<Error?>.makeStream()
    private var holding = false
    var holdsSends: Bool {
        get { lock.withLock { holding } }
        set { lock.withLock { holding = newValue } }
    }

    func send(_ command: T3Command, in environment: String?) async throws {
        sending.yield(environment)
        guard holdsSends else { return }
        for await outcome in sendOutcomes {
            if let outcome { throw outcome }
            return
        }
    }

    @MainActor
    func linked() async -> LinkedRead? {
        defer { linkedCalled.yield() }
        return linkedRead
    }
    func environmentId() async -> String? { "env-local" }
    func providers() -> [ProviderLimits] { limits }
    func signOut() async {}
}

@MainActor
func nextLinkedRefresh(_ clock: TestClock, _ calls: inout AsyncStream<Void>.Iterator) async {
    clock.advance(by: T3IsleModel.linkedInterval)
    await calls.next()
}

@MainActor
final class ProviderRefreshTests: XCTestCase {
    func testASnapshotRefreshesUsageLimitsWithoutWaitingForATick() async throws {
        let snapshot = try WireDecoder.make().decode(ShellSnapshot.self, from: Fixture.data("shell.json"))
        let source = FixtureSource(ShellSnapshot(threads: [], projects: snapshot.projects))
        let model = T3IsleModel(source: source, clock: TestClock(), opener: { _ in })
        model.start()
        await until(model) { model.connection == .live }
        XCTAssertEqual(model.providers, [])
        let limits = try XCTUnwrap(UsageLimitsReader.parse(Fixture.data("provider-claude.json"), id: "claudeAgent", previous: []))
        source.limits = [limits]
        source.push(.snapshot(snapshot))
        await until(model) { !model.threads.isEmpty }
        XCTAssertEqual(model.providers, [limits])
        model.stop()
    }
}

@MainActor
final class UnreadableSnapshotTests: XCTestCase {
    func testUnreadableSnapshotTakesTheModelOffline() async throws {
        let broken: [String: Any] = ["kind": "snapshot", "snapshot": ["snapshotSequence": 1, "threads": [] as [Any]]]
        let updates = T3ServerClient.shellUpdates(broken)
        guard case .unreadable(.snapshot, let reason)? = updates.first else {
            return XCTFail("unreadable snapshot expected, got \(updates)")
        }
        XCTAssertTrue(reason.contains("projects"), reason)
        let model = T3IsleModel(source: FixtureSource(opening: updates), clock: TestClock(), opener: { _ in })
        model.start()
        await until(model) { model.connection != .connecting }
        XCTAssertEqual(model.connection, .offline(T3Failure.unreadable.localizedDescription))
        model.stop()
    }

    func testUnreadableThreadUpdateKeepsTheModelLive() async throws {
        let source = FixtureSource(ShellSnapshot(threads: [], projects: []))
        let model = T3IsleModel(source: source, clock: TestClock(), opener: { _ in })
        model.start()
        await until(model) { model.connection == .live }
        let fixture = try WireDecoder.make().decode(ShellSnapshot.self, from: Fixture.data("shell.json"))
        let shell = try XCTUnwrap(fixture.threads.first { !$0.isSubagent && !$0.isSideChat })
        source.push(.unreadable(.threadUpdated, reason: "missing title"))
        source.push(.threadUpdated(shell, archived: false))
        await until(model) { !model.threads.isEmpty }
        XCTAssertEqual(model.connection, .live)
        model.stop()
    }
}

@MainActor
final class IdlePresenceTests: XCTestCase {
    private func started(with threads: [ThreadShell]) -> (T3IsleModel, FixtureSource) {
        let source = FixtureSource(ShellSnapshot(threads: threads, projects: []))
        let model = T3IsleModel(source: source, clock: TestClock(), opener: { _ in })
        model.start()
        return (model, source)
    }

    func testNothingShowsBeforeTheFirstSnapshot() {
        let (model, _) = started(with: [])
        XCTAssertEqual(model.connection, .connecting)
        XCTAssertEqual(model.closedPresence, .none)
        model.stop()
    }

    func testConnectedWithNoThreadsIsIdle() async {
        let (model, _) = started(with: [])
        await until(model) { model.connection == .live }
        XCTAssertEqual(model.closedPresence, .idle)
        model.stop()
    }

    func testConnectedWithOnlyHiddenSubagentsIsIdle() async throws {
        let snapshot = try WireDecoder.make().decode(ShellSnapshot.self, from: Fixture.data("shell.json"))
        let subagents = snapshot.threads.filter(\.isSubagent)
        XCTAssertFalse(subagents.isEmpty)
        let (model, _) = started(with: subagents)
        await until(model) { model.connection == .live }
        XCTAssertTrue(model.threads.isEmpty)
        XCTAssertEqual(model.closedPresence, .idle)
        model.stop()
    }

    func testDisconnectingClearsIdle() async {
        let (model, source) = started(with: [])
        await until(model) { model.closedPresence == .idle }
        source.push(.disconnected(.notRunning))
        await until(model) { model.connection != .live }
        XCTAssertEqual(model.closedPresence, .none)
        model.stop()
    }

    func testDisconnectingHidesThreadsLeftFromBeforeTheDisconnect() async throws {
        let snapshot = try WireDecoder.make().decode(ShellSnapshot.self, from: Fixture.data("shell.json"))
        let (model, source) = started(with: snapshot.threads)
        await until(model) { !model.threads.isEmpty }
        XCTAssertNotEqual(model.closedPresence, .none)
        source.push(.disconnected(.notRunning))
        await until(model) { model.connection != .live }
        XCTAssertFalse(model.threads.isEmpty)
        XCTAssertEqual(model.closedPresence, .none)
        model.stop()
    }

    func testDisablingClearsIdle() async {
        let (model, _) = started(with: [])
        await until(model) { model.closedPresence == .idle }
        model.apply(T3Preferences(enabled: false))
        XCTAssertEqual(model.closedPresence, .none)
        model.stop()
    }
}

@MainActor
final class SubagentVisibilityTests: XCTestCase {
    private var snapshot: ShellSnapshot!
    private var source: FixtureSource!
    private let clock = TestClock()
    private let (opened, opening) = AsyncStream<URL>.makeStream()

    override func setUp() async throws {
        snapshot = try WireDecoder.make().decode(ShellSnapshot.self, from: Fixture.data("shell.json"))
        let question = try WireDecoder.make()
            .decode(ThreadDetailEnvelope.self, from: Fixture.data("detail-question.json")).projection
        let projections = Dictionary(uniqueKeysWithValues: ["t-subagent", "t-side-chat"].map { id in
            var projection = question
            projection.thread.id = id
            for index in projection.runtimeRequests.indices {
                projection.runtimeRequests[index].id = "\(id)-\(projection.runtimeRequests[index].id)"
            }
            for index in projection.turnItems.indices {
                projection.turnItems[index].requestId = projection.turnItems[index].requestId.map { "\(id)-\($0)" }
            }
            return (id, projection)
        })
        source = FixtureSource(snapshot, projections: projections)
    }

    private func model() async throws -> T3IsleModel {
        let model = T3IsleModel(source: source, clock: clock, opener: { [opening] url in opening.yield(url) })
        model.start()
        await until(model) { !model.threads.isEmpty }
        return model
    }

    private func shell(_ id: String) throws -> ThreadShell {
        try XCTUnwrap(snapshot.threads.first { $0.id == id })
    }

    private func ask(_ id: String) throws {
        var asking = try shell(id)
        asking.activityRunStatus = "waiting"
        asking.pendingRuntimeRequest = PendingRequestSummary(id: "\(id)-req-q", kind: "user_input")
        source.push(.threadUpdated(asking, archived: false))
    }

    private func resolve(_ id: String) throws {
        source.push(.threadUpdated(try shell(id), archived: false))
    }

    private func assertWaitingOnYouOnly(_ model: T3IsleModel, _ id: String) throws {
        let thread = try XCTUnwrap(model.threads.first { $0.id == id })
        XCTAssertEqual(thread.mood, .needsYou)
        XCTAssertFalse(thread.isSnoozed)
        XCTAssertEqual(model.workingCount, 2)
        XCTAssertTrue(model.needsAttention)
        XCTAssertTrue(model.prompts.allSatisfy { $0.threadId == id })
        XCTAssertEqual(model.allCards.first { $0.id == id }?.state, .needsYou)
    }

    private func assertHasAPromptFor(_ model: T3IsleModel, _ id: String) async throws {
        await until(model) { model.prompts.contains { $0.threadId == id } }
        XCTAssertEqual(Set(model.prompts.map(\.requestId)), ["\(id)-req-cmd", "\(id)-req-q"])
    }

    private func assertHiddenAgain(_ model: T3IsleModel, _ id: String) async throws {
        await until(model) { !shownIds(model).contains(id) }
        XCTAssertTrue(model.prompts.isEmpty)
        XCTAssertEqual(model.workingCount, 2)
        clock.advance(by: 2)
        await until(model) { model.detail(for: id) == nil }
    }

    private func shownIds(_ model: T3IsleModel) -> Set<String> {
        Set(model.threads.map(\.id) + model.allCards.map(\.id))
    }

    func testSubagentThreadsHiddenByDefault() async throws {
        let model = try await model()
        let ids = shownIds(model)
        XCTAssertTrue(ids.contains("t-working"))
        XCTAssertFalse(ids.contains("t-subagent"))
        XCTAssertFalse(ids.contains("t-delegated"))
        XCTAssertEqual(model.workingCount, 2)
        model.stop()
    }

    func testSideChatsHiddenByDefault() async throws {
        let model = try await model()
        XCTAssertFalse(shownIds(model).contains("t-side-chat"))
        XCTAssertEqual(model.workingCount, 2)
        model.stop()
    }

    func testShowSubagentsSettingKeepsSideChatsHidden() async throws {
        let model = try await model()
        model.apply(T3Preferences(showSubagents: true))
        let ids = shownIds(model)
        XCTAssertTrue(ids.contains("t-subagent"))
        XCTAssertFalse(ids.contains("t-side-chat"))
        XCTAssertEqual(model.workingCount, 4)
        model.stop()
    }

    func testSettingShowsSubagentThreads() async throws {
        let model = try await model()
        model.apply(T3Preferences(showSubagents: true))
        let ids = shownIds(model)
        XCTAssertTrue(ids.isSuperset(of: ["t-working", "t-subagent", "t-delegated"]))
        XCTAssertEqual(model.workingCount, 4)
        model.apply(T3Preferences())
        XCTAssertFalse(shownIds(model).contains("t-subagent"))
        model.stop()
    }

    func testHiddenSubagentShowsInWaitingOnYouOnlyWhileItAsks() async throws {
        let model = try await model()
        XCTAssertFalse(shownIds(model).contains("t-subagent"))
        try ask("t-subagent")
        try await assertHasAPromptFor(model, "t-subagent")
        try assertWaitingOnYouOnly(model, "t-subagent")
        try resolve("t-subagent")
        try await assertHiddenAgain(model, "t-subagent")
        model.stop()
    }

    func testHiddenSideChatShowsInWaitingOnYouOnlyWhileItAsks() async throws {
        let model = try await model()
        XCTAssertFalse(shownIds(model).contains("t-side-chat"))
        try ask("t-side-chat")
        try await assertHasAPromptFor(model, "t-side-chat")
        try assertWaitingOnYouOnly(model, "t-side-chat")
        try resolve("t-side-chat")
        try await assertHiddenAgain(model, "t-side-chat")
        model.stop()
    }

    func testOpeningAnAskingSubagentOpensThatThread() async throws {
        let model = try await model()
        try ask("t-subagent")
        try await assertHasAPromptFor(model, "t-subagent")
        let prompt = try XCTUnwrap(model.prompts.first)
        model.open(prompt.threadId)
        let url = await opened.first { _ in true }
        XCTAssertEqual(url?.absoluteString, "t3code://threads/env-local/t-subagent")
        model.stop()
    }

    func testShowSubagentsSettingStillShowsWorkingSubagentsAndAskingSideChats() async throws {
        let model = try await model()
        model.apply(T3Preferences(showSubagents: true))
        try ask("t-side-chat")
        try await assertHasAPromptFor(model, "t-side-chat")
        XCTAssertEqual(model.threads.first { $0.id == "t-subagent" }?.mood, .working)
        XCTAssertEqual(model.threads.first { $0.id == "t-side-chat" }?.mood, .needsYou)
        try resolve("t-side-chat")
        await until(model) { !shownIds(model).contains("t-side-chat") }
        XCTAssertTrue(shownIds(model).contains("t-subagent"))
        model.stop()
    }
}

@MainActor
final class LinkedEnvironmentModelTests: XCTestCase {
    private let clock = TestClock()
    private let wsl = LinkedEnvironment(id: "env-wsl", label: "WSL")
    private let (opened, opening) = AsyncStream<URL>.makeStream()

    private func source() throws -> FixtureSource {
        let local = try WireDecoder.make().decode(ShellSnapshot.self, from: Fixture.data("shell.json"))
        let remoteDetail = try T3ServerClient.relaySnapshot(LinkedFixtures.chunkValues("linked-detail.json"))
        return FixtureSource(local, projections: ["wsl-question": remoteDetail])
    }

    private func wslRead(questionStatus: String = "waiting") throws -> LinkedRead {
        let threads = try LinkedFixtures.threads(in: wsl).map { shell in
            var shell = shell
            if shell.id == "wsl-question" { shell.status = questionStatus }
            return shell
        }
        return LinkedRead(reachable: [wsl.id], answered: [wsl.id], threads: threads, projects: try LinkedFixtures.projects())
    }

    private func model(_ source: FixtureSource) -> T3IsleModel {
        let model = T3IsleModel(source: source, clock: clock, opener: { [opening] url in opening.yield(url) })
        model.start()
        return model
    }

    func testLinkedThreadsJoinLocalOnesWithTheirMachineLabel() async throws {
        let source = try source()
        source.linkedRead = try wslRead()
        let model = model(source)
        await until(model) { model.threads.contains { $0.id == "wsl-replied" } && model.threads.contains { $0.id == "t-working" } }

        let remote = try XCTUnwrap(model.threads.first { $0.id == "wsl-replied" })
        XCTAssertEqual(remote.environment, wsl)
        XCTAssertEqual(remote.project, "deploy-tools")
        XCTAssertEqual(remote.mood, .replied)
        XCTAssertNil(model.threads.first { $0.id == "t-working" }?.environment)
        XCTAssertFalse(model.threads.contains { $0.id == "thread:delegated-task:review" })
        XCTAssertFalse(model.allCards.contains { $0.id == "thread:delegated-task:review" })
        model.stop()
    }

    func testLinkedRowsDropTheWordsEveryMachineNameStartsWith() async throws {
        let machines = try await machineLabels(named: ["Server-PC 1 WSL", "Server-PC 2 WSL", "Server-PC Windows"])
        XCTAssertEqual(machines, ["1 WSL", "2 WSL", "Windows"])
    }

    func testLinkedRowsKeepMachineNamesThatShareNoWholeWord() async throws {
        let machines = try await machineLabels(named: ["MacBook Pro", "Mac mini"])
        XCTAssertEqual(machines, ["MacBook Pro", "Mac mini"])
    }

    func testLinkedRowsKeepTheNameOfTheOnlyMachine() async throws {
        let machines = try await machineLabels(named: ["Server-PC 1 WSL"])
        XCTAssertEqual(machines, ["Server-PC 1 WSL"])
    }

    func testLinkedRowsKeepAMachineNameThatIsAllSharedWords() async throws {
        let machines = try await machineLabels(named: ["Server-PC", "Server-PC 1 WSL", "Server-PC 2 WSL"])
        XCTAssertEqual(machines, ["Server-PC", "1 WSL", "2 WSL"])
    }

    func testLinkedRowsDropSharedWordsWithinEachGroupOfMachineNames() async throws {
        let machines = try await machineLabels(named: ["Server-PC 1 WSL", "Server-PC 2 WSL", "MainPC"])
        XCTAssertEqual(machines, ["1 WSL", "2 WSL", "MainPC"])
    }

    func testLinkedRowsKeepTheirLabelWhileAnotherLinkedMachineHasNoThreads() async throws {
        let listed = ["Server-PC 1 WSL", "Server-PC 2 WSL"].enumerated().map {
            LinkedEnvironment(id: "env-\($0.offset)", label: $0.element)
        }
        let machines = try await machineLabels(on: [listed[0]], listed: listed)
        XCTAssertEqual(machines, ["1 WSL"])
    }

    func testLinkedRowsTakeTheListedNameOfTheirMachine() async throws {
        let listed = [LinkedEnvironment(id: "env-0", label: "Server-PC 1 WSL"),
                      LinkedEnvironment(id: "env-1", label: "Server-PC 2 WSL")]
        let stale = LinkedEnvironment(id: "env-0", label: "Old WSL")
        let machines = try await machineLabels(on: [stale, listed[1]], listed: listed)
        XCTAssertEqual(machines, ["1 WSL", "2 WSL"])
    }

    func testLinkedRowsNeverShortenAMachineNameToAnotherMachinesName() async throws {
        let machines = try await machineLabels(named: ["Server-PC", "Server-PC Server-PC"])
        XCTAssertEqual(machines, ["Server-PC", "Server-PC Server-PC"])
    }

    func testLinkedRowsNeverShortenTwoMachineNamesToTheSameLabel() async throws {
        let listed = ["Home WSL", "Home Mac", "Work WSL", "Work Mac"].enumerated().map {
            LinkedEnvironment(id: "env-\($0.offset)", label: $0.element)
        }
        let machines = try await machineLabels(on: listed, listed: listed)
        XCTAssertEqual(machines, ["Home WSL", "Home Mac", "Work WSL", "Work Mac"])
    }

    func testLinkedRowsRestoreAGroupWhoseLabelMatchesAFullNameRestoredForAnotherClash() async throws {
        let listed = ["Z Y A", "Z Q", "Y A", "Y B", "X A", "X C"].enumerated().map {
            LinkedEnvironment(id: "env-\($0.offset)", label: $0.element)
        }
        let machines = try await machineLabels(on: listed, listed: listed)
        XCTAssertEqual(machines, ["Z Y A", "Z Q", "Y A", "Y B", "X A", "X C"])
    }

    func testLinkedRowsKeepEveryFullNameInEachGroupWhereOneLabelClashes() async throws {
        let listed = ["Home WSL", "Home Mac", "Work WSL", "Work Linux"].enumerated().map {
            LinkedEnvironment(id: "env-\($0.offset)", label: $0.element)
        }
        let machines = try await machineLabels(on: listed, listed: listed)
        XCTAssertEqual(machines, ["Home WSL", "Home Mac", "Work WSL", "Work Linux"])
    }

    func testLinkedRowsShortenAGroupWithNoClashNextToAGroupThatClashes() async throws {
        let listed = ["Home WSL", "Home Mac", "WSL", "Server-PC 1", "Server-PC 2"].enumerated().map {
            LinkedEnvironment(id: "env-\($0.offset)", label: $0.element)
        }
        let machines = try await machineLabels(on: listed, listed: listed)
        XCTAssertEqual(machines, ["Home WSL", "Home Mac", "WSL", "1", "2"])
    }

    func testLinkedRowsPickOneNameForAMachineThatCarriesTwo() {
        let names = [LinkedEnvironment(id: "env-0", label: "Spare"), LinkedEnvironment(id: "env-0", label: "Server-PC")]
        XCTAssertEqual(InboxBuilder.machineLabels(names), ["env-0": "Server-PC"])
        XCTAssertEqual(InboxBuilder.machineLabels(names.reversed()), ["env-0": "Server-PC"])
    }

    private func machineLabels(named names: [String]) async throws -> [String?] {
        try await machineLabels(on: names.enumerated().map { LinkedEnvironment(id: "env-\($0.offset)", label: $0.element) })
    }

    private func machineLabels(on environments: [LinkedEnvironment], listed: [LinkedEnvironment] = []) async throws -> [String?] {
        let template = try XCTUnwrap(LinkedFixtures.threads(in: wsl).first { $0.id == "wsl-replied" })
        let threads = environments.enumerated().map { index, environment in
            var shell = template
            shell.id = "row-\(index)"
            shell.linkedEnvironment = environment
            return shell
        }
        let source = try source()
        let reachable = Set(environments.map(\.id))
        source.linkedRead = LinkedRead(environments: listed, reachable: reachable, answered: reachable, threads: threads,
                                       projects: try LinkedFixtures.projects())
        let model = model(source)
        await until(model) { threads.allSatisfy { shell in model.threads.contains { $0.id == shell.id } } }
        model.stop()
        return threads.map { shell in model.threads.first { $0.id == shell.id }?.machine }
    }

    func testAQuestionOnALinkedThreadReadsAndAnswersThroughItsEnvironment() async throws {
        let source = try source()
        source.linkedRead = try wslRead()
        let model = model(source)
        await until(model) { model.prompts.contains { $0.threadId == "wsl-question" } }

        XCTAssertEqual(model.threads.first { $0.id == "wsl-question" }?.mood, .needsYou)
        XCTAssertEqual(source.detailEnvironments["wsl-question"], "env-wsl")
        let questions = model.prompts.filter { $0.threadId == "wsl-question" && !$0.isApproval }
        XCTAssertFalse(questions.isEmpty)
        for question in questions { model.answer(question, with: .text("5 retries")) }
        var sends = source.sends.makeAsyncIterator()
        let environment = await sends.next()
        XCTAssertEqual(environment, "env-wsl")
        model.open("wsl-replied")
        var urls = opened.makeAsyncIterator()
        let url = await urls.next()
        XCTAssertEqual(url?.absoluteString, "t3code://threads/env-wsl/wsl-replied")
        model.open("t-working")
        let local = await urls.next()
        XCTAssertEqual(local?.absoluteString, "t3code://threads/env-local/t-working")
        model.stop()
    }

    func testAClosedNotchReadsDetailOnlyForTheLinkedThreadThatNeedsYou() async throws {
        let source = try source()
        source.linkedRead = try wslRead()
        let model = model(source)
        var calls = source.linkedCalls.makeAsyncIterator()
        var reads = source.linkedDetailReads.makeAsyncIterator()
        await calls.next()
        let first = await reads.next()
        XCTAssertEqual(first, "wsl-question")

        await nextLinkedRefresh(clock, &calls)
        let second = await reads.next()
        XCTAssertEqual(second, "wsl-question")

        model.expanded = true
        let shown = await reads.next()
        XCTAssertEqual(shown, "wsl-watching")
        model.stop()
    }

    func testClosingTheNotchForgetsDetailOfLinkedThreadsThatNoLongerNeedIt() async throws {
        let source = try source()
        var watching = try XCTUnwrap(source.projections["wsl-question"])
        watching.thread.id = "wsl-watching"
        source.projections["wsl-watching"] = watching
        source.linkedRead = try wslRead()
        let model = model(source)
        await until(model) { model.detail(for: "wsl-question") != nil }

        model.expanded = true
        await until(model) { model.detail(for: "wsl-watching") != nil }
        model.expanded = false

        XCTAssertNil(model.detail(for: "wsl-watching"))
        XCTAssertNotNil(model.detail(for: "wsl-question"))
        model.stop()
    }

    func testClosingTheNotchStopsDetailReadsForASelectedLinkedThreadThatDoesNotNeedYou() async throws {
        let source = try watchingSource(branch: "main")
        let model = model(source)
        var calls = source.linkedCalls.makeAsyncIterator()
        var reads = source.linkedDetailReads.makeAsyncIterator()
        await closeOnSelectedWatching(model, &calls, &reads)

        await nextLinkedRefresh(clock, &calls)
        let next = await reads.next()
        XCTAssertEqual(next, "wsl-question")
        XCTAssertNotNil(model.detail(for: "wsl-watching"))
        model.stop()
    }

    func testClosingTheNotchKeepsTheDetailOfTheCardShownWithoutATap() async throws {
        let source = FixtureSource(ShellSnapshot(threads: [], projects: []),
                                   projections: try source().projections)
        var watching = try XCTUnwrap(source.projections["wsl-question"])
        watching.thread.id = "wsl-watching"
        source.projections["wsl-watching"] = watching
        source.linkedRead = try wslRead(questionStatus: "running")
        let model = model(source)
        model.expanded = true
        await until(model) { model.allCards.allSatisfy { model.detail(for: $0.id) != nil } && model.allCards.count == 2 }
        let shown = try XCTUnwrap(model.selectedCard?.id)
        let other = try XCTUnwrap(model.allCards.first { $0.id != shown }?.id)

        model.expanded = false
        XCTAssertNotNil(model.detail(for: shown))
        XCTAssertNil(model.detail(for: other))
        model.stop()
    }

    private func closeOnSelectedWatching(_ model: T3IsleModel, _ calls: inout AsyncStream<Void>.Iterator,
                                         _ reads: inout AsyncStream<String>.Iterator) async {
        await calls.next()
        let first = await reads.next()
        XCTAssertEqual(first, "wsl-question")
        model.expanded = true
        let shown = await reads.next()
        XCTAssertEqual(shown, "wsl-watching")
        await until(model) { model.detail(for: "wsl-watching") != nil }
        model.select("wsl-watching")
        model.expanded = false
        await nextLinkedRefresh(clock, &calls)
        let closed = await reads.next()
        XCTAssertEqual(closed, "wsl-question")
    }

    private func watchingSource(branch: String) throws -> FixtureSource {
        let source = try source()
        var watching = try XCTUnwrap(source.projections["wsl-question"])
        watching.thread.id = "wsl-watching"
        watching.thread.branch = branch
        source.projections["wsl-watching"] = watching
        source.linkedRead = try wslRead()
        return source
    }

    func testReopeningTheNotchKeepsTheSelectedLinkedCardUntilItsRefetchReturns() async throws {
        let source = try watchingSource(branch: "before")
        let model = model(source)
        var calls = source.linkedCalls.makeAsyncIterator()
        var reads = source.linkedDetailReads.makeAsyncIterator()
        await closeOnSelectedWatching(model, &calls, &reads)
        XCTAssertEqual(model.detail(for: "wsl-watching")?.branch, "before")

        source.projections["wsl-watching"]?.thread.branch = "after"
        model.expanded = true
        XCTAssertEqual(model.detail(for: "wsl-watching")?.branch, "before")
        let refetch = await reads.next()
        XCTAssertEqual(refetch, "wsl-watching")
        await until(model) { model.detail(for: "wsl-watching")?.branch == "after" }
        model.stop()
    }

    func testReadingALinkedThreadAheadOfItsScheduledReadDropsTheScheduledOne() async throws {
        let source = try watchingSource(branch: "main")
        let start = clock.now
        let model = model(source)
        var calls = source.linkedCalls.makeAsyncIterator()
        await calls.next()
        await until(model) { model.prompts.contains { $0.threadId == "wsl-question" } }

        source.projections["wsl-question"]?.thread.branch = "after"
        await nextLinkedRefresh(clock, &calls)
        await until(model) { model.detail(for: "wsl-question")?.branch == "after" }
        await clock.waitForSleeper(until: start + T3IsleModel.linkedInterval + 1.5)
        clock.advance(by: 1.5)
        let scheduled = start + 2 * T3IsleModel.linkedInterval
        await clock.waitForSleeper(until: scheduled)

        model.expanded = true
        XCTAssertFalse(clock.deadlines.contains(scheduled))
        model.stop()
    }

    func testAPlanThatFinishedWhileTheNotchWasClosedRaisesNoLateBanner() async throws {
        let source = try watchingSource(branch: "main")
        let model = model(source)
        var calls = source.linkedCalls.makeAsyncIterator()
        var reads = source.linkedDetailReads.makeAsyncIterator()
        await closeOnSelectedWatching(model, &calls, &reads)
        XCTAssertEqual(model.detail(for: "wsl-watching")?.plan?.isComplete, false)

        try completePlan(of: "wsl-watching", in: source)
        model.expanded = true
        await until(model) { model.detail(for: "wsl-watching")?.plan?.isComplete == true }
        XCTAssertNil(model.banner)
        model.stop()
    }

    func testALinkedPlanThatFinishedAfterAClosedNotchQuestionRaisesNoLateBanner() async throws {
        try await finishPlanAfterAClosedNotchQuestion(selecting: "wsl-watching", keepsDetail: false)
    }

    func testASelectedLinkedPlanThatFinishedAfterAClosedNotchQuestionRaisesNoLateBanner() async throws {
        try await finishPlanAfterAClosedNotchQuestion(selecting: "wsl-question", keepsDetail: true)
    }

    private func finishPlanAfterAClosedNotchQuestion(selecting selected: String, keepsDetail: Bool) async throws {
        let source = try source()
        source.linkedRead = try wslRead()
        let projection = try XCTUnwrap(source.projections["wsl-question"])
        let model = model(source)
        var calls = source.linkedCalls.makeAsyncIterator()
        var reads = source.linkedDetailReads.makeAsyncIterator()
        await calls.next()
        await until(model) { model.detail(for: "wsl-question")?.plan?.isComplete == false }
        model.select(selected)

        source.projections = [:]
        source.linkedRead = try wslRead(questionStatus: "running")
        await nextLinkedRefresh(clock, &calls)
        await nextRead(of: "wsl-question", &reads)
        await nextRead(of: "wsl-question", &reads)
        await until(model) { model.threads.first { $0.id == "wsl-question" }?.mood == .working }
        XCTAssertEqual(model.selectedCard?.id, selected)
        XCTAssertEqual(model.detail(for: "wsl-question") != nil, keepsDetail)

        source.projections["wsl-question"] = projection
        try completePlan(of: "wsl-question", in: source)
        model.expanded = true
        clock.advance(by: T3IsleModel.linkedInterval)
        await until(model) { model.detail(for: "wsl-question")?.plan?.isComplete == true }
        XCTAssertNil(model.banner)
        model.stop()
    }

    private func nextRead(of threadId: String, _ reads: inout AsyncStream<String>.Iterator) async {
        while let read = await reads.next(), read != threadId {}
    }

    private func completePlan(of threadId: String, in source: FixtureSource) throws {
        var finished = try XCTUnwrap(source.projections[threadId])
        finished.plans = finished.plans.map { plan in
            var plan = plan
            plan.steps = plan.steps?.map { PlanStep(id: $0.id, text: $0.text, status: "completed") }
            return plan
        }
        source.projections[threadId] = finished
    }

    func testASelectedLinkedThreadThatNeedsYouKeepsItsDetailReadsWithTheNotchClosed() async throws {
        let source = try source()
        source.linkedRead = try wslRead()
        let model = model(source)
        var calls = source.linkedCalls.makeAsyncIterator()
        var reads = source.linkedDetailReads.makeAsyncIterator()
        await calls.next()
        let first = await reads.next()
        XCTAssertEqual(first, "wsl-question")

        model.expanded = true
        let shown = await reads.next()
        XCTAssertEqual(shown, "wsl-watching")
        model.select("wsl-question")
        model.expanded = false

        await nextLinkedRefresh(clock, &calls)
        let next = await reads.next()
        XCTAssertEqual(next, "wsl-question")
        XCTAssertNotNil(model.detail(for: "wsl-question"))
        model.stop()
    }

    func testAnAnsweredLinkedQuestionDoesNotComeBackWithTheNextOne() async throws {
        let source = try source()
        source.linkedRead = try wslRead()
        let model = model(source)
        var calls = source.linkedCalls.makeAsyncIterator()
        await calls.next()
        await until(model) { model.prompts.contains { $0.threadId == "wsl-question" } }

        source.projections = [:]
        source.linkedRead = try wslRead(questionStatus: "running")
        await nextLinkedRefresh(clock, &calls)
        await until(model) { model.threads.first { $0.id == "wsl-question" }?.mood == .working }

        source.linkedRead = try wslRead()
        await nextLinkedRefresh(clock, &calls)
        await until(model) { model.threads.first { $0.id == "wsl-question" }?.mood == .needsYou }
        XCTAssertFalse(model.prompts.contains { $0.threadId == "wsl-question" })
        model.stop()
    }

    func testAnUnreachableLinkLeavesLocalThreadsAndIsRetriedOnTheNextRefresh() async throws {
        let source = try source()
        let model = model(source)
        var calls = source.linkedCalls.makeAsyncIterator()
        await calls.next()
        await until(model) { model.threads.contains { $0.id == "t-working" } }
        XCTAssertFalse(model.threads.contains { $0.environment != nil })

        source.linkedRead = try wslRead()
        await nextLinkedRefresh(clock, &calls)
        await until(model) { model.threads.contains { $0.id == "wsl-replied" } }
        XCTAssertTrue(model.threads.contains { $0.id == "t-working" })
        model.stop()
    }

    func testEveryLinkedRefreshInARowReadsTheLinkedMachinesAgain() async throws {
        let source = try source()
        source.linkedRead = nil
        let model = model(source)
        var calls = source.linkedCalls.makeAsyncIterator()
        await calls.next()
        for _ in 0..<300 { await nextLinkedRefresh(clock, &calls) }
        model.stop()
    }

    func testAFailedReadKeepsTheRowsItCouldNotRefresh() async throws {
        let source = try source()
        source.linkedRead = try wslRead()
        let model = model(source)
        var calls = source.linkedCalls.makeAsyncIterator()
        await calls.next()
        await until(model) { model.threads.contains { $0.id == "wsl-replied" } }

        source.linkedRead = nil
        await nextLinkedRefresh(clock, &calls)
        source.linkedRead = LinkedRead(reachable: [wsl.id])
        await nextLinkedRefresh(clock, &calls)
        XCTAssertEqual(model.threads.first { $0.id == "wsl-replied" }?.project, "deploy-tools")

        source.linkedRead = LinkedRead()
        await nextLinkedRefresh(clock, &calls)
        await until(model) { !model.threads.contains { $0.environment != nil } }
        model.stop()
    }
}
