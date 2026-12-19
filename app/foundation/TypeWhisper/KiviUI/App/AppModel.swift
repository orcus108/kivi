import SwiftUI
import AppKit
import Combine
import ApplicationServices

struct LexiconEntry: Codable, Identifiable, Equatable { var id = UUID(); var heard: String; var written: String }
struct ExpansionEntry: Codable, Identifiable, Equatable { var id = UUID(); var trigger: String; var expansion: String }
struct Take: Identifiable, Equatable, Sendable { var id: UUID; var date: Date; var raw: String; var text: String; var source: String; var isSpeech: Bool; var wordCount: Int { text.split(whereSeparator: \.isWhitespace).count } }
struct WritingStyle: Identifiable, Codable, Equatable {
    var id: String; var name: String; var subtitle: String; var mode: String; var rules: String; var apps: String
    var usesGroupTone: Bool? = nil
    static let defaults: [Self] = [
        .init(id: "developer", name: "developer", subtitle: "terse, and your code stays code", mode: "clear", rules: "Preserve code identifiers, commands, paths and technical terms.", apps: "Cursor, Xcode, Terminal"),
        .init(id: "work", name: "work messaging", subtitle: "clear, quick, and work-ready", mode: "clear", rules: "Preserve every number and commitment.", apps: "Slack, Teams, Zoom"),
        .init(id: "personal", name: "personal messaging", subtitle: "casual, the way you'd tell a friend", mode: "natural", rules: "Keep my wording and casual tone.", apps: "Messages, WhatsApp, Signal"),
        .init(id: "email", name: "email", subtitle: "a little polish. still all you.", mode: "professional", rules: "Use natural paragraphs. Never invent a sign-off or facts.", apps: "Mail, Outlook"),
        .init(id: "other", name: "other apps", subtitle: "your words, just a little clearer", mode: "balanced", rules: "Preserve the meaning and my voice.", apps: "Safari, Notes, Pages")]
}
struct SavedState: Codable {
    // Service-owned collections are projections, never a second persisted database.
    var takes: [Take] = []; var terms: [LexiconEntry] = []; var shortcuts: [ExpansionEntry] = []
    var termNotes: [String: String] = [:]
    var styles = WritingStyle.defaults
    var appOverrides: [String: WritingStyle] = [:]
    var appearance = "dark"; var reduceMotion = false; var locale = "en"; var model = "llama3.2:latest"; var showOrb = true; var literal = false
    var orbLook = "pill"; var orbTheme = "black"; var hideOrb = true
    enum CodingKeys: String, CodingKey { case styles, termNotes, appOverrides, appearance, reduceMotion, locale, model, showOrb, literal, orbLook, orbTheme, hideOrb }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        styles = try c.decodeIfPresent([WritingStyle].self, forKey: .styles) ?? WritingStyle.defaults
        termNotes = try c.decodeIfPresent([String: String].self, forKey: .termNotes) ?? [:]
        appOverrides = try c.decodeIfPresent([String: WritingStyle].self, forKey: .appOverrides) ?? [:]
        appearance = try c.decodeIfPresent(String.self, forKey: .appearance) ?? "dark"
        reduceMotion = try c.decodeIfPresent(Bool.self, forKey: .reduceMotion) ?? false
        locale = try c.decodeIfPresent(String.self, forKey: .locale) ?? "en"
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? "qwen3:1.7b"
        showOrb = try c.decodeIfPresent(Bool.self, forKey: .showOrb) ?? true
        literal = try c.decodeIfPresent(Bool.self, forKey: .literal) ?? false
        orbLook = try c.decodeIfPresent(String.self, forKey: .orbLook) ?? "pill"
        orbTheme = try c.decodeIfPresent(String.self, forKey: .orbTheme) ?? "black"
        hideOrb = try c.decodeIfPresent(Bool.self, forKey: .hideOrb) ?? true
    }

}
extension Take {
    @MainActor init(_ record: TranscriptionRecord) {
        self.init(id: record.id, date: record.timestamp, raw: record.rawText, text: record.finalText,
                  source: record.appName ?? "writing pad", isSpeech: record.engineUsed != "typed")
    }
}

enum Page: String, CaseIterable {
    case record, talk, insights, dictionary, shortcuts, styles, settings
    var title: String { self == .record ? "home" : self == .talk ? "chat" : self == .shortcuts ? "phrases" : rawValue }
    var icon: String { switch self { case .record: "house"; case .talk: "bubble.left"; case .insights: "chart.bar.xaxis"; case .dictionary: "sparkle"; case .shortcuts: "bolt"; case .styles: "line.diagonal"; case .settings: "gearshape" } }
}

@MainActor final class KiviAudioMeter: ObservableObject { @Published var level = 0.0 }

/// Projects the existing dictation state. It never starts a second audio engine.
@MainActor final class SpeechCapture: ObservableObject {
    @Published var isRecording = false; @Published var isBusy = false
    @Published var transcript = ""; let meter = KiviAudioMeter(); @Published var error: String?
    @Published var feedbackMessage: String?
    @Published var feedbackActionTitle: String?
    @Published var isNoSpeechFeedback = false
    private var subscriptions = Set<AnyCancellable>()
    init(_ vm: DictationViewModel) {
        Publishers.CombineLatest4(vm.$state, vm.$actionFeedbackMessage, vm.$actionFeedbackActionTitle, vm.$isNoSpeechFeedback)
            .receive(on: DispatchQueue.main).sink { [weak self] state, feedback, actionTitle, noSpeech in
            self?.isRecording = state == .recording
            let isFeedback = state == .inserting && feedback != nil
            self?.isBusy = state != .idle && state != .recording && !isFeedback
            self?.feedbackMessage = isFeedback ? feedback : nil
            self?.feedbackActionTitle = isFeedback ? actionTitle : nil
            self?.isNoSpeechFeedback = isFeedback && noSpeech
            if case .error(let message) = state { self?.error = message; self?.isBusy = false } else { self?.error = nil }
        }.store(in: &subscriptions)
        vm.$partialText.receive(on: DispatchQueue.main).assign(to: &$transcript)
        vm.$audioLevel.removeDuplicates().receive(on: DispatchQueue.main).map(Double.init).assign(to: &meter.$level)
    }
}
@MainActor final class NativeBridge: ObservableObject {
    var hasAccessibility: Bool { AXIsProcessTrusted() }
    func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        objectWillChange.send()
    }
}

@MainActor final class KiviDraftStore: ObservableObject { @Published var text = "" }

@MainActor final class AppModel: ObservableObject {
    static let shared = AppModel()
    @Published var saved = SavedState()
    var previousPage: Page = .record
    @Published var insightPeriod: KiviInsightPeriod = .week
    @Published var takeCopies: [UUID: String] = [:]
    var resetUndo: (before: KiviStyleConfiguration, after: KiviStyleConfiguration)?
    @Published var lastTrashed: Take?
    @Published var page: Page = .record {
        didSet {
            KiviNavigation.shared.clear()
            if page == .settings && oldValue != .settings { previousPage = oldValue }
            if page == .record && oldValue != .record { advanceGreeting() }
        }
    }
    @Published var previousPads: [String] = []
    @Published var padText = ""
    @Published var showWelcome = false
    let writing = KiviDraftStore()
    lazy var talk: KiviTalkConversation = {
        let conversation = KiviTalkConversation()
        conversation.configurationChanged = { [weak self] in self?.refreshWritingPreferences() }
        conversation.protectedTerms = { [weak self] in self?.services.dictionaryService.vocabularyForPrompt(limit: .max) ?? [] }
        return conversation
    }()
    var draft: String { get { writing.text } set { if writing.text != newValue { writing.text = newValue } } }
    private var greetingCycle = KiviGreetingCycle()
    var currentGreeting: (String, String, String) { greetingCycle.current }
    func advanceGreeting(now: Date = Date()) {
        greetingCycle.advance(now: now)
        greeting &+= 1
    }
    @Published var greeting = 0; @Published var toast: String?; @Published var settingsSection = "general"
    @Published var selectedTake: Take?; @Published var selectedStyle: String?
    @Published var styleAppToOpen: String?
    @Published var modelStatus = "loading your dictation engine…"
    @Published var incognito = false { didSet { if incognito != oldValue { updatePrivacy() } } }
    let services: ServiceContainer
    let history: KiviHistoryStore
    let speech: SpeechCapture
    let bridge = NativeBridge()
    let dataDirectory: URL
    private var subscriptions = Set<AnyCancellable>()
    private var termBaseline = Set<UUID>(); private var shortcutBaseline = Set<UUID>()
    private let privacy = KiviPrivacySession()
    private var toastTask: Task<Void, Never>?
    private var previousLiteral = false
    private var processing: Task<Void, Never>?
    private let presentationWriter = KiviPresentationWriter()
    private var stateURL: URL { dataDirectory.appendingPathComponent("kivi-presentation.json") }

    init(services: ServiceContainer = .shared) {
        incognito = privacy.isActive
        self.services = services; history = KiviHistoryStore(service: services.historyService); speech = SpeechCapture(services.dictationViewModel); dataDirectory = AppConstants.appSupportDirectory
        if let data = try? Data(contentsOf: stateURL), let state = try? JSONDecoder().decode(SavedState.self, from: data) { saved = state }
        let styleConfig = KiviStyleRouter.load()
        saved.styles = styleConfig.styles; saved.appOverrides = styleConfig.overrides
        saved.literal = UserDefaults.standard.string(forKey: IntentTextPipeline.styleKey) == "literal"
        saved.locale = services.settingsViewModel.selectedLanguage ?? "en"
        previousLiteral = saved.literal
        refreshTerms(); refreshShortcuts()
        services.dictionaryService.$entries.dropFirst().debounce(for: .milliseconds(20), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.refreshTerms() }.store(in: &subscriptions)
        services.snippetService.$snippets.dropFirst().debounce(for: .milliseconds(20), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.refreshShortcuts() }.store(in: &subscriptions)
        services.dictationViewModel.$lastTranscribedText.compactMap { $0 }.receive(on: DispatchQueue.main).sink { [weak self] text in self?.draft = text }.store(in: &subscriptions)
        services.modelManagerService.objectWillChange.debounce(for: .milliseconds(150), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.refreshEngineStatus() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            let literal = UserDefaults.standard.string(forKey: IntentTextPipeline.styleKey) == "literal"
            if saved.literal != literal { previousLiteral = literal; saved.literal = literal }
            if incognito { privacy.enforce() }
        }.store(in: &subscriptions)
        $saved.map(\.locale).removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] code in self?.services.settingsViewModel.languageSelection = .exact(code.components(separatedBy: "-")[0]) }.store(in: &subscriptions)
        refreshEngineStatus()
    }
    func refreshEngineStatus() {
        let manager = services.modelManagerService
        let name = manager.activeEngineName ?? "local engine"
        let status = manager.isModelReady ? "ready · \(name)" : manager.canTranscribe ? "\(name) · loads locally when needed" : "choose a speech engine"
        if modelStatus != status { modelStatus = status }
    }
    func refreshTerms() {
        let values = services.dictionaryService.entries.map { LexiconEntry(id: $0.id, heard: $0.original, written: $0.replacement ?? $0.original) }
        if saved.terms != values { saved.terms = values }
        termBaseline = Set(values.map(\.id))
    }
    func refreshShortcuts() {
        let values = services.snippetService.snippets.map { ExpansionEntry(id: $0.id, trigger: $0.trigger, expansion: $0.replacement) }
        if saved.shortcuts != values { saved.shortcuts = values }
        shortcutBaseline = Set(values.map(\.id))
    }
    @discardableResult func persistTerms() -> Bool {
        KiviDictionaryAdapter.reconcile(saved.terms, baseline: termBaseline, service: services.dictionaryService)
        refreshTerms()
        return persist()
    }
    @discardableResult func persistShortcuts() -> Bool {
        let snippets = services.snippetService
        let ids = Set(saved.shortcuts.map(\.id))
        let existing = Dictionary(uniqueKeysWithValues: snippets.snippets.map { ($0.id, $0) })
        for entry in snippets.snippets where shortcutBaseline.contains(entry.id) && !ids.contains(entry.id) { snippets.deleteSnippet(entry) }
        for value in saved.shortcuts {
            if let entry = existing[value.id] {
                if entry.trigger != value.trigger || entry.replacement != value.expansion { snippets.updateSnippet(entry, trigger: value.trigger, replacement: value.expansion, caseSensitive: entry.caseSensitive) }
            } else { snippets.addSnippet(trigger: value.trigger, replacement: value.expansion) }
        }
        refreshShortcuts()
        return true
    }
    @discardableResult func trash(_ take: Take) -> Bool {
        guard deleteTake(take.id) else { return false }
        lastTrashed = take
        return true
    }
    @discardableResult func deleteTake(_ id: UUID) -> Bool {
        do {
            try history.delete(id: id)
            notify("moved to recently deleted")
            return true
        } catch {
            notify("couldn’t delete the take. try again.")
            return false
        }
    }

    // Presentation-only save: never scans or mutates service-owned collections.
    @discardableResult func persist() -> Bool {
        if saved.literal != previousLiteral { UserDefaults.standard.set(saved.literal ? "literal" : "automatic", forKey: IntentTextPipeline.styleKey); previousLiteral = saved.literal }
        do {
            let data = try JSONEncoder().encode(saved)
            presentationWriter.write(data, to: stateURL) { [weak self] error in
                if let error { self?.notify("Could not save: \(error.localizedDescription)") }
            }
            return true
        } catch { notify("Could not save: \(error.localizedDescription)"); return false }
    }
    func notify(_ message: String) { lastTrashed = nil; resetUndo = nil; toast = message; scheduleToastDismissal(after: 6) }
    /// Hovering pauses dismissal; leaving gives a short, fresh window to finish reading.
    func holdToast(_ hovering: Bool) {
        guard toast != nil else { return }
        if hovering { toastTask?.cancel(); toastTask = nil } else { scheduleToastDismissal(after: 2) }
    }
    private func scheduleToastDismissal(after seconds: Double) {
        toastTask?.cancel()
        toastTask = Task { try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { toast = nil } }
    }
    @discardableResult
    func copy(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        let copied = NSPasteboard.general.setString(text, forType: .string)
        notify(copied ? "copied" : "couldn’t copy. try again.")
        return copied
    }
    func toggleRecording(external: Bool = false, asInstruction: Bool = false) {
        if asInstruction { services.dictationViewModel.startSelectionInstruction(); return }
        services.dictationViewModel.kiviToggleRecording()
    }
    func cancelRecording() { services.dictationViewModel.kiviCancelRecording() }
    func processDraft() {
        guard processing == nil, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let raw = draft, privateTake = incognito, historyCapture = privacy.captureHistory()
        processing = Task { @MainActor in
            defer { processing = nil }
            do {
                let style = saved.literal ? IntentTextStyle.literal : IntentTextPipeline.style(bundleID: nil, url: nil)
                let processed = try await IntentDictationProcessor.process(raw, style: style, dictionary: services.dictionaryService)
                let styled = style == .literal ? (text: raw, step: Optional<String>.none) : await KiviStyleRouter.process(processed.text, appName: "writing pad", bundleID: nil, protectedTerms: services.dictionaryService.vocabularyForPrompt(limit: .max))
                let result = style == .literal ? raw : services.snippetService.applySnippets(to: styled.text)
                guard draft == raw else { notify("Writing pad changed; the previous result was discarded."); return }
                draft = result
                let wasPrivate = privateTake || incognito || historyCapture.generation != privacy.generation
                let savedTake = privacy.canSaveHistory(historyCapture) && services.historyService.addRecord(rawText: raw, finalText: result, appName: "writing pad", appBundleIdentifier: Bundle.main.bundleIdentifier, durationSeconds: 0, language: "en", engineUsed: "typed", pipelineSteps: processed.steps + [styled.step].compactMap { $0 })
                notify(wasPrivate ? "cleaned · incognito" : savedTake ? "cleaned and saved" : "cleaned")
            } catch { notify(error.localizedDescription) }
        }
    }
    func openEditor(text: String? = nil) { let editor = IntentSelectionEditor.shared; editor.openTyped(); editor.source = text ?? draft }
    func refreshWritingPreferences() {
        let config = KiviStyleRouter.load()
        saved.styles = config.styles; saved.appOverrides = config.overrides
        _ = persist()
    }
    private func storeStyles(_ config: KiviStyleConfiguration) {
        saved.styles = config.styles; saved.appOverrides = config.overrides
        if let data = try? JSONEncoder().encode(config) { UserDefaults.standard.set(data, forKey: KiviStyleRouter.key) }
        _ = persist()
    }
    func saveStyle(_ style: WritingStyle, app: String?) {
        var config = KiviStyleRouter.load()
        config.styles = saved.styles; config.overrides = saved.appOverrides
        config.applyDraft(style, app: app)
        storeStyles(config)
        notify("style saved for previews")
    }
    func deleteStyleGroup(_ id: String) {
        var config = KiviStyleRouter.load(); config.styles = saved.styles; config.overrides = saved.appOverrides
        config.deleteGroup(id); storeStyles(config)
    }
    func resetAppStyle(_ app: String) {
        var config = KiviStyleRouter.load(); config.styles = saved.styles; config.overrides = saved.appOverrides
        let before = config
        config.reset(app); storeStyles(config)
        notify(app + " now uses group rules")
        resetUndo = (before, config)
    }
    func undoStyleReset() {
        guard let prior = resetUndo, KiviStyleRouter.load() == prior.after else {
            notify("Styles changed since the reset. Nothing was overwritten.")
            return
        }
        storeStyles(prior.before)
        notify("app rules restored")
    }
    func applyStyle(_ style: WritingStyle) { openEditor(); IntentSelectionEditor.shared.instruction = "Rewrite in a \(style.mode) style. \(style.rules) Preserve all facts, names and numbers." }
    private func updatePrivacy() {
        privacy.setActive(incognito)
        if incognito { KiviSessionWords.shared.clear(); services.dictationViewModel.kiviMarkPrivateSession(); services.targetAppCorrectionLearningService.stopDetection() }
    }
    func exportHistory() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "kivi-history.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do { try await services.historyService.exportKiviHistory(to: url); notify("history exported") }
            catch { notify("Could not export: \(error.localizedDescription)") }
        }
    }
    func openAdvanced(_ section: String = "general") { KiviAdvancedWindow.shared.show(section) }
}

struct KiviRootHost: View {
    @StateObject private var model = AppModel.shared
    @ObservedObject private var inline = KiviInlineHost.shared
    var body: some View {
        ZStack {
            RootView()
                .overlay(alignment: .bottomTrailing) {
                    KiviLearningFeedback(service: model.services.targetAppCorrectionLearningService).padding(20)
                }
                .disabled(!inline.layers.isEmpty)
                .accessibilityHidden(!inline.layers.isEmpty)
            ForEach(inline.layers) { layer in
                ZStack {
                    KiviTheme.background.ignoresSafeArea()
                    ViewThatFits(in: .vertical) {
                        layer.content
                        ScrollView { layer.content }
                    }
                }
                .disabled(layer.id != inline.layers.last?.id)
                .accessibilityHidden(layer.id != inline.layers.last?.id)
            }
        }.environmentObject(model)
            .preferredColorScheme((model.saved.appearance == "system" ? nil : model.saved.appearance == "light" ? .light : .dark))
            .background(WindowConfigurator())
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { notification in
                restoreKiviFullScreenCapability(after: notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { notification in
                restoreKiviFullScreenCapability(after: notification)
            }
            .task { await KiviLocalEditorRuntime.shared.ensureRunning() }
    }

    private func restoreKiviFullScreenCapability(after notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window.identifier?.rawValue == "kivi-main" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            KiviWindowConfiguratorView.configure(window)
        }
    }
}

/// Preserve native entry identity, enabled state and learning provenance while
/// translating Kivi's preferred-spelling form into vocabulary and alias entries.
@MainActor enum KiviDictionaryAdapter {
    enum WordError: LocalizedError {
        case empty, sameSpelling, duplicate, saveFailed
        var errorDescription: String? {
            switch self {
            case .empty: return "enter a word and, when correcting, its misspelling."
            case .sameSpelling: return "the misspelling and correct spelling must be different."
            case .duplicate: return "this word or misspelling is already in your dictionary. edit the existing entry instead."
            case .saveFailed: return "the word couldn’t be saved. please try again."
            }
        }
    }

    static func grouped(_ values: [LexiconEntry]) -> [LexiconEntry] {
        var result: [LexiconEntry] = []
        var indices: [String: Int] = [:]
        for value in values {
            if let index = indices[value.written] {
                if value.heard != value.written {
                    let previous = result[index].heard == value.written ? [] : [result[index].heard]
                    result[index].heard = (previous + [value.heard]).joined(separator: ", ")
                }
            } else { indices[value.written] = result.count; result.append(value) }
        }
        return result
    }

    static func saveGroupedWord(written: String, misspellings: String?, editing id: UUID?, service: DictionaryService) throws {
        let spelling = written.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spelling.isEmpty else { throw WordError.empty }
        var aliases: [String] = []
        if let misspellings {
            for part in misspellings.split(separator: ",", omittingEmptySubsequences: false) {
                let alias = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !alias.isEmpty else { throw WordError.empty }
                guard alias != spelling else { throw WordError.sameSpelling }
                if !aliases.contains(where: { $0.caseInsensitiveCompare(alias) == .orderedSame }) { aliases.append(alias) }
            }
        }
        let oldSpelling = id.flatMap { key in service.entries.first { $0.id == key } }.map { $0.replacement ?? $0.original }
        if id != nil && oldSpelling == nil { throw WordError.saveFailed }
        let oldEntries = service.entries.filter { oldSpelling != nil && ($0.replacement ?? $0.original) == oldSpelling }
        let oldIDs = Set(oldEntries.map(\.id))
        // Validate the entire draft before changing any stored rules.
        for alias in aliases {
            guard !service.entries.contains(where: {
                !oldIDs.contains($0.id) && $0.type == .correction &&
                $0.original.caseInsensitiveCompare(alias) == .orderedSame && $0.replacement != spelling
            }) else { throw WordError.duplicate }
        }
        for alias in aliases {
            if let existing = oldEntries.first(where: { $0.type == .correction && $0.original.caseInsensitiveCompare(alias) == .orderedSame }) {
                service.updateEntry(existing, original: alias, replacement: spelling, caseSensitive: existing.caseSensitive)
            } else if !service.entries.contains(where: { $0.type == .correction && $0.original.caseInsensitiveCompare(alias) == .orderedSame && $0.replacement == spelling }) {
                service.addEntry(type: .correction, original: alias, replacement: spelling)
            }
            guard service.entries.contains(where: { $0.type == .correction && $0.original.caseInsensitiveCompare(alias) == .orderedSame && $0.replacement == spelling }) else { throw WordError.saveFailed }
        }
        let terms = oldEntries.filter { $0.type == .term }
        if aliases.isEmpty || !terms.isEmpty {
            if let term = terms.first {
                service.updateEntry(term, original: spelling, replacement: nil, caseSensitive: term.caseSensitive, ctcMinSimilarity: term.ctcMinSimilarity)
            } else if !service.entries.contains(where: { $0.type == .term && $0.original == spelling }) {
                service.addEntry(type: .term, original: spelling)
            }
            guard service.entries.contains(where: { $0.type == .term && $0.original == spelling }) else { throw WordError.saveFailed }
        }
        let removed = oldEntries.filter { entry in
            entry.type == .correction && !aliases.contains { $0.caseInsensitiveCompare(entry.original) == .orderedSame }
        }
        try service.deleteEntries(ids: Set(removed.map(\.id)))
    }

    static func saveWord(written: String, misspelling: String?, editing id: UUID?, service: DictionaryService) throws {
        let spelling = written.trimmingCharacters(in: .whitespacesAndNewlines)
        let heard = misspelling?.trimmingCharacters(in: .whitespacesAndNewlines) ?? spelling
        guard !spelling.isEmpty, !heard.isEmpty else { throw WordError.empty }
        guard misspelling == nil || heard != spelling else { throw WordError.sameSpelling }
        let type: DictionaryEntryType = misspelling == nil ? .term : .correction
        guard !service.entries.contains(where: { $0.id != id && $0.type == type && $0.original.caseInsensitiveCompare(heard) == .orderedSame }) else {
            throw WordError.duplicate
        }
        let replacement = type == .term ? nil : spelling
        if let id {
            guard let entry = service.entries.first(where: { $0.id == id }) else { throw WordError.saveFailed }
            entry.type = type
            service.updateEntry(entry, original: heard, replacement: replacement, caseSensitive: entry.caseSensitive,
                                ctcMinSimilarity: entry.ctcMinSimilarity)
        } else {
            service.addEntry(type: type, original: heard, replacement: replacement)
        }
        guard service.entries.contains(where: { $0.type == type && $0.original == heard && $0.replacement == replacement }) else {
            throw WordError.saveFailed
        }
    }

    static func reconcile(_ values: [LexiconEntry], baseline: Set<UUID>, service: DictionaryService) {
        let ids = Set(values.map(\.id))
        let existing = Dictionary(uniqueKeysWithValues: service.entries.map { ($0.id, $0) })
        service.deleteEntries(service.entries.filter { baseline.contains($0.id) && !ids.contains($0.id) })
        for value in values {
            if let entry = existing[value.id] {
                if entry.type == .term {
                    if entry.original != value.written || entry.replacement != nil { service.updateEntry(entry, original: value.written, replacement: nil, caseSensitive: entry.caseSensitive) }
                    if value.heard != value.written {
                        if let alias = service.corrections.first(where: { $0.original.caseInsensitiveCompare(value.heard) == .orderedSame }) {
                            if alias.replacement != value.written { service.updateEntry(alias, original: alias.original, replacement: value.written, caseSensitive: alias.caseSensitive) }
                        } else { service.addEntry(type: .correction, original: value.heard, replacement: value.written) }
                    }
                } else if entry.original != value.heard || entry.replacement != value.written {
                    service.updateEntry(entry, original: value.heard, replacement: value.written, caseSensitive: entry.caseSensitive)
                }
            } else { service.addEntry(type: value.heard == value.written ? .term : .correction, original: value.heard, replacement: value.heard == value.written ? nil : value.written) }
        }
    }
}

/// Keep a single path for commands from the menu, shortcuts and the workspace.
@MainActor final class KiviNavigation: ObservableObject {
    static let shared = KiviNavigation()
    enum Destination: Equatable {
        case editor, recovery, pad, advanced, errors, setup, history
        case plugin(String), premium(String)
    }
    struct Entry {
        let destination: Destination
        let title: String
        let content: AnyView
    }
    @Published private(set) var path: [Entry] = []
    var current: Destination? { path.last?.destination }
    var showsSidebar: Bool {
        switch current {
        case nil, .editor, .pad, .recovery, .errors: true
        default: false
        }
    }

    func push<V: View>(_ destination: Destination, _ title: String, @ViewBuilder content: () -> V) {
        if let index = path.firstIndex(where: { $0.destination == destination }) {
            path = Array(path.prefix(index)) + [Entry(destination: destination, title: title, content: AnyView(content()))]
        } else {
            path.append(Entry(destination: destination, title: title, content: AnyView(content())))
        }
        guard !AppConstants.isRunningTests else { return }
        AppModel.shared.showWelcome = false
        AppModel.shared.selectedTake = nil
        if NSApp.keyWindow?.identifier?.rawValue != "kivi-main" {
            ManagedAppWindowOpener.shared.open(id: "settings")
        }
    }

    func returnTo(_ destination: Destination) -> Bool {
        guard let index = path.lastIndex(where: { $0.destination == destination }) else { return false }
        path = Array(path.prefix(index + 1))
        return true
    }

    func back() {
        guard !path.isEmpty else { return }
        if current == .editor && IntentSelectionEditor.shared.isMutating { return }
        if current == .history && HistoryViewModel.shared.isDirty {
            HistoryViewModel.shared.requestWindowClose()
            return
        }
        path.removeLast()
    }
    func clear() { if !path.isEmpty { path = [] } }
    func remove(_ destination: Destination) { path.removeAll { $0.destination == destination } }
    func pad() { push(.pad, "writing pad") { KiviScratchPage() } }
}
