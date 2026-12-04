import SwiftUI
import T3IsleCore

@MainActor
final class T3AnswerComposer {
    static let shared = T3AnswerComposer()

    func present(prompt: PendingPrompt, model: T3IsleModel, text: String = "") {
        let panel = TextEntryPanel.shared
        panel.present(.answer, text: text, promptId: prompt.id, size: CGSize(width: 420, height: 150),
                      belowNotchHeight: T3Tabs.openSize.height) { entry in
            ComposerView(prompt: prompt, entry: entry, submit: { answer in
                model.answer(prompt, with: .text(answer))
                panel.close()
            }, cancel: panel.close)
        }
    }

    func cancel() {
        guard TextEntryPanel.shared.entry.kind == .answer else { return }
        TextEntryPanel.shared.close()
    }
}

private struct ComposerView: View {
    let prompt: PendingPrompt
    @ObservedObject var entry: TextEntry
    let submit: (String) -> Void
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
                if entry.sourceAway {
                    Text("Waiting for T3 Code to reach this thread again")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Send", action: send)
                    .keyboardShortcut(.defaultAction)
                    .disabled(answer.isEmpty || entry.sourceAway)
            }
        }
        .padding(16)
        .frame(width: 420)
        .onAppear { focused = true }
    }

    private var answer: String {
        entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func send() {
        guard !answer.isEmpty, !entry.sourceAway else { return }
        submit(answer)
    }
}
