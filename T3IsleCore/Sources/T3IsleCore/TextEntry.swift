import Combine
import Foundation

@MainActor
public final class TextEntry: ObservableObject {
    public enum Kind: String, Codable, Sendable {
        case answer, prompter
    }

    @Published public private(set) var kind: Kind?
    @Published public var text = ""
    public private(set) var promptId: String?

    public init() {}

    public func begin(_ kind: Kind, text: String = "", promptId: String? = nil) -> Bool {
        guard self.kind != .answer || kind == .answer else { return false }
        self.kind = kind
        self.text = text
        self.promptId = kind == .answer ? promptId : nil
        return true
    }

    public func end() {
        kind = nil
        text = ""
        promptId = nil
    }

    public func endWhenUnanswerable(_ prompts: some Publisher<[PendingPrompt], Never>) -> AnyCancellable {
        prompts.sink { [weak self] pending in self?.endUnlessPending(pending) }
    }

    private func endUnlessPending(_ prompts: [PendingPrompt]) {
        guard kind == .answer, let promptId, !prompts.contains(where: { $0.id == promptId }) else { return }
        end()
    }
}
