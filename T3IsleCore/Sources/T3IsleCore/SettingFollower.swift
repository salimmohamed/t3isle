import Combine

@MainActor
public protocol SettingFollower: AnyObject {
    func reset()
}

extension SettingFollower {
    public func resetOnEveryChange(of setting: AnyPublisher<Void, Never>) -> AnyCancellable {
        setting.sink { [weak self] in self?.reset() }
    }
}
