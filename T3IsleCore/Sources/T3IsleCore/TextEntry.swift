import Foundation

@MainActor
public final class TextEntry: ObservableObject {
    public enum Kind: String, Codable, Sendable {
        case answer, prompter
    }

    @Published public private(set) var kind: Kind?
    @Published public var text = ""

    public init() {}

    public func begin(_ kind: Kind, text: String = "") -> Bool {
        guard self.kind != .answer || kind == .answer else { return false }
        self.kind = kind
        self.text = text
        return true
    }

    public func end() {
        kind = nil
        text = ""
    }
}
