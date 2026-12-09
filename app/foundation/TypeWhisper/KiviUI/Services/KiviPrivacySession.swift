import Foundation

/// Keep the privacy switch and the preferences it temporarily overrides together
/// across relaunches. Repeated assignments must never replace the original values.
@MainActor final class KiviPrivacySession {
    static let key = "kiviIncognitoSession"
    private struct Preferences: Codable {
        let history: Bool
        let learning: Bool
    }
    private let defaults: UserDefaults
    private var previous: Preferences?
    private(set) var generation = 0
    var isActive: Bool { previous != nil }
    struct HistoryCapture {
        let generation: Int
        let allowed: Bool
    }
    private var historyEnabled: Bool {
        defaults.object(forKey: UserDefaultsKeys.historyEnabled) as? Bool ?? true
    }

    func captureHistory() -> HistoryCapture {
        .init(generation: generation, allowed: !isActive && historyEnabled)
    }

    func canSaveHistory(_ capture: HistoryCapture) -> Bool {
        capture.allowed && !isActive && capture.generation == generation && historyEnabled
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key) {
            previous = try? JSONDecoder().decode(Preferences.self, from: data)
        }
        enforce()
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        if active {
            let snapshot = Preferences(
                history: historyEnabled,
                learning: defaults.bool(forKey: TargetAppCorrectionLearningService.localEnabledKey)
            )
            previous = snapshot
            defaults.set(try? JSONEncoder().encode(snapshot), forKey: Self.key)
            generation &+= 1
            enforce()
        } else if let previous {
            self.previous = nil
            defaults.set(previous.history, forKey: UserDefaultsKeys.historyEnabled)
            defaults.set(previous.learning, forKey: TargetAppCorrectionLearningService.localEnabledKey)
            defaults.removeObject(forKey: Self.key)
        }
    }

    func enforce() {
        guard isActive else { return }
        for key in [UserDefaultsKeys.historyEnabled, TargetAppCorrectionLearningService.localEnabledKey]
        where defaults.bool(forKey: key) {
            defaults.set(false, forKey: key)
        }
    }
}
