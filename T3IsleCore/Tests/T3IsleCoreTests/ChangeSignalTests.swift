import Combine
import Foundation
@testable import T3IsleCore
import XCTest

final class ChangeSignalTests: XCTestCase {
    @MainActor
    func testASettingWrittenOnAnotherThreadArrivesOnTheMainThread() async {
        let (updates, writer) = AsyncStream<Void>.makeStream()
        let (arrivals, arrival) = AsyncStream<Bool>.makeStream()
        let observer = ChangeSignal.onMainRunLoop { updates }.sink { arrival.yield(Thread.isMainThread) }
        defer { observer.cancel() }

        Thread.detachNewThread { writer.yield() }

        var received = arrivals.makeAsyncIterator()
        let arrivedOnMain = await received.next()
        XCTAssertEqual(arrivedOnMain, true)
    }

    @MainActor
    func testAWriteRightAfterSubscribingArrives() async {
        let settings = ObservedSettings()
        let (arrivals, arrival) = AsyncStream<Void>.makeStream()
        let observer = ChangeSignal.onMainRunLoop { settings.observe() }.sink { arrival.yield() }
        defer { observer.cancel() }

        settings.write()

        var received = arrivals.makeAsyncIterator()
        await received.next()
    }

    @MainActor
    func testCancellingTheSubscriptionEndsTheUpdates() async {
        let (updates, writer) = AsyncStream<Void>.makeStream()
        let (endings, ending) = AsyncStream<Void>.makeStream()
        writer.onTermination = { _ in ending.yield() }
        let observer = ChangeSignal.onMainRunLoop { updates }.sink {}

        observer.cancel()

        var ended = endings.makeAsyncIterator()
        await ended.next()
    }

    func testAnUpdateWaitsWhileTheMainRunLoopRunsInAnotherCommonMode() {
        let tracking = RunLoop.Mode("ChangeSignalTests.tracking")
        let trackingSource = Port()
        CFRunLoopAddCommonMode(CFRunLoopGetMain(), CFRunLoopMode(tracking.rawValue as CFString))
        RunLoop.main.add(trackingSource, forMode: tracking)
        defer { RunLoop.main.remove(trackingSource, forMode: tracking) }
        let update = SingleUpdate()
        var arrivals = 0
        let observer = ChangeSignal.onMainRunLoop { update.stream() }.sink { arrivals += 1 }
        defer { observer.cancel() }

        while !update.relayed { RunLoop.main.run(mode: tracking, before: .distantPast) }
        RunLoop.main.run(mode: tracking, before: .distantPast)
        XCTAssertEqual(arrivals, 0)

        RunLoop.main.run(mode: .default, before: .distantPast)
        XCTAssertEqual(arrivals, 1)
    }

    @MainActor
    func testTheFirstUpdateArrivesWhenSubscribingOffTheMainThread() async {
        let (updates, writer) = AsyncStream<Void>.makeStream()
        writer.yield()
        let (arrivals, arrival) = AsyncStream<Void>.makeStream()
        let subscriber = RequestsAfterExecutorTurns { arrival.yield() }
        let signal = ChangeSignal.onMainRunLoop { updates }
        defer { subscriber.cancel() }

        Thread.detachNewThread { signal.subscribe(subscriber) }

        var received = arrivals.makeAsyncIterator()
        await received.next()
    }
}

private final class SingleUpdate: @unchecked Sendable {
    private let lock = NSLock()
    private var pulls = 0

    var relayed: Bool {
        lock.withLock { pulls > 1 }
    }

    func stream() -> AsyncStream<Void> {
        AsyncStream(unfolding: { [self] in
            lock.withLock {
                pulls += 1
                return pulls == 1 ? () : nil
            }
        })
    }
}

private final class RequestsAfterExecutorTurns: Subscriber, @unchecked Sendable {
    typealias Input = Void
    typealias Failure = Never

    private let arrived: () -> Void
    private let lock = NSLock()
    private var subscription: Subscription?

    init(arrived: @escaping () -> Void) {
        self.arrived = arrived
    }

    func receive(subscription: Subscription) {
        lock.withLock { self.subscription = subscription }
        waitForAMainActorTurnFromTheGlobalExecutor()
        waitForAMainActorTurnFromTheGlobalExecutor()
        subscription.request(.unlimited)
    }

    private func waitForAMainActorTurnFromTheGlobalExecutor() {
        let turn = DispatchSemaphore(value: 0)
        Task.detached { await MainActor.run { turn.signal() } }
        turn.wait()
    }

    func receive(_ input: Void) -> Subscribers.Demand {
        arrived()
        return .none
    }

    func receive(completion: Subscribers.Completion<Never>) {}

    func cancel() {
        lock.withLock { subscription }?.cancel()
    }
}

private final class ObservedSettings: @unchecked Sendable {
    private var writer: AsyncStream<Void>.Continuation?

    func observe() -> AsyncStream<Void> {
        let (updates, writer) = AsyncStream<Void>.makeStream()
        self.writer = writer
        return updates
    }

    func write() {
        writer?.yield()
    }
}
