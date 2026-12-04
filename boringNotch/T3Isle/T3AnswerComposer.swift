import SwiftUI
import T3IsleCore

@MainActor
final class T3AnswerComposer {
    static let shared = T3AnswerComposer()

    private var draft: (prompt: PendingPrompt, model: T3IsleModel)?

    func present(prompt: PendingPrompt, model: T3IsleModel, text: String = "") {
        let panel = TextEntryPanel.shared
        draft = (prompt, model)
        panel.present(.answer, text: text, promptId: prompt.id, size: CGSize(width: 420, height: 150),
                      belowNotchHeight: T3Tabs.openSize.height) { entry in
            ComposerView(prompt: prompt, entry: entry, send: { [weak self] in _ = self?.send() }, cancel: panel.close)
        }
    }

    func send() -> Bool {
        let entry = TextEntryPanel.shared.entry
        guard let draft, entry.promptId == draft.prompt.id, let answer = entry.sendableAnswer else { return false }
        draft.model.answer(draft.prompt, with: .text(answer))
        return true
    }

    func cancel() {
        guard TextEntryPanel.shared.entry.kind == .answer else { return }
        TextEntryPanel.shared.close()
    }
}

private struct ComposerView: View {
    let prompt: PendingPrompt
    @ObservedObject var entry: TextEntry
    let send: () -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(prompt.threadTitle)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(prompt.detail ?? prompt.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(3)
            TextField("Your answer", text: $entry.text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...3)
                .focused($focused)
                .onSubmit(send)
            HStack {
                status
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Send", action: send)
                    .keyboardShortcut(.defaultAction)
                    .disabled(entry.sendableAnswer == nil)
            }
        }
        .padding(16)
        .frame(width: 420)
        .onAppear { focused = true }
    }

    @ViewBuilder private var status: some View {
        if entry.sourceAway {
            Text("Waiting for T3 Code to reach this thread again")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        } else if entry.sending {
            Text("Sending…")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        } else if let failure = entry.sendFailure {
            Text("Couldn't send: \(failure)")
                .font(.system(size: 11))
                .foregroundStyle(.red)
                .lineLimit(2)
        }
    }
}
