import XCTest

final class HungProbeTests: XCTestCase {
    func testEventThatNeverArrives() async {
        let (events, _) = AsyncStream<Void>.makeStream()
        var iterator = events.makeAsyncIterator()
        await iterator.next()
    }
}
