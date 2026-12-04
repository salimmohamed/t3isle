import Combine
import Foundation

@MainActor
public final class TextEntry: ObservableObject {
    public enum Kind: String, Codable, Sendable {
        case answer, prompter
    }

    @Published public private(set) var kind: Kind?
    @Published public var text = ""
    @Published private var reach: [String: PromptReach] = [:]
    @Published public private(set) var promptId: String?

    public init() {}

    public var sourceAway: Bool { promptReach == .away }

    public var sending: Bool { promptReach == .sending }

    public var sendFailure: String? {
        guard case .failed(let message) = promptReach else { return nil }
        return message
    }

    public var sendableAnswer: String? {
        let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard kind == .answer, !answer.isEmpty, !sourceAway, !sending else { return nil }
        return answer
    }

    private var promptReach: PromptReach? {
        promptId.flatMap { reach[$0] }
    }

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

    public func endWhenUnanswerable(_ reaches: some Publisher<[String: PromptReach], Never>) -> AnyCancellable {
        reaches.sink { [weak self] reach in self?.follow(reach) }
    }

    private func follow(_ reach: [String: PromptReach]) {
        self.reach = reach
        guard kind == .answer, let promptId, reach[promptId] == nil else { return }
        end()
    }
}
