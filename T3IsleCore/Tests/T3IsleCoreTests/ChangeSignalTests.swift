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
