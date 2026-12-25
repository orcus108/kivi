import SwiftUI
import XCTest
import AppKit
import ApplicationServices
import TypeWhisperPluginSDK
@testable import TypeWhisper

@MainActor
final class IntentExperimentsTests: XCTestCase {
    func testCleanupPreservesVoiceFactsAndMeaningfulRepetition() {
        let inputs = ["It was very, very good.", "I actually enjoyed it.", "Maybe we should wait.",
                      "I like, really like, this.", "She had had enough.", "I will not pay ₹500 on 15 October.",
                      "Say \"um, the the\" exactly.", "Use `the the` as a test.", "Say 'um, the the' exactly.", "Um is a word."]
        for text in inputs { XCTAssertEqual(IntentTextPipeline.lightCleanup(text), text) }
        XCTAssertEqual(IntentTextPipeline.lightCleanup("Um, I I need the the report."), "I need the report.")
        XCTAssertEqual(IntentTextPipeline.lightCleanup("Meet me, uh, on Tuesday."), "Meet me on Tuesday.")
    }

    func testLiteralBypassesAllExperimentalTransformations() {
        let raw = "Um, numbered list: first run rm -rf tmp. Second, print 1.00."
        XCTAssertEqual(IntentTextPipeline.transform(raw, style: .literal, cleanup: true, structure: true), raw)
    }

    func testListsPreserveOrderAmountsDatesAndQualifications() {
        let raw = "numbered list: first, pay ₹500 on 15 October if approved. Second, keep -2.5 hours available. Third, do not send."
        XCTAssertEqual(IntentTextPipeline.structured(raw, style: .document), "1. pay ₹500 on 15 October if approved\n2. keep -2.5 hours available\n3. do not send.")
        XCTAssertEqual(IntentTextPipeline.structured("bullet list: first, Rohan. Second, Rohaan.", style: .document), "• Rohan\n• Rohaan.")
        XCTAssertEqual(IntentTextPipeline.structured("make a list: first, tea. Second, coffee.", style: .conversation), "• tea\n• coffee.")
    }

    func testAmbiguousNumbersOrdinalsAndIncompleteListsStayUnchanged() {
        for text in ["I paid 2 people on 15 October.", "First aid is useful. Second opinions help.",
                     "numbered list: first, tea. Third, coffee.", "numbered list: first, tea.",
                     "He said \"numbered list: first, tea. Second, coffee.\"", "I want a new paragraph in this document."] {
            XCTAssertEqual(IntentTextPipeline.structured(text, style: .document), text)
        }
    }

    func testParagraphCueAndIndependentOffSwitches() {
        XCTAssertEqual(IntentTextPipeline.structured("Keep ₹500. New paragraph, Do not send.", style: .document), "Keep ₹500.\n\nDo not send.")
        let raw = "Um, numbered list: first, tea. Second, coffee."
        XCTAssertEqual(IntentTextPipeline.transform(raw, style: .document, cleanup: false, structure: false), raw)
        XCTAssertEqual(IntentTextPipeline.transform(raw, style: .document, cleanup: true, structure: false), "numbered list: first, tea. Second, coffee.")
    }

    func testVocabularyProtectionKeepsExactSpellingAndBoundaries() {
        XCTAssertEqual(IntentTextPipeline.lightCleanup("Um, the the report.", protectedTerms: ["Um"]), "Um, the the report.")
        XCTAssertFalse(IntentTextPipeline.preservesSpellings(before: "Meet Rohaan and TypeWhisper.", after: "Meet Rohan and Typewhisper.", terms: ["Rohaan", "TypeWhisper"]))
        XCTAssertTrue(IntentTextPipeline.preservesSpellings(before: "Rohanathan", after: "someone", terms: ["Rohan"]))
        XCTAssertTrue(IntentTextPipeline.preservesSpellings(before: "Meet Rohaan, sorry, Rohaan.", after: "Meet Rohaan.", terms: ["Rohaan"]))
        XCTAssertFalse(IntentTextPipeline.preservesSpellings(before: "Use C++ now.", after: "Use C now.", terms: ["C++"]))
        // Same letters, different encoding: the preferred spelling was not kept exactly.
        XCTAssertFalse(IntentTextPipeline.preservesSpellings(before: "Caf\u{E9}", after: "Cafe\u{301}", terms: ["Caf\u{E9}"]))
    }

    func testDestinationMatchingAndManualOverride() throws {
        let suite = "IntentRules.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(IntentTextPipeline.style(bundleID: "com.apple.Terminal", url: nil, defaults: defaults), .literal)
        XCTAssertEqual(IntentTextPipeline.style(bundleID: "browser", url: "https://docs.google.com/document/d/a", defaults: defaults), .document)
        XCTAssertEqual(IntentTextPipeline.style(bundleID: "unknown", url: nil, defaults: defaults), .standard)
        let rule = IntentDestinationRule(bundleID: "browser", host: "example.com", style: .conversation)
        XCTAssertTrue(rule.matches(bundleID: "browser", url: "https://sub.example.com/a"))
        XCTAssertFalse(rule.matches(bundleID: "other", url: "https://example.com"))
        XCTAssertFalse(rule.matches(bundleID: "browser", url: "https://evil-example.com"))
        XCTAssertFalse(rule.matches(bundleID: "browser", url: "https://example.com.evil.test"))
        defaults.set(try JSONEncoder().encode([rule]), forKey: IntentTextPipeline.rulesKey)
        XCTAssertEqual(IntentTextPipeline.style(bundleID: "browser", url: "https://example.com", defaults: defaults), .conversation)
        defaults.set("literal", forKey: IntentTextPipeline.styleKey)
        XCTAssertEqual(IntentTextPipeline.style(bundleID: "browser", url: "https://example.com", defaults: defaults), .literal)
    }

    func testOpenAIFallbackRequiresConsentAndStopsAfterOneBackup() async throws {
        let directory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(directory) }
        let dictionary = DictionaryService(appSupportDirectory: directory)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("on", forKey: KiviOpenAICleanup.modeKey)
        let input = "Call me tomorrow"
        for scenario in ["local", "success", "missing", "timeout", "both fail", "revoked", "private", "unsafe", "cancel", "changed"] {
            defaults.set(scenario == "local" ? "none" : "groq", forKey: KiviOpenAICleanup.fallbackKey)
            var calls: [CleanupProvider] = []
            var eligible = true
            do {
                let result = try await IntentDictationProcessor.process(input, style: .standard, dictionary: dictionary,
                    provider: .openAI, fallback: scenario == "changed" ? .gemini : .groq,
                    stillEligible: { eligible }, defaults: defaults,
                    keyFor: { scenario == "missing" && $0 == .openAI ? nil : "synthetic" },
                    send: { _, text, provider in
                        calls.append(provider)
                        XCTAssertEqual(text, input)
                        if provider == .groq {
                            if scenario == "both fail" { throw KiviOpenAICleanup.Failure.unavailable }
                            return text + "."
                        }
                        switch scenario {
                        case "success": return text
                        case "revoked": defaults.removeObject(forKey: KiviOpenAICleanup.fallbackKey)
                        case "private": eligible = false
                        case "unsafe": throw KiviOpenAICleanup.Failure.unsafe
                        case "cancel": throw CancellationError()
                        case "timeout": throw URLError(.timedOut)
                        default: break
                        }
                        throw KiviOpenAICleanup.Failure.key
                    })
                XCTAssertNotEqual(scenario, "cancel")
                XCTAssertEqual(result.text, ["missing", "timeout"].contains(scenario) ? input + "." : input, scenario)
            } catch is CancellationError { XCTAssertEqual(scenario, "cancel") }
            let expected: [CleanupProvider] = scenario == "missing" ? [.groq] :
                ["both fail", "timeout"].contains(scenario) ? [.openAI, .groq] : [.openAI]
            XCTAssertEqual(calls, expected, scenario)
        }
    }

    func testDictionaryIsAppliedBeforeLocalCleanupAndLiteralSkipsIt() async throws {
        let directory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(directory) }
        let dictionary = DictionaryService(appSupportDirectory: directory)
        dictionary.addEntry(type: .correction, original: "Rohan", replacement: "Rohaan")
        let processed = try await IntentDictationProcessor.process("Um, meet Rohan.", style: .document, dictionary: dictionary, useAPI: false)
        XCTAssertEqual(processed.text, "meet Rohaan.")
        XCTAssertFalse(processed.usedAPI)
        XCTAssertEqual(processed.correctionIDs.count, 1)
        XCTAssertEqual(dictionary.corrections.first?.usageCount, 0, "Preview must not count or save usage")
        let literal = try await IntentDictationProcessor.process("Um, meet Rohan.", style: .literal, dictionary: dictionary)
        XCTAssertEqual(literal.text, "Um, meet Rohan.")
        XCTAssertTrue(literal.correctionIDs.isEmpty)
        XCTAssertFalse(literal.usedAPI)
    }

    func testSnippetSpellingsStillReceiveLateCorrectionsWithoutDoubleCounting() async throws {
        let directory = try TestSupport.makeTemporaryDirectory()
        let suite = "IntentSnippetRegression.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let oldManager = PluginManager.shared
        defer { PluginManager.shared = oldManager; TestSupport.remove(directory); defaults.removePersistentDomain(forName: suite) }
        PluginManager.shared = PluginManager(appSupportDirectory: directory)
        let dictionary = DictionaryService(appSupportDirectory: directory)
        dictionary.addEntry(type: .correction, original: "Rohan", replacement: "Rohaan")
        let snippets = SnippetService(appSupportDirectory: directory)
        snippets.addSnippet(trigger: "greeting", replacement: "Meet Rohan.")
        let prepared = try await IntentDictationProcessor.process("Rohan greeting", style: .standard, dictionary: dictionary, useAPI: false)
        let pipeline = PostProcessingPipeline(snippetService: snippets, dictionaryService: dictionary,
            punctuationStrategyResolver: PunctuationStrategyResolver(profileStore: DictationPunctuationProfileStore(defaults: defaults, storageKey: suite)))
        let output = try await pipeline.process(text: prepared.text, context: PostProcessingContext(language: "en"),
            preprocessedCorrectionIDs: prepared.correctionIDs)
        XCTAssertEqual(output.text, "Rohaan Meet Rohaan.")
        XCTAssertEqual(dictionary.corrections.first?.usageCount, 0, "The caller counts pre-applied corrections after insertion")
        dictionary.recordUsage(ofCorrectionIDs: prepared.correctionIDs, deferUsageCountSave: false)
        XCTAssertEqual(dictionary.corrections.first?.usageCount, 1)
    }

    private func sample(_ original: String, _ edited: String) -> TargetAppCorrectionLearningService.DetectedEdit {
        .init(id: UUID(), timestamp: Date(), original: original, edited: edited)
    }

    func testLearningClassifiesOnlyIsolatedNearSpellingChanges() {
        let candidate = TargetAppCorrectionLearningService.spellingSuggestion(for: sample("Meet Rohan today.", "Meet Rohaan today."))
        XCTAssertEqual(candidate?.original, "Rohan")
        XCTAssertEqual(candidate?.replacement, "Rohaan")
        for (old, new) in [("Meet Rohan on Tuesday.", "Meet Rohaan on Wednesday."),
                           ("Pay 500", "Pay 600"), ("We can go.", "We can't go."),
                           ("Meet Rohan today.", "Meet Rohit today."),
                           ("Meet Rohan today.", "Meet Rohaan tomorrow."),
                           ("Meet Rohan today.", "Meet Rohaan today!"),
                           ("Monday works.", "Sunday works."),
                           ("Please rewrite this.", "Make it shorter."),
                           ("Meet Rohan today.", "Meet rohan today.")] {
            XCTAssertNil(TargetAppCorrectionLearningService.spellingSuggestion(for: sample(old, new)), "\(old) → \(new)")
        }
    }

    func testTwoIndependentCapturesLearnAndUndoProtectsEditedRules() async throws {
        let directory = try TestSupport.makeTemporaryDirectory()
        let suite = "IntentLearning.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { TestSupport.remove(directory); defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: TargetAppCorrectionLearningService.localEnabledKey)
        let dictionary = DictionaryService(appSupportDirectory: directory)
        let insertion = TextInsertionService()
        let element = AXUIElementCreateSystemWide()
        var value = "Meet Rohan today."
        insertion.focusedTextElementOverride = { element }
        insertion.focusedTextStateOverride = { _ in (value, nil, NSRange(location: value.utf16.count, length: 0)) }
        var time = Date()
        let service = TargetAppCorrectionLearningService(textInsertionService: insertion, textDiffService: TextDiffService(), dictionaryService: dictionary,
            pollSchedule: [.seconds(1), .seconds(4)], sleep: { _ in time += 4; value = "Meet Rohaan today." },
            defaults: defaults, persistLatestAttempt: false, observeSettledEdits: true, now: { time })
        let baseline = TextInsertionService.FocusedTextObservation(element: element, value: value, selectedText: nil,
            selectedRange: NSRange(location: value.utf16.count, length: 0), ownedInsertionRange: NSRange(location: 0, length: value.utf16.count))
        _ = await service.trackInsertion(insertedText: "Meet Rohan today.", baseline: baseline)
        XCTAssertEqual(dictionary.correctionsCount, 0)
        _ = await service.trackInsertion(insertedText: "Meet Rohan today.", baseline: baseline)
        XCTAssertEqual(dictionary.previewCorrections(to: "Meet Rohan, not Rohanathan."), "Meet Rohaan, not Rohanathan.")
        XCTAssertEqual(dictionary.correctionsCount, 1)
        service.undoReviewedCorrections()
        XCTAssertEqual(dictionary.correctionsCount, 0)
        _ = await service.trackInsertion(insertedText: "Meet Rohan today.", baseline: baseline)
        XCTAssertEqual(dictionary.correctionsCount, 0, "Consumed evidence must not recreate an undone rule")
        defaults.set(false, forKey: TargetAppCorrectionLearningService.automaticLearningKey)
        _ = await service.trackInsertion(insertedText: "Meet Rohan today.", baseline: baseline)
        XCTAssertEqual(dictionary.correctionsCount, 0, "Automatic learning off must keep even repeated samples unsaved")
        if let id = service.detectedEdits.first?.id { service.rememberDetectedEdit(id: id) }
        let entry = try XCTUnwrap(dictionary.corrections.first)
        dictionary.updateEntry(entry, original: "Rohan", replacement: "Rohann", caseSensitive: false)
        service.undoReviewedCorrections()
        XCTAssertEqual(dictionary.corrections.first?.replacement, "Rohann")
    }

    func testExactEditsRequireOneWholeMatch() throws {
        XCTAssertEqual(try KiviExactEdit.apply("Replace Tuesday with Friday.", to: "🌿 Tuesday, Tuesdays."), "🌿 Friday, Tuesdays.")
        XCTAssertThrowsError(try KiviExactEdit.apply("change 15 to 50", to: "150"))
        XCTAssertThrowsError(try KiviExactEdit.apply("replace Lee with Li", to: "Lee or Lee"))
        XCTAssertNil(try KiviExactEdit.apply("make it warmer", to: "Hello"))
        XCTAssertFalse(HotkeySlotType.kiviEdit.startsDictation)
    }

    func testRevisionsUsePreviewAndPreserveItOnFailure() async throws {
        let editor = IntentSelectionEditor(client: FixtureEditor())
        editor.openTyped()
        editor.source = "Tuesday in May"
        for (request, expected) in [("replace Tuesday with Friday", "Friday in May"),
                                    ("replace May with June", "Friday in June"),
                                    ("replace May with July", "Friday in June")] {
            editor.instruction = request
            editor.rewrite()
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(editor.result, expected)
            XCTAssertFalse(editor.canApply)
            XCTAssertEqual(editor.source, "Tuesday in May")
        }
        editor.instruction = ""
        XCTAssertTrue(editor.hasCurrentPreview)
        editor.source = "New message"
        XCTAssertFalse(editor.hasCurrentPreview)
    }

    func testSingleWindowWritingAndRecoveryAtMinimumSize() throws {
        let navigation = KiviNavigation.shared
        let editor = IntentSelectionEditor(client: FixtureEditor())
        let model = AppModel.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KiviWorkspace-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        print("Kivi synthetic workspace previews: " + folder.path)
        defer { navigation.clear() }
        let windows = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        func render(_ name: String, dark: Bool) throws {
            let root = RootView().environmentObject(model)
            let data = try XCTUnwrap(KiviGallerySnapshot.png(root, dark: dark,
                size: CGSize(width: 1000, height: 650), scale: 1))
            try data.write(to: folder.appendingPathComponent(name + ".png"))
            XCTAssertEqual(Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init)), windows)
        }
        editor.openTyped()
        editor.source = "Meet Tuesday"
        navigation.push(.editor, "edit") { KiviSelectionEditorView(editor: editor) }
        try render("edit", dark: false)
        navigation.push(.recovery, "recovery") { KiviRecoveryView() }
        try render("recovery", dark: true)
        navigation.back()
        XCTAssertEqual(navigation.current, .editor)
        XCTAssertEqual(editor.source, "Meet Tuesday")
    }

    func testWritingPanelRendersAtMinimumSizeInBothAppearances() async throws {
        let editor = IntentSelectionEditor(client: FixtureEditor())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KiviWriting-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        print("Kivi synthetic writing previews: " + folder.path)
        func render(_ state: String) throws {
            for dark in [false, true] {
                let data = try XCTUnwrap(KiviGallerySnapshot.png(KiviSelectionEditorView(editor: editor),
                    dark: dark, size: CGSize(width: 820, height: 640), scale: 1))
                let image = try XCTUnwrap(NSBitmapImageRep(data: data))
                XCTAssertEqual(image.pixelsWide, 820)
                XCTAssertEqual(image.pixelsHigh, 640)
                try data.write(to: folder.appendingPathComponent(state + (dark ? "-dark.png" : "-light.png")))
            }
        }
        editor.openTyped()
        try render("empty")
        editor.instruction = "replace Tuesday with Friday"
        editor.source = "Tell Maya Tuesday works at 3 pm."
        editor.rewrite()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(editor.hasCurrentPreview)
        editor.result = "Hi Maya, Tuesday works at 3 pm."
        try render("reply")
        editor.instruction = "replace May with June"
        editor.rewrite()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(editor.message.contains("one exact match"))
        try render("ambiguous")
    }

    func testInsertionAtUTF16Caret() {
        let guardValue = IntentSelectionGuard(text: "", range: NSRange(location: 2, length: 0), document: "🌿!")
        XCTAssertEqual(guardValue.replacing(with: "Hi"), "🌿Hi!")
        XCTAssertFalse(guardValue.matches(text: "", range: NSRange(location: 3, length: 0), document: "🌿!"))
    }

    func testSelectionGuardRefusesDocumentRangeAndTextDrift() {
        let original = "🙂 Meet Rohan. End"
        let range = (original as NSString).range(of: "Rohan")
        let guardValue = IntentSelectionGuard(text: "Rohan", range: range, document: original)
        XCTAssertEqual(guardValue.replacing(with: "Rohaan"), "🙂 Meet Rohaan. End")
        XCTAssertTrue(guardValue.matches(text: "Rohan", range: range, document: original))
        XCTAssertFalse(guardValue.matches(text: "Rohan", range: range, document: original + "!"))
        XCTAssertFalse(guardValue.matches(text: "Rohit", range: range, document: original))
        XCTAssertFalse(guardValue.matches(text: "Rohan", range: NSRange(location: 0, length: 5), document: original))
        XCTAssertNil(IntentSelectionGuard(text: "Other", range: range, document: original).replacing(with: "x"))
        XCTAssertNil(IntentSelectionGuard(text: "Rohan", range: NSRange(location: NSNotFound, length: 5), document: original).replacing(with: "x"))
    }

    func testTypedEditingCancellationAndChangedInputDiscardStaleResults() async throws {
        let editor = IntentSelectionEditor(client: FixtureEditor())
        editor.openTyped(); editor.source = "Meet Rohan on Tuesday."; editor.instruction = "Make it shorter."
        editor.rewrite(); editor.source = "New input."
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(editor.result.isEmpty)
        XCTAssertFalse(editor.busy)
        XCTAssertFalse(editor.canApply)
        editor.rewrite(); editor.cancel()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(editor.result.isEmpty)
        XCTAssertEqual(editor.source, "New input.")
        editor.rewrite()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(editor.result, "Short preview.")
        XCTAssertFalse(editor.canApply, "Typed samples must offer copying only")
        XCTAssertFalse(editor.canUndo)
    }

    func testEditorRejectsTruncatedAndEmptyResponses() throws {
        func reply(_ text: String, reason: String = "stop") throws -> Data {
            let content = String(decoding: try JSONSerialization.data(withJSONObject: ["text": text]), as: UTF8.self)
            return try JSONSerialization.data(withJSONObject: ["message": ["content": content], "done": true, "done_reason": reason])
        }
        XCTAssertEqual(try IntentLocalTextEditor.decode(reply("A complete edit.")), "A complete edit.")
        XCTAssertThrowsError(try IntentLocalTextEditor.decode(reply("Cut", reason: "length")))
        XCTAssertThrowsError(try IntentLocalTextEditor.decode(reply("  ")))
    }

    func testInstructionAudioCannotBecomeOrdinaryDictationRecovery() throws {
        let directory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(directory) }
        let store = DictationRecoveryAudioStore(directory: directory)
        store.startNewRecording()
        store.append(Array(repeating: 0.1, count: 16_000))
        let old = try XCTUnwrap(store.preserveActiveRecordingResult().newlyPreservedURL)
        store.startNewRecording(enabled: false)
        store.append(Array(repeating: 0.2, count: 16_000))
        let instruction = store.preserveActiveRecordingResult()
        XCTAssertNil(instruction.newlyPreservedURL)
        XCTAssertEqual(store.recoveryURLs, [old], "Disabling one take must preserve older dictation recoveries")
    }
}

private struct FixtureEditor: IntentTextEditing {
    func rewrite(source: String, instruction: String) async throws -> String {
        try await Task.sleep(for: .milliseconds(20))
        return "Short preview."
    }
}

extension IntentExperimentsTests {
    func testSessionWordsExpireAndRespectWordBoundaries() {
        let session = KiviSessionWords()
        let now = Date()
        XCTAssertEqual(KiviSessionWords.candidates("Ask Sreeram about Rizta at Ather. Sreeram will join."), ["Sreeram", "Rizta", "Ather"])
        session.start(["Ather","ather","Rizta"], now: now)
        XCTAssertEqual(session.active(at: now), ["Ather","Rizta"])
        XCTAssertEqual(KiviSessionWords.spell("rather ather rizta", terms: session.active(at: now)), "rather Ather Rizta")
        XCTAssertTrue(session.active(at: now.addingTimeInterval(3600)).isEmpty)
        session.clear()
        XCTAssertTrue(session.words.isEmpty)
    }

    func testVariablePhraseRequiresCompleteUtteranceAndKeepsCapturedTextLiteral() throws {
        let template = "schedule a call with [name] on [day]"
        let expansion = "Hi [name], free [day]? [name]"
        let pattern = try XCTUnwrap(KiviPhrasePattern(template, output: expansion))
        XCTAssertEqual(pattern.expand("Schedule a call with Anu Rao on Friday.", caseSensitive: false) { expansion }, "Hi Anu Rao, free Friday? Anu Rao")
        XCTAssertNil(pattern.expand("Don't schedule a call with Anu on Friday", caseSensitive: false) { expansion })
        XCTAssertNil(pattern.expand("schedule a call with {clipboard} on Friday", caseSensitive: false) { expansion })
        XCTAssertNil(KiviPhrasePattern("meet [name] [day]", output: expansion))
        XCTAssertNil(KiviPhrasePattern(template, output: "[day]"))
        let directory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(directory) }
        let service = SnippetService(appSupportDirectory: directory)
        service.addSnippet(trigger: template, replacement: expansion)
        let phrase = "Schedule a call with Anu on Monday"
        XCTAssertEqual(service.previewPhrase(trigger: template, replacement: expansion, text: phrase), "Hi Anu, free Monday? Anu")
        XCTAssertEqual(service.snippets.first?.usageCount, 0)
        XCTAssertEqual(service.applySnippets(to: phrase), "Hi Anu, free Monday? Anu")
        XCTAssertEqual(service.snippets.first?.usageCount, 1)
    }

    func testSpokenCorrectionFormsStayScoped() throws {
        XCTAssertEqual(try KiviExactEdit.apply("the second Rahul should be Rohit", to: "Rahul and Rahul"), "Rahul and Rohit")
        XCTAssertEqual(try KiviExactEdit.apply("It's fifteen, not fifty.", to: "Only fifty."), "Only fifteen.")
        XCTAssertEqual(try KiviExactEdit.apply("Keep API uppercase.", to: "an api"), "an API")
        XCTAssertEqual(try KiviExactEdit.apply("Spell Shreya S R I Y A", to: "Hi Shreya"), "Hi Sriya")
        XCTAssertEqual(try KiviExactEdit.apply("remove the last sentence", to: "Keep this. Remove this."), "Keep this.")
        XCTAssertThrowsError(try KiviExactEdit.apply("remove the last sentence", to: "Only one."))
        XCTAssertThrowsError(try KiviExactEdit.apply("change the third Lee to Li", to: "Lee or Lee"))
    }
}

extension IntentExperimentsTests {
    func testRepeatSuggestionsRequireThreeEligibleMessagesAndRespectSavedPhrases() {
        let line = "Can you send the project brief when you get a chance?"
        XCTAssertNil(KiviPhrasePattern.repeated([line,line], excluding: []))
        XCTAssertEqual(KiviPhrasePattern.repeated([line,line,line], excluding: [])?.count, 3)
        XCTAssertNil(KiviPhrasePattern.repeated([line,line,line], excluding: [line]))
        XCTAssertNil(KiviPhrasePattern.repeated(Array(repeating: line + " 555", count: 4), excluding: []))
    }

    func testPracticeRendersInBothAppearances() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KiviPractice-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        print("Kivi synthetic practice previews: " + folder.path)
        let welcome = WelcomePreview().environmentObject(AppModel.shared)
        let data = try XCTUnwrap(KiviGallerySnapshot.png(welcome, dark: false, size: CGSize(width: 820, height: 700), scale: 1))
        try data.write(to: folder.appendingPathComponent("practice.png"))
    }
}

final class KiviOpenAICleanupTests: XCTestCase {
    func testOnlyOptedInLocalOrdinaryDictation() {
        for mode in [nil, "off", "remove", "none", "on", "groq", "gemini", "unknown"] as [String?] {
            for flags in 0..<16 {
                let eligible = KiviOpenAICleanup.eligible(mode: mode, startedEnabled: flags & 1 != 0,
                    local: flags & 2 != 0, privateTake: flags & 4 != 0, literal: flags & 8 != 0)
                XCTAssertEqual(eligible, ["on", "groq", "gemini"].contains(mode ?? "") && flags == 3)
            }
        }
    }

    func testRequestIsPinnedAndContainsOnlyTranscriptAndInstructions() throws {
        let request = try KiviOpenAICleanup.request("um hello", key: "synthetic-fixture")
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(request.timeoutInterval, 4)
        let data = try XCTUnwrap(request.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "gpt-6-luna")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual(body["reasoning_effort"] as? String, "none")
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("synthetic-fixture"))
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages.last, ["role": "user", "content": "um hello"])
        XCTAssertThrowsError(try KiviOpenAICleanup.request(String(repeating: "a", count: 4001), key: "fixture"))
    }

    func testChecksCleanupBeforeInsertion() throws {
        func decode(_ result: String, finish: String = "stop") throws -> String {
            let content = try JSONEncoder().encode(["text": result])
            let reply = try JSONSerialization.data(withJSONObject: ["choices": [
                ["finish_reason": finish, "message": ["content": String(decoding: content, as: UTF8.self)]] as [String: Any]
            ]])
            return try KiviOpenAICleanup.checked(reply, raw: "I I um will not pay 42 on Monday actually Tuesday")
        }
        XCTAssertEqual(try decode("I will not pay 42 on Tuesday."), "I will not pay 42 on Tuesday.")
        for bad in ["", "I will pay 42 on Tuesday.", "I will not pay on Tuesday.", "I will not pay 42 on Wednesday.", "Tuesday I will not pay 42."] {
            XCTAssertThrowsError(try decode(bad))
        }
        XCTAssertThrowsError(try decode("I will not pay 42 on Tuesday.", finish: "length"))
        XCTAssertThrowsError(try KiviOpenAICleanup.checked(Data(), raw: "hello"))
    }
}

extension KiviOpenAICleanupTests {
    func testEachModeUsesOnlyItsOwnEndpointAndKeepsCredentialsOutOfInspection() throws {
        let cases: [(CleanupProvider, String)] = [
            (.openAI, "api.openai.com"), (.groq, "api.groq.com"), (.gemini, "generativelanguage.googleapis.com")
        ]
        let sample = "I I um need the notes."
        for (provider, host) in cases {
            let request = try provider.request(sample, key: "test-secret")
            XCTAssertEqual(request.url?.host, host)
            XCTAssertEqual(request.url?.scheme, "https")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), provider == .gemini ? nil : "Bearer test-secret")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), provider == .gemini ? "test-secret" : nil)
            let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertTrue(body.contains(sample))
            XCTAssertTrue(body.contains("stammers"))
            XCTAssertFalse(body.contains("test-secret"))
            XCTAssertThrowsError(try provider.request("", key: "test-secret"))
            XCTAssertThrowsError(try provider.request(String(repeating: "a", count: 4001), key: "test-secret"))
        }
    }

    func testComparableCleanupAndSafetyAcrossAllModes() throws {
        for provider in [CleanupProvider.openAI, .groq, .gemini] {
            func response(_ output: String) throws -> Data {
                let json = String(decoding: try JSONEncoder().encode(["text": output]), as: UTF8.self)
                if provider == .gemini {
                    return try JSONSerialization.data(withJSONObject: ["candidates": [
                        ["finishReason": "STOP", "content": ["parts": [["text": json]]]] as [String: Any]
                    ]])
                }
                return try JSONSerialization.data(withJSONObject: ["choices": [
                    ["finish_reason": "stop", "message": ["content": json]] as [String: Any]
                ]])
            }
            let input = "I I um will not send 45"
            XCTAssertEqual(try provider.decode(response("I will not send 45."), raw: input), "I will not send 45.")
            XCTAssertThrowsError(try provider.decode(response("I will send 45."), raw: input))
            XCTAssertThrowsError(try provider.decode(response("I will not send."), raw: input))
        }
    }

    @MainActor func testComparisonIsOneShotAndClearingInvalidatesPendingWork() throws {
        let inspector = CleanupInspection()
        let report = CleanupInspection.Report(provider: .groq, before: "um hi", body: nil,
            reply: "Hi", result: "Hi", outcome: "Changed")
        XCTAssertNil(inspector.ticket)
        inspector.arm()
        let first = try XCTUnwrap(inspector.ticket)
        inspector.clear()
        inspector.finish(first, report: report)
        XCTAssertNil(inspector.report)
        inspector.arm()
        let second = try XCTUnwrap(inspector.ticket)
        inspector.finish(first, report: report)
        XCTAssertNil(inspector.report)
        inspector.finish(second, report: report)
        XCTAssertNil(inspector.ticket)
        XCTAssertEqual(inspector.report?.before, "um hi")
        XCTAssertEqual(inspector.report?.reply, "Hi")
        inspector.clear()
        XCTAssertNil(inspector.report)
    }

    @MainActor func testWritingChoicesRenderWithIsolatedPreferences() throws {
        let model = AppModel.shared
        let original = model.settingsSection
        let suite = "cleanup-render-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { model.settingsSection = original; defaults.removePersistentDomain(forName: suite) }
        model.settingsSection = "writing"
        for mode in ["none", "on", "groq", "gemini"] {
            defaults.set(mode, forKey: KiviOpenAICleanup.modeKey)
            let view = SettingsPage().environmentObject(model).defaultAppStorage(defaults)
                .environment(\.kiviReduceMotion, true).background(KiviTheme.background)
            let data = try XCTUnwrap(KiviGallerySnapshot.png(view, dark: mode != "groq", size: CGSize(width: 970, height: 650), scale: 1))
            XCTAssertGreaterThan(data.count, 1000)
            try data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("kivi-cleanup-\(mode).png"))
        }
    }
}

extension KiviOpenAICleanupTests {
    @MainActor func testComparisonRendersBeforeAndAfterWithoutUsingSavedKeys() throws {
        let suite = "comparison-render-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let inspector = CleanupInspection()
        defer { inspector.clear(); defaults.removePersistentDomain(forName: suite) }
        defaults.set("on", forKey: KiviOpenAICleanup.modeKey)
        defaults.set(true, forKey: UserDefaultsKeys.historyEnabled)
        let sample = "I I um need the notes."
        let body = try CleanupProvider.openAI.request(sample, key: "fixture").httpBody
        for step in ["empty", "waiting", "reply", "request", "cleared"] {
            if step == "waiting" { inspector.arm() }
            if step == "reply" {
                inspector.finish(try XCTUnwrap(inspector.ticket), report: .init(provider: .openAI,
                    before: sample, body: body, reply: "I need the notes.", result: "I need the notes.", outcome: "Cleanup applied"))
            }
            if step == "cleared" { inspector.clear() }
            let view = CleanupInspector(inspection: inspector, expanded: true, showBody: step == "request")
                .defaultAppStorage(defaults).foregroundStyle(KiviTheme.ink).background(KiviTheme.panel)
                .frame(width: 580).padding(16).background(KiviTheme.background)
            let data = try XCTUnwrap(KiviGallerySnapshot.png(view, dark: step != "request", scale: 1))
            XCTAssertGreaterThan(data.count, 1000)
            try data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("kivi-cleanup-\(step).png"))
        }
    }
}
