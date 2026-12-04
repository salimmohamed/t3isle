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
    private enum Delivery {
        case update(AnySubscriber<Void, Never>)
        case finished(AnySubscriber<Void, Never>)
    }

    private let lock = NSLock()
    private var downstream: AnySubscriber<Void, Never>?
    private var unread: AsyncStream<Void>?
    private var demand = Subscribers.Demand.none
    private var hasUndeliveredUpdate = false
    private var streamEnded = false
    private var isDelivering = false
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
                for await _ in updates { record { hasUndeliveredUpdate = true } }
                record { streamEnded = true }
            }
        }
        deliverWhileDemanded()
    }

    func cancel() {
        let relay = lock.withLock {
            downstream = nil
            unread = nil
            return self.relay
        }
        relay?.cancel()
    }

    private func record(_ change: () -> Void) {
        lock.withLock(change)
        deliverWhileDemanded()
    }

    private func deliverWhileDemanded() {
        while let delivery = nextDelivery() {
            switch delivery {
            case .update(let receiver):
                let more = receiver.receive(())
                lock.withLock {
                    demand += more
                    isDelivering = false
                }
            case .finished(let receiver):
                receiver.receive(completion: .finished)
                return
            }
        }
    }

    private func nextDelivery() -> Delivery? {
        lock.withLock {
            guard !isDelivering, let downstream else { return nil }
            if hasUndeliveredUpdate, demand > .none {
                hasUndeliveredUpdate = false
                demand -= 1
                isDelivering = true
                return .update(downstream)
            }
            if streamEnded, !hasUndeliveredUpdate {
                self.downstream = nil
                isDelivering = true
                return .finished(downstream)
            }
            return nil
        }
    }
}
