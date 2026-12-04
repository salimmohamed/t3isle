import Foundation

@MainActor
public final class Prompter: ObservableObject, SettingFollower {
    public static let speeds: [Double] = [10, 15, 20, 30, 40, 55, 70, 90]
    public static let startingSpeed = 2

    @Published public private(set) var text = ""
    @Published public private(set) var speedStep = startingSpeed
    @Published public private(set) var length: Double = 0
    @Published public private(set) var position: Double = 0
    @Published public private(set) var playingSince: Date?

    let clock: any T3Clock
    private var readingDisplay: AnyHashable?
    private(set) var reachEnd: Task<Void, Never>?

    public init(clock: any T3Clock = LiveClock()) {
        self.clock = clock
    }

    public var speed: Double { Self.speeds[speedStep] }
    public var isPlaying: Bool { playingSince != nil }
    public var canPlay: Bool { length > 0 && !text.isEmpty }
    public var isSlowest: Bool { speedStep == 0 }
    public var isFastest: Bool { speedStep == Self.speeds.count - 1 }

    public func offset(at now: Date) -> Double {
        guard let playingSince else { return position }
        return min(length, position + speed * max(0, now.timeIntervalSince(playingSince)))
    }

    public func setText(_ text: String) {
        stop(at: 0)
        self.text = text
    }

    public func setLength(_ length: Double) {
        let now = clock.now
        let reached = offset(at: now)
        self.length = max(0, length)
        position = min(reached, self.length)
        guard isPlaying else { return }
        if position < self.length { run(from: now) } else { stop(at: self.length) }
    }

    public func play(on display: AnyHashable) {
        guard !isPlaying, canPlay else { return }
        if position >= length { position = 0 }
        readingDisplay = display
        run(from: clock.now)
    }

    public func pause() {
        stop(at: offset(at: clock.now))
    }

    public func notchClosed(_ display: AnyHashable, wasOpen: Bool, showing tab: NotchTab) {
        guard wasOpen, tab == .prompter else { return }
        hidden(on: display)
    }

    public func hidden(on display: AnyHashable) {
        guard display == readingDisplay else { return }
        pause()
    }

    public func slower() { setSpeedStep(speedStep - 1) }

    public func faster() { setSpeedStep(speedStep + 1) }

    public func backToTop() {
        stop(at: 0)
    }

    public func reset() {
        setText("")
        length = 0
        speedStep = Self.startingSpeed
    }

    private func setSpeedStep(_ step: Int) {
        let clamped = min(max(step, 0), Self.speeds.count - 1)
        guard clamped != speedStep else { return }
        let now = clock.now
        position = offset(at: now)
        speedStep = clamped
        if isPlaying { run(from: now) }
    }

    private func run(from now: Date) {
        stopWaiting()
        playingSince = now
        let end = now + (length - position) / speed
        reachEnd = Task { [weak self, clock] in
            try? await clock.sleep(until: end)
            guard !Task.isCancelled else { return }
            self?.reachedEnd()
        }
    }

    private func reachedEnd() {
        playingSince = nil
        position = length
    }

    private func stop(at offset: Double) {
        stopWaiting()
        playingSince = nil
        position = offset
    }

    private func stopWaiting() {
        reachEnd?.cancel()
        reachEnd = nil
    }
}
