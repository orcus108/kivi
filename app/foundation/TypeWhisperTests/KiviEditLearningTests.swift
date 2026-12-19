import XCTest
import ApplicationServices
@testable import TypeWhisper

// Synthetic text only.
final class KiviEditLearningTests: XCTestCase {
    private func kinds(_ original: String, _ edited: String) -> [KiviHabitKind] {
        KiviEditSignals.signals(original: original, edited: edited).map(\.kind)
    }

    func testInsightsUseHalfOpenPeriodAndSeparateUnknownsFromEdits() {
        let start = Date(timeIntervalSince1970: 1000)
        let end = start.addingTimeInterval(60)
        let outcomes: [KiviTakeOutcome] = [
            .init(date: start.addingTimeInterval(-1), destination: "Notes", ending: .edited),
            .init(date: start, destination: "Notes", ending: .untouched),
            .init(date: start, destination: "Notes", ending: .edited),
            .init(date: start, destination: "Notes", ending: .discarded),
            .init(date: start, destination: "Docs", ending: .unobservable),
            .init(date: end, destination: "Docs", ending: .untouched)
        ]
        let result = KiviEditLearning.quality(outcomes, since: start, before: end)
        XCTAssertEqual(result.overall.observed, 3)
        XCTAssertEqual(result.overall.untouched, 1)
        XCTAssertEqual(result.overall.edited, 1)
        XCTAssertEqual(result.overall.discarded, 1)
        XCTAssertEqual(result.overall.unobservable, 1)
        XCTAssertNil(result.destinations.first { $0.destination == "Docs" }?.untouchedRate)
        XCTAssertEqual(KiviEditLearning.quality(outcomes, before: end).overall.edited, 2)
    }

    func testDetectsTrailingPeriodAndLowercaseStart() {
        XCTAssertEqual(kinds("The build is ready.", "the build is ready"), [.dropTrailingPeriod, .lowercaseStart])
        XCTAssertEqual(kinds("Sounds good.", "Sounds good"), [.dropTrailingPeriod])
        XCTAssertEqual(kinds("I can do it.", "i can do it."), [], "Lowering the pronoun I is not a habit")
        XCTAssertEqual(kinds("NASA launched it.", "nASA launched it."), [])
        XCTAssertEqual(kinds("Wait...", "Wait"), [], "Ellipses are not full stops")
    }

    func testDetectsRemovedOpeningPhrase() {
        let signals = KiviEditSignals.signals(original: "Okay so, the build is ready.", edited: "The build is ready.")
        XCTAssertEqual(signals, [KiviHabitSignal(kind: .dropOpening, phrase: "okay so")])
        XCTAssertTrue(kinds("Hey team the build is ready.", "Hey team").isEmpty, "Large cuts are rewrites, not habits")
    }

    func testVocabularyNeedsACapitalisedTermAndIgnoresFactsAndOrdinaryWords() {
        XCTAssertEqual(KiviEditSignals.signals(original: "Ask cloud code to fix it.", edited: "Ask Claude Code to fix it."),
                       [KiviHabitSignal(kind: .replace, phrase: "cloud code", replacement: "Claude Code")])
        XCTAssertEqual(KiviEditSignals.signals(original: "I use kiwi daily.", edited: "I use Kivi daily."),
                       [KiviHabitSignal(kind: .replace, phrase: "kiwi", replacement: "Kivi")])
        XCTAssertEqual(KiviEditSignals.signals(original: "Open kivi now.", edited: "Open Kivi now."),
                       [KiviHabitSignal(kind: .replace, phrase: "kivi", replacement: "Kivi")])
        XCTAssertTrue(kinds("Put it over there.", "Put it over their.").isEmpty)
        XCTAssertTrue(kinds("Meet on Tuesday at 5.", "Meet on Wednesday at 6.").isEmpty)
        XCTAssertTrue(kinds("I can join.", "I cannot join.").isEmpty)
        XCTAssertTrue(kinds("Ask Rohan to review.", "Ask Priya to review.").isEmpty, "A different person is a change of fact")
        XCTAssertTrue(kinds("we should ship today", "Totally different words entirely here").isEmpty)
    }

    func testApplierIsDeterministicAndConservative() {
        let rules = [KiviHabitRule(kind: .dropOpening, destination: "x", phrase: "okay so", createdAt: Date()),
                     KiviHabitRule(kind: .lowercaseStart, destination: "x", createdAt: Date()),
                     KiviHabitRule(kind: .dropTrailingPeriod, destination: "x", createdAt: Date())]
        XCTAssertEqual(KiviHabitApplier.apply("Okay so, the build is ready.", rules: rules).text, "the build is ready")
        XCTAssertEqual(KiviHabitApplier.apply("I think it works.", rules: rules).text, "I think it works")
        XCTAssertEqual(KiviHabitApplier.apply("Wait...", rules: rules).text, "wait...")
        XCTAssertEqual(KiviHabitApplier.apply("Okay so", rules: [rules[0]]).text, "Okay so", "Never empty a take")
        XCTAssertEqual(KiviHabitApplier.apply("Okay so, The plan.", rules: [rules[0]]).text, "The plan.")
        XCTAssertEqual(KiviHabitApplier.apply(" Done. ", rules: [rules[2]]).text, " Done ")
    }

    func testSuggestionsNeedRepetitionAndMostObservedMessages() throws {
        let suite = "KiviEditLearningTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        func take(_ original: String, _ final: String, ending: KiviTakeEnding = .edited) {
            KiviEditLearning.record(destination: "chatgpt.com", inserted: original, final: final, ending: ending, defaults: defaults, now: now)
        }
        take("Sounds good.", "Sounds good")
        take("Ship it.", "Ship it")
        XCTAssertTrue(current(defaults).isEmpty, "Two edits are not a habit")
        take("Let's go.", "Let's go")
        XCTAssertEqual(current(defaults).map(\.kind), [.dropTrailingPeriod])
        XCTAssertEqual(current(defaults).first?.destination, "chatgpt.com")

        // Most observed messages kept their full stop: no longer a habit.
        for _ in 0..<4 { take("Keep this one.", "Keep this one.", ending: .untouched) }
        XCTAssertTrue(current(defaults).isEmpty)

        // Dismissal and adoption both stop the suggestion.
        defaults.removePersistentDomain(forName: suite)
        for text in ["One.", "Two.", "Three."] { take(text, String(text.dropLast())) }
        let suggestion = try XCTUnwrap(current(defaults).first)
        XCTAssertNotNil(KiviEditLearning.adopt(suggestion, defaults: defaults))
        XCTAssertTrue(current(defaults).isEmpty)
        XCTAssertEqual(KiviEditLearning.apply("Next.", destination: "ChatGPT.com", defaults: defaults).text, "Next")
        XCTAssertEqual(KiviEditLearning.apply("Next.", destination: "mail.google.com", defaults: defaults).text, "Next.")
    }

    func testWiderScopeNeedsIndependentEvidenceAndConsent() throws {
        let suite = "KiviEditLearningTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for app in ["Notes", "Mail"] {
            for _ in 0..<3 {
                KiviEditLearning.record(destination: app, inserted: "Good.", final: "Good", ending: .edited, defaults: defaults)
            }
            if app == "Notes" {
                let local = try XCTUnwrap(current(defaults).first)
                XCTAssertFalse(local.allowsEverywhere)
                XCTAssertNil(KiviEditLearning.adopt(local, everywhere: true, defaults: defaults))
            }
        }
        let suggestion = try XCTUnwrap(current(defaults).first)
        XCTAssertTrue(suggestion.allowsEverywhere)
        XCTAssertEqual(suggestion.preview, "Good")
        XCTAssertTrue(KiviEditLearning.rules(defaults).isEmpty)
        let rule = try XCTUnwrap(KiviEditLearning.adopt(suggestion, everywhere: true, defaults: defaults))
        XCTAssertTrue(current(defaults).isEmpty)
        XCTAssertEqual(KiviEditLearning.apply("Hello.", destination: "Slack", defaults: defaults).ruleIDs, [rule.id])
        XCTAssertEqual(KiviEditLearning.apply("Hello", destination: "Slack", defaults: defaults).ruleIDs, [])
        XCTAssertEqual(KiviEditLearning.apply("Hello.", destination: nil, defaults: defaults).ruleIDs, [])
        KiviEditLearning.remove(rule: rule.id, defaults: defaults)
        XCTAssertEqual(KiviEditLearning.apply("Hello.", destination: "Slack", defaults: defaults).text, "Hello.")
    }

    func testEvidenceAttributesOnlyAppliedHabitsAndIsolatedReversals() throws {
        let suite = "KiviEditLearningTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rule = KiviHabitRule(kind: .dropTrailingPeriod, destination: "Notes", createdAt: Date(), editsAtApproval: 3)
        KiviEditLearning.save([rule], KiviEditLearning.rulesKey, defaults)
        func record(_ ending: KiviTakeEnding, _ final: String?, app: String = "Notes") {
            KiviEditLearning.record(destination: app, inserted: "Ready", final: final, ending: ending,
                                    appliedRuleIDs: [rule.id], defaults: defaults)
        }
        record(.untouched, "Ready")
        record(.edited, "Ready.")
        record(.edited, "Ready tomorrow.")
        record(.discarded, nil)
        record(.unobservable, nil)
        record(.untouched, "Ready", app: "Mail")
        KiviEditLearning.record(destination: "Notes", inserted: "Ready", final: nil, ending: .untouched, defaults: defaults)
        let evidence = KiviEditLearning.evidence(for: rule, in: KiviEditLearning.outcomes(defaults))
        XCTAssertEqual(evidence, .init(unchanged: 1, reversed: 1, otherEdits: 1, unclear: 2))
        KiviEditLearning.forgetEvidence(defaults)
        XCTAssertNil(KiviEditLearning.rules(defaults).first?.editsAtApproval)
        XCTAssertEqual(KiviEditLearning.apply("Ready.", destination: "Notes", defaults: defaults).text, "Ready")
        XCTAssertTrue(KiviEditLearning.outcomes(defaults).isEmpty)
    }

    func testVocabularyAppliesEverywhereAfterTwoTakes() throws {
        let suite = "KiviEditLearningTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        KiviEditLearning.record(destination: "Slack", inserted: "Ask cloud code now.", final: "Ask Claude Code now.", ending: .edited, defaults: defaults)
        KiviEditLearning.record(destination: "ChatGPT", inserted: "Is cloud code fast?", final: "Is Claude Code fast?", ending: .edited, defaults: defaults)
        let suggestion = try XCTUnwrap(current(defaults).first)
        XCTAssertEqual(suggestion.kind, .replace)
        XCTAssertEqual(suggestion.destination, "")
        XCTAssertEqual(suggestion.title, "You keep changing “cloud code” to “Claude Code”")
        XCTAssertTrue(KiviEditLearning.suggestions(samples: KiviEditLearning.samples(defaults), outcomes: [], rules: [], dismissed: [],
                                                    vocabularyKnown: { $0 == "cloud code" }).isEmpty)
    }

    func testRecordingKeepsTextOnlyForEditsAndQualityIgnoresUnobservable() throws {
        let suite = "KiviEditLearningTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        KiviEditLearning.record(destination: "Notes", inserted: "Hello there.", final: "Hello there.", ending: .untouched, defaults: defaults)
        KiviEditLearning.record(destination: "Notes", inserted: "Hello there.", final: "Hi there.", ending: .edited, defaults: defaults)
        KiviEditLearning.record(destination: "Docs", inserted: "Hello there.", final: nil, ending: .unobservable, defaults: defaults)
        XCTAssertEqual(KiviEditLearning.samples(defaults).count, 1)
        let quality = KiviEditLearning.quality(KiviEditLearning.outcomes(defaults))
        XCTAssertEqual(quality.overall.observed, 2)
        XCTAssertEqual(quality.overall.untouchedRate, 0.5)
        XCTAssertNil(quality.destinations.first { $0.destination == "Docs" }?.untouchedRate)
        KiviEditLearning.forgetEvidence(defaults)
        XCTAssertTrue(KiviEditLearning.outcomes(defaults).isEmpty)
        XCTAssertTrue(KiviEditLearning.samples(defaults).isEmpty)
    }

    func testDestinationUsesWebsiteHostInsideBrowsers() {
        XCTAssertEqual(KiviEditLearning.destination(appName: "Google Chrome", url: "https://www.mail.google.com/mail/u/0"), "mail.google.com")
        XCTAssertEqual(KiviEditLearning.destination(appName: "ChatGPT", url: nil), "ChatGPT")
        XCTAssertNil(KiviEditLearning.destination(appName: nil, url: nil))
    }

    private func current(_ defaults: UserDefaults) -> [KiviHabitSuggestion] {
        KiviEditLearning.suggestions(samples: KiviEditLearning.samples(defaults), outcomes: KiviEditLearning.outcomes(defaults),
                                     rules: KiviEditLearning.rules(defaults), dismissed: KiviEditLearning.dismissed(defaults))
    }
}

/// How a dictated passage ends in a chat composer: edits survive a send that clears the field.
@MainActor
final class KiviTakeEndingTests: XCTestCase {
    private final class Observer: TargetAppCorrectionCommitObserving { func start() {} ; func stop() {} }

    private func run(_ frames: [String], sendBeforeFrame: Int? = nil, inserted: String = "Okay so, the build is ready.") async throws -> TargetAppCorrectionLearningResult {
        let directory = try TestSupport.makeTemporaryDirectory()
        let suite = "KiviTakeEndingTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: TargetAppCorrectionLearningService.localEnabledKey)
        defer { TestSupport.remove(directory); defaults.removePersistentDomain(forName: suite) }
        let element = AXUIElementCreateSystemWide()
        let insertion = TextInsertionService()
        var index = -1
        var time = Date(timeIntervalSince1970: 1_000)
        var send: (@MainActor (TargetAppCorrectionCommitSignal) -> Void)?
        insertion.focusedTextElementOverride = { element }
        insertion.focusedTextStateOverride = { _ in
            guard index >= 0 else { return nil }
            return (frames[index], nil, NSRange(location: frames[index].utf16.count, length: 0))
        }
        let service = TargetAppCorrectionLearningService(textInsertionService: insertion, textDiffService: TextDiffService(),
            dictionaryService: DictionaryService(appSupportDirectory: directory),
            pollSchedule: frames.indices.map { .seconds($0 + 1) }, sleep: { _ in
                index += 1; time += 0.5
                if index == sendBeforeFrame { send?(.returnKey) }
            }, makeCommitObserver: { handler in send = handler; return Observer() },
            defaults: defaults, persistLatestAttempt: false, observeSettledEdits: true, settleSeconds: 3, now: { time })
        let pre = TextInsertionService.FocusedTextObservation(element: element, value: "", selectedText: nil, selectedRange: NSRange(location: 0, length: 0))
        let after = TextInsertionService.FocusedTextObservation(element: element, value: inserted, selectedText: nil, selectedRange: NSRange(location: inserted.utf16.count, length: 0))
        let baseline = try XCTUnwrap(TargetAppCorrectionLearningService.verifiedInsertionObservation(insertedText: inserted, before: pre, after: after))
        return await service.trackInsertion(insertedText: inserted, baseline: baseline)
    }

    func testQuickEditThenSendKeepsTheEditedPassage() async throws {
        // Edited, then Return within a second: the field clears before any settle.
        let result = try await run(["the build is ready.", "the build is ready", ""], sendBeforeFrame: 2)
        XCTAssertEqual(result.takeEnding, .edited)
        XCTAssertEqual(result.finalPassage, "the build is ready")
    }

    func testSendingUntouchedIsUntouched() async throws {
        let result = try await run(["Okay so, the build is ready.", ""], sendBeforeFrame: 1)
        XCTAssertEqual(result.takeEnding, .untouched)
    }

    func testClearingWithoutSendIsDiscardedNotAnEdit() async throws {
        let result = try await run(["Okay so, the build", ""])
        XCTAssertEqual(result.takeEnding, .discarded)
        XCTAssertNil(result.finalPassage)
    }

    func testUnverifiedInsertionIsUnobservable() async throws {
        let service = TargetAppCorrectionLearningService(textInsertionService: TextInsertionService(), textDiffService: TextDiffService(),
            dictionaryService: DictionaryService(appSupportDirectory: try TestSupport.makeTemporaryDirectory()),
            makeCommitObserver: { _ in Observer() }, persistLatestAttempt: false, observeSettledEdits: true)
        let result = await service.trackInsertion(insertedText: "Hello.", baseline: nil)
        XCTAssertEqual(result.takeEnding, .unobservable)
    }
}
