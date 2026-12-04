import Defaults
import SwiftUI
import T3IsleCore

struct PrompterView: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var prompter = T3IsleRuntime.shared.prompter

    var body: some View {
        HStack(spacing: 12) {
            if prompter.text.isEmpty {
                Button(action: edit) {
                    Label("Paste or type a script", systemImage: "square.and.pencil")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(T3Theme.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                PrompterScroll(prompter: prompter)
            }
            PrompterControls(prompter: prompter, display: ObjectIdentifier(vm), edit: edit)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear { prompter.hidden(on: ObjectIdentifier(vm)) }
    }

    private func edit() {
        let panel = TextEntryPanel.shared
        panel.present(.prompter, text: prompter.text, size: CGSize(width: 460, height: 260),
                      belowNotchHeight: openNotchSize.height) { [prompter] entry in
            PrompterEditor(entry: entry, save: { text in
                prompter.setText(text)
                panel.close()
            }, cancel: panel.close)
        }
    }
}

private struct PrompterScroll: View {
    @ObservedObject var prompter: Prompter
    @State private var viewport: CGFloat = 0
    @State private var textHeight: CGFloat = 0

    var body: some View {
        Color.clear
            .overlay(alignment: .top) {
                TimelineView(.animation(paused: !prompter.isPlaying)) { context in
                    Text(prompter.text)
                        .font(.system(size: 20, weight: .semibold))
                        .lineSpacing(4)
                        .foregroundStyle(T3Theme.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
                        .offset(y: -prompter.offset(at: context.date))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .clipped()
        .mask {
            LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { viewport = $0 }
        .onChange(of: textHeight, initial: true) { measure() }
        .onChange(of: viewport) { measure() }
    }

    private func measure() {
        guard textHeight > 0, viewport > 0 else { return }
        prompter.setLength(Double(max(0, textHeight - viewport / 3)))
    }
}

private struct PrompterControls: View {
    @ObservedObject var prompter: Prompter
    let display: AnyHashable
    let edit: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Button(action: toggle) {
                Image(systemName: prompter.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
            .disabled(!prompter.canPlay)
            .help(prompter.isPlaying ? "Pause" : "Play")
            HStack(spacing: 4) {
                control("tortoise.fill", help: "Slower", action: prompter.slower)
                    .disabled(prompter.isSlowest)
                Text("\(prompter.speedStep + 1)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(T3Theme.secondary)
                    .frame(minWidth: 14)
                    .help("Speed")
                control("hare.fill", help: "Faster", action: prompter.faster)
                    .disabled(prompter.isFastest)
            }
            HStack(spacing: 4) {
                control("arrow.up.to.line", help: "Back to the top", action: prompter.backToTop)
                control("square.and.pencil", help: "Edit the text", action: edit)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(T3Theme.primary)
        .frame(width: 84)
    }

    private func control(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 24)
                .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .help(help)
    }

    private func toggle() {
        if prompter.isPlaying { prompter.pause() } else { prompter.play(on: display) }
    }
}

private struct PrompterEditor: View {
    @ObservedObject var entry: TextEntry
    let save: (String) -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Prompter text")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            TextEditor(text: $entry.text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .focused($focused)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Done") { save(entry.text) }.keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(16)
        .frame(width: 460, height: 260)
        .onAppear { focused = true }
    }
}

struct PrompterSettings: View {
    var body: some View {
        Section {
            Defaults.Toggle(key: .prompter) { Text("Show a prompter") }
        } header: {
            Text("Prompter")
        } footer: {
            Text("Adds a Prompter tab to the open notch that scrolls your script at a steady speed. Closing the notch or leaving the tab pauses it. The text stays in memory only and is cleared when you turn this off.")
                .foregroundStyle(.secondary)
        }
    }
}
