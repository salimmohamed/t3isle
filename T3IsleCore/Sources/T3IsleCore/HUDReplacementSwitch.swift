import Foundation
import Observation

public enum AccessibilityRead: String, Codable, Sendable, CaseIterable {
    case trusted, denied, unreachable

    public init(granted: Bool) {
        self = granted ? .trusted : .denied
    }
}

public struct AccessibilityReadTicket: Comparable, Sendable {
    public let number: Int

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.number < rhs.number }
}

public enum AccessibilityGuidance: String, Codable, Sendable {
    case unchecked, trusted, denied, unreachable

    public var showsReAddHint: Bool { self == .denied }

    public var offersRequest: Bool { self != .unreachable }
}

@MainActor
@Observable
public final class HUDReplacementSwitch {
    public enum Output: Equatable, Sendable {
        case startInterceptor
        case stopInterceptor
        case requestAccess
        case turnOff
    }

    public static let settingsAddress = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    static let firstRetryWait: TimeInterval = 1
    static let longestRetryWait: TimeInterval = 30
    static let paneCheckWait: TimeInterval = 3

    private var lastRead: AccessibilityRead?
    @ObservationIgnored public var apply: @MainActor (Output) -> Void = { _ in }
    @ObservationIgnored private let clock: any T3Clock
    @ObservationIgnored private let read: @MainActor (AccessibilityReadTicket) async -> AccessibilityRead
    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var paneIsOpen = false
    @ObservationIgnored private var lastSwitchOn = 0
    @ObservationIgnored private var undecidedSwitchOn: Int?
    @ObservationIgnored private var newestTicket: AccessibilityReadTicket?
    @ObservationIgnored private var lastTicket = 0
    @ObservationIgnored private var readsInFlight: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var unreachableReads = 0
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var paneChecks: Task<Void, Never>?
    @ObservationIgnored private(set) var nextRetry: Date?

    public init(
        clock: any T3Clock = LiveClock(),
        read: @escaping @MainActor (AccessibilityReadTicket) async -> AccessibilityRead
    ) {
        self.clock = clock
        self.read = read
    }

    public var guidance: AccessibilityGuidance {
        switch lastRead {
        case .trusted?: .trusted
        case .denied?: .denied
        case .unreachable?: .unreachable
        case nil: .unchecked
        }
    }

    public var isSettled: Bool { readsInFlight.isEmpty }

    public func switched(isOn: Bool) {
        self.isOn = isOn
        guard isOn else {
            undecidedSwitchOn = nil
            apply(.stopInterceptor)
            stopRetryWhenUnwanted()
            return
        }
        lastSwitchOn += 1
        undecidedSwitchOn = lastSwitchOn
        startRead(deciding: lastSwitchOn)
    }

    public func hudPane(isOpen: Bool) {
        paneIsOpen = isOpen
        paneChecks?.cancel()
        paneChecks = nil
        guard isOpen else {
            stopRetryWhenUnwanted()
            return
        }
        check()
        paneChecks = Task { [clock] in
            while true {
                do {
                    try await clock.sleep(until: clock.now + Self.paneCheckWait)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                if isSettled { check() }
            }
        }
    }

    public func check() {
        startRead(deciding: nil)
    }

    private func landed(_ read: AccessibilityRead, ticket: AccessibilityReadTicket) {
        guard newestTicket.map({ ticket > $0 }) ?? true else { return }
        newestTicket = ticket
        let previous = lastRead
        lastRead = read
        retryIfUnreachable(read)
        guard isOn, undecidedSwitchOn == nil, read != previous else { return }
        follow(read)
    }

    func isReading(_ id: Int) -> Bool {
        readsInFlight[id] != nil
    }

    func readFinished(_ id: Int) async {
        await readsInFlight[id]?.value
    }

    var checksPane: Bool {
        paneChecks != nil
    }

    func retryRan() async {
        await retry?.value
    }

    private func startRead(deciding switchOn: Int?) {
        lastTicket += 1
        let ticket = AccessibilityReadTicket(number: lastTicket)
        readsInFlight[ticket.number] = Task { [read] in
            landed(await read(ticket), ticket: ticket)
            if let switchOn { decide(switchOn) }
            readsInFlight[ticket.number] = nil
        }
    }

    private func decide(_ switchOn: Int) {
        guard undecidedSwitchOn == switchOn else { return }
        undecidedSwitchOn = nil
        guard let lastRead else { return }
        if lastRead == .denied { apply(.requestAccess) }
        follow(lastRead)
    }

    private func follow(_ read: AccessibilityRead) {
        switch read {
        case .trusted: apply(.startInterceptor)
        case .denied: turnOff()
        case .unreachable: break
        }
    }

    private func turnOff() {
        isOn = false
        apply(.turnOff)
        stopRetryWhenUnwanted()
    }

    private var wantsRetry: Bool { isOn || paneIsOpen }

    private func retryIfUnreachable(_ read: AccessibilityRead) {
        guard read == .unreachable, wantsRetry else {
            cancelRetry()
            unreachableReads = 0
            return
        }
        guard retry == nil else { return }
        let deadline = clock.now + Self.retryWait(after: unreachableReads)
        unreachableReads += 1
        nextRetry = deadline
        retry = Task { [clock] in
            do {
                try await clock.sleep(until: deadline)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            retry = nil
            nextRetry = nil
            check()
        }
    }

    private func stopRetryWhenUnwanted() {
        guard !wantsRetry else { return }
        cancelRetry()
        unreachableReads = 0
    }

    private func cancelRetry() {
        retry?.cancel()
        retry = nil
        nextRetry = nil
    }

    static func retryWait(after unreachableReads: Int) -> TimeInterval {
        min(firstRetryWait * pow(2, Double(unreachableReads)), longestRetryWait)
    }
}
