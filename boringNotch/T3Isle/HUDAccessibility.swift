import AppKit
import Combine
import OSLog
import T3IsleCore

@MainActor
final class HUDAccessibility {
    static let shared = HUDAccessibility()
    private static let log = Logger(subsystem: bundleIdentifier, category: "accessibility")

    let hudSwitch: HUDReplacementSwitch
    private var cancellables: Set<AnyCancellable> = []

    private init() {
        hudSwitch = HUDReplacementSwitch { await HUDAccessibility.read($0) }
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.hudSwitch.check() }
            .store(in: &cancellables)
        Self.settingsWindow(NSWindow.didBecomeKeyNotification, isShown: true)
            .merge(with: Self.settingsWindow(NSWindow.willCloseNotification, isShown: false))
            .prepend(false)
            .combineLatest(SettingsNavigation.shared.$pane.map { $0 == "HUD" })
            .map { $0 && $1 }
            .removeDuplicates()
            .sink { [weak self] isOpen in self?.hudSwitch.hudPane(isOpen: isOpen) }
            .store(in: &cancellables)
    }

    private static func settingsWindow(_ name: Notification.Name, isShown: Bool) -> AnyPublisher<Bool, Never> {
        NotificationCenter.default.publisher(for: name)
            .filter { $0.object as? NSWindow === SettingsWindowController.shared.window }
            .map { _ in isShown }
            .eraseToAnyPublisher()
    }

    var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "T3 Isle"
    }

    func request() {
        XPCHelperClient.shared.requestAccessibilityAuthorization()
    }

    func openSystemSettings() {
        guard let url = URL(string: HUDReplacementSwitch.settingsAddress) else { return }
        NSWorkspace.shared.open(url)
    }

    private static func read(_ ticket: AccessibilityReadTicket) async -> AccessibilityRead {
        let read = await XPCHelperClient.shared.readAccessibilityTrust()
        if read == .unreachable {
            log.error("Accessibility trust read \(ticket.number) failed because the XPC helper didn't answer")
        } else {
            log.notice("Accessibility trust read \(ticket.number) \(read.rawValue, privacy: .public)")
        }
        return read
    }
}
