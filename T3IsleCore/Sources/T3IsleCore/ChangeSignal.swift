import Combine
import Foundation

public enum ChangeSignal {
    public static func onMainRunLoop(_ updates: @escaping @Sendable () -> AsyncStream<Void>) -> AnyPublisher<Void, Never> {
        Deferred {
            let signal = PassthroughSubject<Void, Never>()
            let stream = updates()
            let relay = Task { @MainActor in
                for await _ in stream { signal.send() }
            }
            return signal.handleEvents(receiveCancel: relay.cancel)
        }
        .receive(on: RunLoop.main)
        .eraseToAnyPublisher()
    }
}
