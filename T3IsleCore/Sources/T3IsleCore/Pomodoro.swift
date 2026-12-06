import Combine
import Foundation

public enum PomodoroPhase: String, Codable, Sendable {
    case idle, focus
    case rest = "break"
}

public struct PomodoroLengths: Equatable, Sendable {
    public static let focusRange = 1...90
    public static let breakRange = 1...30
    public static let standard = PomodoroLengths(focusMinutes: 25, breakMinutes: 5)
    public static let longestPhase = TimeInterval(max(focusRange.upperBound, breakRange.upperBound) * 60)

    public let focusMinutes: Int
    public let breakMinutes: Int

    public init(focusMinutes: Int, breakMinutes: Int) {
        self.focusMinutes = min(max(focusMinutes, Self.focusRange.lowerBound), Self.focusRange.upperBound)
        self.breakMinutes = min(max(breakMinutes, Self.breakRange.lowerBound), Self.breakRange.upperBound)
    }

    public var focus: TimeInterval { TimeInterval(focusMinutes * 60) }
    public var rest: TimeInterval { TimeInterval(breakMinutes * 60) }
}

@MainActor
public final class PomodoroTimer: ObservableObject, SettingFollower {
    @Published public var lengths = PomodoroLengths.standard
    @Published public private(set) var phase: PomodoroPhase = .idle
    @Published public private(set) var endsAt: Date?
    @Published public private(set) var pausedLeft: TimeInterval?

    private let clock: any T3Clock
    private(set) var phaseEnd: Task<Void, Never>?

    public init(clock: any T3Clock = LiveClock()) {
        self.clock = clock
    }

    public var isActive: Bool { phase != .idle }
    public var isRunning: Bool { endsAt != nil }

    public func remaining(at now: Date) -> TimeInterval {
        if let endsAt { return max(0, endsAt.timeIntervalSince(now)) }
        return pausedLeft ?? lengths.focus
    }

    public func countdown(at now: Date) -> String {
        Format.elapsed(remaining(at: now).rounded(.up))
    }

    public func start() {
        if phase == .idle {
            phase = .focus
            run(until: clock.now + lengths.focus)
        } else if let pausedLeft {
            run(until: clock.now + pausedLeft)
        }
    }

    public func pause() {
        guard let endsAt else { return }
        stopWaiting()
        pausedLeft = max(0, endsAt.timeIntervalSince(clock.now))
        self.endsAt = nil
    }

    public func reset() {
        stopWaiting()
        phase = .idle
        endsAt = nil
        pausedLeft = nil
    }

    private func run(until end: Date) {
        stopWaiting()
        pausedLeft = nil
        endsAt = end
        phaseEnd = Task { [weak self, clock] in
            try? await clock.sleep(until: end)
            guard !Task.isCancelled else { return }
            self?.phaseEnded(at: end)
        }
    }

    private func phaseEnded(at end: Date) {
        guard endsAt == end else { return }
        let breakEnd = end + lengths.rest
        if phase == .focus, breakEnd > clock.now {
            phase = .rest
            run(until: breakEnd)
        } else {
            reset()
        }
    }

    private func stopWaiting() {
        phaseEnd?.cancel()
        phaseEnd = nil
    }
}
