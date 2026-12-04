import SwiftUI
import T3IsleCore

@MainActor
final class T3AnswerComposer {
    static let shared = T3AnswerComposer()

    func present(prompt: PendingPrompt, submit: @escaping (String) -> Void) {
        let panel = TextEntryPanel.shared
        let composer = ComposerView(prompt: prompt, submit: { text in
            submit(text)
            panel.close()
        }, cancel: panel.close)
        panel.present(composer, size: CGSize(width: 420, height: 150), belowNotchHeight: T3Tabs.openSize.height)
    }
}

private struct ComposerView: View {
    let prompt: PendingPrompt
    let submit: (String) -> Void
    let cancel: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(prompt.threadTitle)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(prompt.detail ?? prompt.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(3)
            TextField("Your answer", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...3)
                .focused($focused)
                .onSubmit(send)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Send", action: send)
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 420)
        .onAppear { focused = true }
    }

    private func send() {
        let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { return }
        submit(answer)
    }
}
