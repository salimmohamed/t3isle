import AppKit
import SwiftUI
import T3IsleCore

@MainActor
final class TextEntryPanel: NSObject, NSWindowDelegate {
    static let shared = TextEntryPanel()

    let entry = TextEntry()
    private var panel: KeyPanel?

    func present(_ kind: TextEntry.Kind, text: String = "", size: CGSize, belowNotchHeight notchHeight: CGFloat,
                 content: (TextEntry) -> some View) {
        guard entry.begin(kind, text: text) else {
            bringForward()
            return
        }
        panel?.orderOut(nil)
        let panel = KeyPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .mainMenu + 4
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: content(entry))
        panel.delegate = self
        if let screen = NSScreen.main {
            let frame = screen.frame
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - notchHeight - 20 - size.height))
        }
        self.panel = panel
        bringForward()
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
        entry.end()
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? KeyPanel === panel else { return }
        panel = nil
        entry.end()
    }

    private func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
