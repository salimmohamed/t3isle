@MainActor
public final class SingleInstall<Handle> {
    private let install: @MainActor () -> Handle?
    private let remove: @MainActor (Handle) -> Void
    private var installed: Handle?

    public init(
        install: @escaping @MainActor () -> Handle?,
        remove: @escaping @MainActor (Handle) -> Void
    ) {
        self.install = install
        self.remove = remove
    }

    public var isInstalled: Bool { installed != nil }

    public func start(isOn: Bool) {
        guard isOn else {
            stop()
            return
        }
        guard installed == nil else { return }
        installed = install()
    }

    public func reinstall(isOn: Bool, isEnabled: (Handle) -> Bool) {
        guard let installed, !isEnabled(installed) else { return }
        stop()
        start(isOn: isOn)
    }

    public func stop() {
        guard let installed else { return }
        self.installed = nil
        remove(installed)
    }
}
