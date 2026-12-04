import Combine
import Foundation

public enum ChangeSignal {
    public static func onMainRunLoop(_ updates: @escaping @Sendable () -> AsyncStream<Void>) -> AnyPublisher<Void, Never> {
        UpdatesPublisher(updates: updates)
            .receive(on: RunLoop.main)
            .eraseToAnyPublisher()
    }
}

private struct UpdatesPublisher: Publisher {
    typealias Output = Void
    typealias Failure = Never

    let updates: @Sendable () -> AsyncStream<Void>

    func receive<Downstream: Subscriber<Void, Never>>(subscriber: Downstream) {
        subscriber.receive(subscription: UpdatesRelay(updates(), to: AnySubscriber(subscriber)))
    }
}

private final class UpdatesRelay: Subscription, @unchecked Sendable {
    private let lock = NSLock()
    private var downstream: AnySubscriber<Void, Never>?
    private var unread: AsyncStream<Void>?
    private var demand = Subscribers.Demand.none
    private var relay: Task<Void, Never>?

    init(_ updates: AsyncStream<Void>, to downstream: AnySubscriber<Void, Never>) {
        self.downstream = downstream
        unread = updates
    }

    func request(_ more: Subscribers.Demand) {
        lock.withLock {
            demand += more
            guard demand > .none, let updates = unread else { return }
            unread = nil
            relay = Task { [self] in
                for await _ in updates { forward() }
            }
        }
    }

    func cancel() {
        let relay = lock.withLock {
            downstream = nil
            unread = nil
            return self.relay
        }
        relay?.cancel()
    }

    private func forward() {
        let receiver: AnySubscriber<Void, Never>? = lock.withLock {
            guard demand > .none, let downstream else { return nil }
            demand -= 1
            return downstream
        }
        guard let receiver else { return }
        let more = receiver.receive(())
        lock.withLock { demand += more }
    }
}
