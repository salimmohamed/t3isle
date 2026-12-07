import AppKit
import Combine
import Defaults
import SwiftUI
import T3IsleCore

@MainActor
final class T3IsleRuntime: ObservableObject {
    static let shared = T3IsleRuntime()

    let model: T3IsleModel
    @Published private(set) var presence: ClosedPresence = .none
    @Published private(set) var headphones: HeadphonesConnect?
    @Published private(set) var pomodoroRunning = false
    let pomodoro = PomodoroTimer()
    let clipboard = ClipboardHistory(pasteboard: SystemPasteboard())
    let prompter = Prompter()
    private let headphonesPopup = HeadphonesPopup()
    private lazy var headphonesMonitor = T3HeadphonesMonitor(popup: headphonesPopup)
    private var cancellables: Set<AnyCancellable> = []
    #if DEBUG
    let debugSource: DebugSource
    #endif

    static var isDemo: Bool {
        CommandLine.arguments.contains("--demo") || ProcessInfo.processInfo.environment["T3ISLE_DEMO"] == "1"
    }

    static var isHeadphonesDemo: Bool {
        CommandLine.arguments.contains("--demo-headphones")
            || ProcessInfo.processInfo.environment["T3ISLE_DEMO_HEADPHONES"] == "1"
    }

    private init() {
        let base: T3Source = Self.isDemo ? ReplaySource(scenario: try? Scenario.named("showcase")) : LiveSource()
        #if DEBUG
        debugSource = DebugSource(base: base)
        let source: T3Source = debugSource
        #else
        let source = base
        #endif
        model = T3IsleModel(source: source, isDemo: Self.isDemo) { url in
            NSWorkspace.shared.open(url)
        }
        Defaults.changes(.t3Enabled, .t3ThreadActions, .t3KeepFinishedPinned, .t3ShowSubagents, initial: true)
            .sink { [weak self] in
                self?.model.apply(T3Preferences(enabled: Defaults[.t3Enabled],
                                                threadActions: Defaults[.t3ThreadActions],
                                                keepFinishedPinned: Defaults[.t3KeepFinishedPinned],
                                                showSubagents: Defaults[.t3ShowSubagents]))
            }
            .store(in: &cancellables)
        model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.presence != self.model.closedPresence else { return }
                self.presence = self.model.closedPresence
            }
            .store(in: &cancellables)
        headphonesPopup.$current
            .receive(on: RunLoop.main)
            .sink { [weak self] next in
                withAnimation(next == nil ? T3Theme.liveActivityOut : T3Theme.liveActivityIn) { self?.headphones = next }
            }
            .store(in: &cancellables)
        Defaults.changes(.t3HeadphonesActivity, initial: true)
            .sink { [weak self] in self?.headphonesMonitor.setEnabled(Defaults[.t3HeadphonesActivity]) }
            .store(in: &cancellables)
        pomodoro.$endsAt
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] running in
                withAnimation(running ? T3Theme.liveActivityIn : T3Theme.liveActivityOut) { self?.pomodoroRunning = running }
            }
            .store(in: &cancellables)
        pomodoro.resetOnEveryChange(of: Defaults.changes(.pomodoroTimer, initial: false))
            .store(in: &cancellables)
        Defaults.changes(.pomodoroFocusMinutes, .pomodoroBreakMinutes, initial: true)
            .map { Self.pomodoroLengths }
            .removeDuplicates()
            .sink { [weak self] in self?.pomodoro.lengths = $0 }
            .store(in: &cancellables)
        Defaults.changes(.clipboardHistory, .boringShelf, initial: true)
            .map { Self.clipboardHistoryShown }
            .removeDuplicates()
            .sink { [weak self] in self?.clipboard.setEnabled($0) }
            .store(in: &cancellables)
        TextEntryPanel.shared.entry.endWhenUnanswerable(model.$promptReach)
            .store(in: &cancellables)
        model.reportSendFailures(in: TextEntryPanel.shared.entry.$promptId)
            .store(in: &cancellables)
        prompter.resetOnEveryChange(of: Defaults.changes(.prompter, initial: false))
            .store(in: &cancellables)
    }

    static var pomodoroLengths: PomodoroLengths {
        PomodoroLengths(focusMinutes: Defaults[.pomodoroFocusMinutes], breakMinutes: Defaults[.pomodoroBreakMinutes])
    }

    static var clipboardHistoryShown: Bool {
        Defaults[.clipboardHistory] && Defaults[.boringShelf]
    }

    #if DEBUG
    func showHeadphones(name: String, battery: Int?, device: BluetoothAudioClass?) {
        let kind = HeadphonesKind(appleProductID: nil, classOfDevice: device?.classOfDevice, name: name)
        let level = kind.hasTwoBuds
            ? HeadphonesBattery(left: battery, right: battery)
            : HeadphonesBattery(single: battery)
        headphonesPopup.show(HeadphonesConnect(address: "debug", name: name, kind: kind, battery: level))
    }

    func hideHeadphones() {
        headphonesPopup.dismiss()
    }

    var systemBluetoothAccess: BluetoothAccess {
        headphonesMonitor.systemAccess
    }

    func feedBluetoothAccess(_ access: BluetoothAccess?) {
        headphonesMonitor.accessChanged(to: access ?? systemBluetoothAccess)
    }

    var headphonesMonitorState: DebugState.HeadphonesMonitor {
        headphonesMonitor.debugState
    }

    func play(_ scenario: Scenario) {
        debugSource.play(scenario)
        model.restart()
    }

    func stopReplay() {
        guard debugSource.isReplaying else { return }
        debugSource.stopReplay()
        model.restart()
    }

    var sourceKind: DebugState.T3.Source {
        debugSource.isReplaying ? .replay : Self.isDemo ? .demo : .live
    }

    var replaySources: [ReplaySource] {
        [debugSource.replay] + [debugSource.base as? ReplaySource].compactMap { $0 }
    }

    private var activeReplay: ReplaySource? {
        debugSource.isReplaying ? debugSource.replay : debugSource.base as? ReplaySource
    }

    private var replayStatus: ReplayStatus? { activeReplay?.current }

    var isSettled: Bool {
        guard headphonesMonitor.isSettled, HUDAccessibility.shared.hudSwitch.isSettled,
              model.isRunning == Defaults[.t3Enabled] else { return false }
        guard Defaults[.t3Enabled], let replay = activeReplay else { return !model.isFetchingDetails }
        return replay.current?.finished == true && model.isCaughtUp(threads: replay.localThreads, providers: replay.providers())
    }

    var clipboardDebugState: DebugState.Clipboard {
        clipboard.debugState(enabled: Defaults[.clipboardHistory])
    }

    var prompterDebugState: DebugState.Prompter {
        prompter.debugState(enabled: Defaults[.prompter])
    }

    var pomodoroDebugState: DebugState.Pomodoro {
        pomodoro.debugState(enabled: Defaults[.pomodoroTimer])
    }

    var debugState: DebugState.T3 {
        model.debugState(enabled: Defaults[.t3Enabled], source: sourceKind, replay: replayStatus)
    }
    #endif
}

@MainActor
final class T3TabBar: ObservableObject {
    static let shared = T3TabBar()

    nonisolated(unsafe) let objectWillChange: AnyPublisher<Void, Never>

    var shown: Bool {
        NotchTab.barShown(t3Enabled: Defaults[.t3Enabled],
                          shelfEnabled: Defaults[.boringShelf],
                          shelfEmpty: shelf.isEmpty,
                          alwaysShowTabs: coordinator.alwaysShowTabs,
                          clipboardHistory: Defaults[.clipboardHistory],
                          clipboardEmpty: clipboard.items.isEmpty,
                          prompter: Defaults[.prompter])
    }

    private let shelf = ShelfStateViewModel.shared
    private let coordinator = BoringViewCoordinator.shared
    private let clipboard = T3IsleRuntime.shared.clipboard

    private init() {
        objectWillChange = Publishers.MergeMany(
            Defaults.changes(.t3Enabled, .boringShelf, .clipboardHistory, .prompter, initial: false),
            shelf.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            coordinator.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            clipboard.objectWillChange.map { _ in }.eraseToAnyPublisher()
        ).eraseToAnyPublisher()
    }
}

enum T3Tabs {
    static let openSize = CGSize(width: 640, height: 480)
    @MainActor static var notches: () -> [BoringViewModel] = { [] }

    @MainActor
    static func resolvesTab(on notch: BoringViewModel, notchOpen: Bool? = nil) -> Bool {
        NotchTab.resolvedOnDisplay(notchOpen: notchOpen ?? (notch.notchState == .open),
                                   otherNotchOpen: notches().contains { $0 !== notch && $0.notchState == .open })
    }

    @MainActor
    static func visible(_ tabs: [TabModel]) -> [TabModel] {
        let t3 = Defaults[.t3Enabled] ? [TabModel(label: "T3", icon: Image("t3.blob"), view: .t3)] : []
        let prompter = Defaults[.prompter]
            ? [TabModel(label: "Prompter", icon: Image(systemName: "text.alignleft"), view: .prompter)] : []
        return tabs.flatMap { $0.view == .home ? [$0] + t3 : [$0] } + prompter
    }

    @MainActor
    static func openingView(current: NotchViews) -> NotchViews {
        Defaults[.openingTab].tab(current: current,
                                  t3Ready: Defaults[.t3Enabled] && T3IsleRuntime.shared.model.hasAgents,
                                  shelfFirst: !ShelfStateViewModel.shared.isEmpty && Defaults[.openShelfByDefault],
                                  barShown: T3TabBar.shared.shown)
            .whileOpen(barShown: T3TabBar.shared.shown, t3Enabled: Defaults[.t3Enabled], prompter: Defaults[.prompter])
    }

    static func migrateRememberLastTab() {
        let legacyKey = "openLastTabByDefault"
        if UserDefaults.standard.bool(forKey: legacyKey) { Defaults[.openingTab] = .last }
        UserDefaults.standard.removeObject(forKey: legacyKey)
    }

    @MainActor
    static func openSize(for view: NotchViews, base: CGSize) -> CGSize {
        view == .t3 ? openSize : base
    }

    @MainActor
    static func closedActivity() -> ClosedActivity {
        let runtime = T3IsleRuntime.shared
        let music = MusicManager.shared
        return ClosedActivity.resolve(t3: Defaults[.t3Enabled] ? runtime.presence : .none,
                                      headphones: runtime.headphones,
                                      pomodoro: Defaults[.pomodoroTimer] && runtime.pomodoroRunning,
                                      nowPlaying: (music.isPlaying || !music.isPlayerIdle)
                                          && BoringViewCoordinator.shared.musicLiveActivityEnabled)
    }
}
