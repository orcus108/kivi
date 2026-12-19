import SwiftUI
import Combine

/// What Kivi noticed from edits people made after dictating. For You turns it into Kivi's messages.
@MainActor final class KiviNoticedModel: ObservableObject {
    @Published private(set) var suggestions: [KiviHabitSuggestion] = []
    @Published private(set) var habits: [KiviHabitRule] = []
    @Published private(set) var learningEnabled = false
    @Published private(set) var hasEvidence = false
    @Published private(set) var outcomes: [KiviTakeOutcome] = []
    @Published var notice: String?
    private let defaults: UserDefaults
    private var subscription: AnyCancellable?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refresh()
        subscription = NotificationCenter.default.publisher(for: KiviEditLearning.changedNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        learningEnabled = defaults.bool(forKey: TargetAppCorrectionLearningService.localEnabledKey)
        let samples = KiviEditLearning.samples(defaults)
        outcomes = KiviEditLearning.outcomes(defaults)
        hasEvidence = !samples.isEmpty || !outcomes.isEmpty
        habits = KiviEditLearning.rules(defaults).sorted { $0.createdAt > $1.createdAt }
        let known = Set(AppModel.shared.services.dictionaryService.entries.filter { $0.type == .correction }.map { $0.original.lowercased() })
        suggestions = Array(KiviEditLearning.suggestions(samples: samples, outcomes: outcomes, rules: habits,
                                                          dismissed: KiviEditLearning.dismissed(defaults),
                                                          vocabularyKnown: { known.contains($0) }).prefix(3))
    }

    func turnOnLearning() { setLearning(true) }

    func setLearning(_ on: Bool) {
        defaults.set(on, forKey: TargetAppCorrectionLearningService.localEnabledKey)
        refresh()
    }

    func adopt(_ suggestion: KiviHabitSuggestion, everywhere: Bool = false) {
        refresh()
        guard suggestions.contains(suggestion) else {
            notice = "The example changed. Please review it again."
            return
        }
        if suggestion.kind == .replace {
            let result = AppModel.shared.services.dictionaryService.learnCorrectionsWithResult(
                [CorrectionSuggestion(original: suggestion.phrase, replacement: suggestion.replacement)])
            if result.failed { notice = "hmm, I couldn’t save that word. nothing changed."; return }
            notice = "done! added it to your dictionary, so it’ll be “\(suggestion.replacement)” from now on."
            // Keep the suggestion from returning if the entry is later edited.
            KiviEditLearning.dismiss(suggestion, defaults: defaults)
        } else {
            guard let habit = KiviEditLearning.adopt(suggestion, everywhere: everywhere, defaults: defaults) else {
                notice = "I couldn’t save this habit. Check your preferences."
                return
            }
            let scope = everywhere ? "everywhere" : "in \(habit.destination)"
            notice = "I’ll use this \(scope) outside Literal mode. You can stop it in preferences."
        }
        refresh()
    }

    func dismiss(_ suggestion: KiviHabitSuggestion) {
        KiviEditLearning.dismiss(suggestion, defaults: defaults)
        notice = nil
        refresh()
    }

    func remove(_ habit: KiviHabitRule) {
        KiviEditLearning.remove(rule: habit.id, defaults: defaults)
        // Stopping a habit also means “don’t suggest it again” from the same evidence.
        defaults.set(Array(KiviEditLearning.dismissed(defaults).union([KiviEditLearning.key(habit.kind, habit.destination, habit.phrase, "")])),
                     forKey: KiviEditLearning.dismissedKey)
        notice = "Stopped this habit. Your earlier dictations stay as they were."
        refresh()
    }

    func forget() {
        KiviEditLearning.forgetEvidence(defaults)
        notice = "cleared what I’d noticed. habits you kept still work."
        refresh()
    }

    static func label(_ habit: KiviHabitRule) -> String {
        switch habit.kind {
        case .dropTrailingPeriod: "No full stop at the end"
        case .lowercaseStart: "Start in lowercase"
        case .dropOpening: "Leave out “\(habit.phrase)” at the start"
        case .replace: "Replace “\(habit.phrase)”"
        }
    }
}
