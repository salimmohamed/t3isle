public struct EventTapSlot<Tap> {
    public private(set) var tap: Tap?

    public init() {}

    public mutating func fill(with make: () -> Tap?) {
        guard tap == nil else { return }
        tap = make()
    }

    public mutating func empty() -> Tap? {
        defer { tap = nil }
        return tap
    }
}
