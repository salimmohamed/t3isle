import Network

final class CancelRecordingListener: @unchecked Sendable {
    private let listener: NWListener
    private let recorder: AsyncStream<LocalListener.Event>.Continuation

    init(using parameters: NWParameters, recordingInto recorder: AsyncStream<LocalListener.Event>.Continuation) throws {
        listener = try NWListener(using: parameters, on: .any)
        self.recorder = recorder
    }

    deinit {
        listener.cancel()
    }

    var port: UInt16 { listener.port?.rawValue ?? 0 }

    func start(on queue: DispatchQueue,
               changed: @escaping @Sendable (NWListener.State) -> Void,
               accepting accept: @escaping @Sendable (NWConnection) -> Void) {
        let recorder = recorder
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: recorder.yield(.ready)
            case .cancelled: recorder.yield(.cancelled)
            default: break
            }
            changed(state)
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            accept(connection)
        }
        listener.start(queue: queue)
    }

    func cancel(as request: LocalListener.Event) {
        recorder.yield(request)
        listener.cancel()
    }
}
