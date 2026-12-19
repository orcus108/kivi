import SwiftUI
import AppKit

struct KiviHistoryControls: View {
    @ObservedObject var history: KiviHistoryStore
    let searchEnabled: Bool
    let heading: String
    let reduceMotion: Bool
    @State private var showSearch = false
    @State private var searchIconHovered = false
    @FocusState private var searchFocused: Bool
    @FocusState private var searchButtonFocused: Bool

    private var expanded: Bool { showSearch || !history.search.isEmpty }

    var body: some View {
        ZStack(alignment: .leading) {
            if expanded {
                HStack(spacing: KiviSpace.s6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11)).foregroundStyle(KiviTheme.muted)
                        .accessibilityHidden(true)
                    TextField("search your words", text: $history.search)
                        .textFieldStyle(.plain).font(KiviType.footnote)
                        .focused($searchFocused)
                        .disabled(!searchEnabled)
                        .task {
                            await Task.yield()
                            if showSearch && searchEnabled && !Task.isCancelled { searchFocused = true }
                        }
                    Button(action: closeSearch) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(KiviTheme.muted)
                    .accessibilityLabel("close history search")
                    .help("close history search")
                }
                .frame(maxWidth: 210)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(searchEnabled && searchFocused ? KiviTheme.green : KiviTheme.line)
                        .frame(height: 1).allowsHitTesting(false)
                }
                .background(KiviSearchFocusBoundary(focused: $searchFocused))
                .background(KiviEscapeCapture(enabled: searchEnabled && searchFocused, onEscape: closeSearch))
                .onChange(of: searchEnabled) { if !searchEnabled { searchFocused = false } }
                // Unrolls from the magnifier rather than squashing the field's text.
                .transition(reduceMotion ? .opacity : .modifier(
                    active: KiviLeadingClip(progress: 0.12),
                    identity: KiviLeadingClip(progress: 1)
                ).combined(with: .opacity))
                .allowsHitTesting(expanded)
            } else {
                HStack(spacing: KiviSpace.s8) {
                    Text(heading)
                        .font(KiviType.footnoteStrong).foregroundStyle(KiviTheme.muted)
                        .accessibilityAddTraits(.isHeader)
                        .fixedSize()
                    searchButton
                }
                .transition(.opacity)
                .allowsHitTesting(!expanded)
            }
        }
        .animation(reduceMotion ? KiviMotion.reducedFade : KiviMotion.out(0.24), value: expanded)
    }

    private var searchButton: some View {
        Button { showSearch = true } label: {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(searchIconHovered || searchButtonFocused ? KiviTheme.green : KiviTheme.muted)
        .onHover { searchIconHovered = $0 }
        .focused($searchButtonFocused)
        .disabled(!searchEnabled)
        .accessibilityLabel("search history")
        .help("search history")
    }

    private func closeSearch() {
        searchFocused = false
        history.search = ""
        showSearch = false
        searchButtonFocused = true
    }
}


// Observe clicks without consuming them, so row actions and text selection still work.
private struct KiviSearchFocusBoundary: NSViewRepresentable {
    @FocusState.Binding var focused: Bool
    func makeNSView(context: Context) -> BoundaryView {
        let view = BoundaryView()
        view.clearFocus = { focused = false }
        view.isSearchFocused = { focused }
        return view
    }
    func updateNSView(_ view: BoundaryView, context: Context) {
        view.clearFocus = { focused = false }
        view.isSearchFocused = { focused }
    }
    static func dismantleNSView(_ view: BoundaryView, coordinator: ()) { view.stopObserving() }
    final class BoundaryView: NSView {
        var clearFocus: (() -> Void)?
        var isSearchFocused: (() -> Bool)?
        private var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObserving()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      self.isSearchFocused?() == true else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                if !self.bounds.contains(point) {
                    self.clearFocus?()
                    window.makeFirstResponder(nil)
                }
                return event
            }
        }
        func stopObserving() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
    }
}

private struct SelectableTake: NSViewRepresentable {
    let text: String
    @Binding var selection: String
    final class Delegate: NSObject, NSTextViewDelegate {
        var update: (String) -> Void = { _ in }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, view.selectedRange().length > 0 else { return }
            update((view.string as NSString).substring(with: view.selectedRange()))
        }
    }
    func makeCoordinator() -> Delegate { Delegate() }
    func makeNSView(context: Context) -> NSTextView {
        let v = NSTextView()
        v.isEditable = false
        v.isSelectable = true
        v.drawsBackground = false
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.widthTracksTextView = true
        v.delegate = context.coordinator
        return v
    }
    func updateNSView(_ v: NSTextView, context: Context) {
        context.coordinator.update = { selection = $0 }
        if v.string != text {
            v.string = text
            v.font = NSFont(name: "Matter-Regular", size: 18) ?? .systemFont(ofSize: 18)
        }
        v.textColor = NSColor(KiviTheme.ink)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, let box = nsView.textContainer, let layout = nsView.layoutManager else { return nil }
        box.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: box)
        return CGSize(width: width, height: ceil(layout.usedRect(for: box).height) + 6)
    }
}

struct TakeDetail: View {
    @EnvironmentObject var model: AppModel
    var take: Take
    @State private var showSource = false
    @State private var confirmEditor = false
    @ObservedObject private var editor = IntentSelectionEditor.shared
    private func editTake() {
        guard !editor.inputLocked || editor.applied else { return }
        editor.openTyped()
        editor.source = selection.isEmpty ? take.text : selection
        confirmEditor = false
    }
    @State private var selection = ""
    @State private var heard = ""
    @State private var spelling = ""
    @State private var warning: String?
    private enum Mode { case read, copy, fix }
    @State private var mode: Mode = .read
    @FocusState private var targetFocused: Bool
    private var draft: Binding<String> {
        Binding(get: { model.takeCopies[take.id] ?? take.text }, set: { model.takeCopies[take.id] = $0 })
    }
    private func close() {
        if mode == .read { model.selectedTake = nil } else { mode = .read }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                AppGlyph(name: take.source, size: 20)
                Text(take.source).font(KiviType.bodyStrong)
                Spacer()
                IconButton(icon: "xmark", label: mode == .read ? "close take" : "back to take", action: close)
                    .keyboardShortcut(.cancelAction)
            }.padding(24)
            Rectangle().fill(KiviTheme.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("\(take.date.formatted(.dateTime.month().day().hour().minute())) · \(take.isSpeech ? "dictated" : "typed")")
                        .font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                    switch mode {
                    case .read:
                        SelectableTake(text: take.text, selection: $selection)
                        HStack {
                            if confirmEditor {
                                Text("Replace the open editor session?").font(KiviType.footnote)
                                Button("cancel") { confirmEditor = false }.buttonStyle(KiviButton(.quiet))
                                Button("replace") { editTake() }.buttonStyle(KiviButton())
                            } else {
                                Button(selection.isEmpty ? "revise this take" : "revise selection") {
                                    if !editor.source.isEmpty || !editor.result.isEmpty { confirmEditor = true }
                                    else { editTake() }
                                }.buttonStyle(KiviButton(.quiet, size: .small))
                            }
                        }.disabled(editor.busy || editor.listening)
                        if !take.raw.isEmpty && take.raw != take.text {
                            Button { showSource.toggle() } label: {
                                Label("compare original", systemImage: showSource ? "chevron.down" : "chevron.right")
                            }.buttonStyle(KiviButton(.quiet, size: .small))
                            if showSource { Text(take.raw).foregroundStyle(KiviTheme.muted).textSelection(.enabled) }
                        }
                    case .copy:
                        Text("edit a copy").font(KiviType.title)
                        KiviTextEditor(text: draft, prompt: "your copy").padding(12).frame(height: 240)
                            .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 12))
                        Text("This draft stays here until you quit Kivi.").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                    case .fix:
                        Text("fix a name").font(KiviType.title)
                        TextField("what Kivi heard", text: $heard).textFieldStyle(.plain).padding(12).background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 10))
                        Image(systemName: "arrow.down").foregroundStyle(KiviTheme.green)
                        TextField("always write as", text: $spelling).textFieldStyle(.plain).padding(12).background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 10)).focused($targetFocused)
                        Text(model.saved.literal ? "Corrections are paused in literal mode." : "Applies to future dictation. This take stays as it is.")
                            .font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                        if let warning { Text(warning).foregroundStyle(KiviTheme.danger) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }
            HStack {
                if mode == .read {
                    Button(model.takeCopies[take.id] == nil ? "edit a copy" : "resume copy") { mode = .copy }.buttonStyle(KiviButton())
                    Button("fix a name") {
                        heard = selection.trimmingCharacters(in: .whitespacesAndNewlines)
                        spelling = ""; warning = nil; mode = .fix
                        targetFocused = !heard.isEmpty
                    }.buttonStyle(KiviButton()).help("Select a phrase first to fill it in")
                    Spacer()
                    IconButton(icon: "doc.on.doc", label: "copy take") { model.copy(take.text) }
                    IconButton(icon: "trash", label: "move to recently deleted", hoverColor: KiviTheme.danger) {
                        if model.trash(take) { model.selectedTake = nil }
                    }
                } else {
                    Button("back", action: close).buttonStyle(KiviButton(.quiet))
                    Spacer()
                    if mode == .copy {
                        Button("copy text") { model.copy(draft.wrappedValue) }.buttonStyle(KiviButton(primary: true)).disabled(draft.wrappedValue.isEmpty)
                    } else {
                        Button("save to dictionary") {
                            do {
                                guard !heard.contains(",") else { warning = "Select one name without commas."; return }
                                try KiviDictionaryAdapter.saveGroupedWord(written: spelling, misspellings: heard, editing: nil, service: model.services.dictionaryService)
                                model.refreshTerms(); mode = .read; selection = ""; model.notify("correction saved")
                            } catch { warning = error.localizedDescription }
                        }.buttonStyle(KiviButton(primary: true)).disabled(heard.isEmpty || spelling.isEmpty)
                    }
                }
            }.padding(20)
        }.font(KiviType.body).background(KiviTheme.background).foregroundStyle(KiviTheme.ink)
            .overlay(alignment: .leading) { Rectangle().fill(KiviTheme.line).frame(width: 1) }
    }
}

private struct LibrarySearch: View {
    @Binding var query: String
    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(KiviTheme.muted)
            TextField("search", text: $query).textFieldStyle(.plain).font(KiviType.body)
            if !query.isEmpty { IconButton(icon: "xmark", label: "clear search") { query = "" } }
        }.padding(.horizontal, 14).frame(height: 42).background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct LibraryExample: View {
    let before: String
    let after: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 20) {
                Text(before).foregroundStyle(KiviTheme.muted)
                Image(systemName: "arrow.right").foregroundStyle(KiviTheme.green)
                Text(after).multilineTextAlignment(.leading)
                Spacer()
                Text("try example").font(KiviType.footnoteStrong).foregroundStyle(KiviTheme.green)
            }.font(KiviType.callout).padding(24).background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain)
    }
}

struct DictionaryPage: View {
    @State private var showImport = false
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var query = ""
    @State private var showForm = false
    @State private var termDrafts: [UUID?: (String, String, Bool)] = [:]
    @State private var misspelling = ""
    @State private var correctMisspelling = false
    @State private var formError: String?
    @FocusState private var wordFocused: Bool
    @State private var written = ""
    @State private var editID: UUID?
    @State private var pendingDeletion: LexiconEntry?
    @State private var addButtonCenter: CGPoint?
    @State private var pageFrame: CGRect = .zero
    @State private var formOrigin: UnitPoint?
    /// The word just saved, tinted briefly where it lands in the list.
    @State private var justSaved: String?
    var body: some View {
        let terms = visibleTerms.filter { query.isEmpty || $0.heard.localizedCaseInsensitiveContains(query) || $0.written.localizedCaseInsensitiveContains(query) }
        ScrollView {
            PageContent {
                VStack(alignment: .leading, spacing: KiviSpace.s24) {
                    HStack(spacing: KiviSpace.s12) {
                        PageTitle(title: "dictionary")
                        Spacer()
                        Button { showImport = true } label: {
                            Label("import", systemImage: "tray.and.arrow.down")
                        }.buttonStyle(KiviButton())
                        Button { beginNewTerm() } label: {
                            Label("add a word", systemImage: "plus")
                        }.buttonStyle(KiviButton(primary: true))
                            .kiviReportCenter(into: $addButtonCenter)
                    }
                    if model.saved.literal { Text("Corrections paused in literal mode").foregroundStyle(KiviTheme.muted) }
                    if model.saved.terms.isEmpty {
                        LibraryExample(before: "key view", after: "Kivi") {
                            beginNewTerm(); correctMisspelling = true; misspelling = "key view"; written = "Kivi"
                        }
                    } else {
                        LibrarySearch(query: $query)
                        if terms.isEmpty { Text("no matching spellings").foregroundStyle(KiviTheme.muted) }
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(terms) { term in
                            KiviHoverRow { hoverState in
                            HStack {
                                Button { beginEditing(term) } label: {
                                    HStack(spacing: KiviSpace.s12) {
                                        if term.heard != term.written {
                                            Text(term.heard).lineLimit(nil).fixedSize(horizontal: false, vertical: true).foregroundStyle(KiviTheme.muted)
                                            Image(systemName: "arrow.right").font(.system(size: 14)).foregroundStyle(KiviTheme.muted)
                                        }
                                        Text(term.written)
                                    }
                                    .font(KiviType.callout).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(term.heard == term.written ? term.written : "\(term.heard) → \(term.written)")
                                }.buttonStyle(.plain)
                                HStack(spacing: KiviSpace.s4) {
                                    IconButton(icon: "trash", label: "remove \(term.written)", hoverColor: KiviTheme.danger) { pendingDeletion = term }
                                }.foregroundStyle(KiviTheme.muted)
                            }.frame(minHeight: 55).padding(.vertical, KiviSpace.s8).contentShape(Rectangle()).onHover { hoverState.wrappedValue = $0 }
                                .background {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(KiviTheme.green.opacity(justSaved == term.written ? 0.12 : 0))
                                        .padding(.horizontal, -KiviSpace.s8)
                                }
                            }
                            if term.id != terms.last?.id {
                                Rectangle().fill(KiviTheme.line).frame(height: 1)
                            }
                        }
                    }.padding(.top, KiviSpace.s6).kiviReveal(1)
                    if !model.incognito { KiviSessionWordPanel() }
                }
            }
        }
        .kiviReportFrame(into: $pageFrame)
        .onChange(of: showForm) { _, open in
            if !open && (!written.isEmpty || !misspelling.isEmpty) { termDrafts[editID] = (written, misspelling, correctMisspelling) }
        }
        .kiviInline(isPresented: $showImport) { KiviDictionaryImportView() }
        .kiviInline(item: $pendingDeletion) { term in deletionDialog(for: term) }
        .overlay {
            if showForm {
                libraryFormOverlay(reduceMotion: reduceFormMotion, origin: formOrigin, onDismiss: { showForm = false }) { termForm }
            }
        }
    }
    private func deletionDialog(for term: LexiconEntry) -> some View {
        let isCorrection = term.heard != term.written
        let label = isCorrection ? "\(term.heard) → \(term.written)" : term.written
        return VStack(alignment: .leading, spacing: KiviSpace.s24) {
            HStack(alignment: .top, spacing: KiviSpace.s20) {
                Text("delete “\(label)”?").font(KiviType.display).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                IconButton(icon: "xmark", label: "cancel deletion") { pendingDeletion = nil }
            }
            Text(isCorrection ? "kivi will no longer correct these mishearings." : "kivi will no longer remember this word.")
                .font(KiviType.body).foregroundStyle(KiviTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: KiviSpace.s12) {
                Spacer()
                Button("cancel") { pendingDeletion = nil }
                    .buttonStyle(KiviButton(.quiet)).keyboardShortcut(.defaultAction)
                Button(isCorrection ? "delete correction" : "delete word", role: .destructive) {
                    model.saved.terms.removeAll { $0.written == term.written }
                    model.persistTerms()
                    pendingDeletion = nil
                }.buttonStyle(KiviButton(.destructive))
            }.padding(.top, KiviSpace.s4)
        }
        .padding(KiviSpace.s32).frame(width: 480).foregroundStyle(KiviTheme.ink)
        .background(KiviTheme.panel)
        .onExitCommand { pendingDeletion = nil }
    }
    private var visibleTerms: [LexiconEntry] {
        KiviDictionaryAdapter.grouped(model.saved.terms)
    }
    private var reduceFormMotion: Bool { model.saved.reduceMotion || systemReduceMotion }
    private var canSaveTerm: Bool {
        let word = written.trimmingCharacters(in: .whitespacesAndNewlines)
        let heard = correctMisspelling ? misspelling.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        guard !word.isEmpty, !correctMisspelling || !heard.isEmpty else { return false }
        guard let editID else { return true }
        guard let original = visibleTerms.first(where: { $0.id == editID }) else { return false }
        return word != original.written || heard != (original.heard == original.written ? "" : original.heard)
    }
    private var termForm: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s32) {
            HStack {
                Text(editID == nil ? "add a word" : "edit word").font(KiviTheme.serif(30))
                Spacer()
                IconButton(icon: "xmark", label: "close") { showForm = false }
            }
            HStack(spacing: 8) {
                ForEach([false, true], id: \.self) { fix in
                    Button { correctMisspelling = fix } label: {
                        Text(fix ? "fix a mishearing" : "add a spelling").font(KiviType.body).padding(10)
                    }.buttonStyle(KiviChoiceStyle(selected: correctMisspelling == fix))
                        .accessibilityAddTraits(correctMisspelling == fix ? .isSelected : [])
                }
            }
            HStack(alignment: .bottom, spacing: KiviSpace.s24) {
                if correctMisspelling {
                    wordField("what kivi hears", prompt: "e.g. Kiwi, KV", text: $misspelling)
                    Image(systemName: "arrow.right").foregroundStyle(KiviTheme.muted).padding(.bottom, KiviSpace.s12)
                }
                wordField("preferred spelling", prompt: "e.g. Sarvam", text: $written)
                    .focused($wordFocused)
            }.kiviReveal(1)
            if correctMisspelling, let conflict = visibleTerms.first(where: { term in
                term.id != editID && term.written != written && term.heard != term.written &&
                term.heard.components(separatedBy: ", ").contains(where: { $0.caseInsensitiveCompare(misspelling) == .orderedSame })
            }) {
                Button("edit existing · " + conflict.heard + " → " + conflict.written) {
                    termDrafts[editID] = (written, misspelling, correctMisspelling)
                    beginEditing(conflict)
                }.buttonStyle(KiviButton(.quiet))
            }
            if let formError { Text(formError).font(KiviType.footnote).foregroundStyle(KiviTheme.ink) }
            HStack(spacing: KiviSpace.s12) {
                Spacer()
                Button("cancel") { showForm = false }.buttonStyle(KiviButton(.quiet)).keyboardShortcut(.cancelAction)
                Button(editID == nil ? "add word" : "save changes") { saveTerm() }
                    .buttonStyle(KiviButton(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(!canSaveTerm)
            }.kiviReveal(3)
        }
        .padding(KiviSpace.s32).frame(width: 560).foregroundStyle(KiviTheme.ink)
        .background(KiviTheme.panel)
        .onAppear { wordFocused = true }
        .onChange(of: written) { _, _ in formError = nil }
        .onChange(of: misspelling) { _, _ in formError = nil }
        .onChange(of: correctMisspelling) { _, _ in formError = nil }
        .onExitCommand { showForm = false }
    }
    private func wordField(_ label: String, prompt: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: KiviSpace.s12) {
            Text(label).font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
            TextField(prompt, text: text).textFieldStyle(.plain).font(KiviType.titleRegular)
                .onSubmit { saveTerm() }
            Rectangle().fill(KiviTheme.muted.opacity(0.6)).frame(height: 1)
        }.frame(maxWidth: .infinity)
    }
    private func beginNewTerm() {
        (written, misspelling, correctMisspelling) = termDrafts[nil] ?? ("", "", false)
        formError = nil; editID = nil
        formOrigin = kiviAnchor(addButtonCenter, in: pageFrame)
        showForm = true
    }
    private func beginEditing(_ term: LexiconEntry) {
        (written, misspelling, correctMisspelling) = termDrafts[term.id] ?? (term.written, term.heard == term.written ? "" : term.heard, term.heard != term.written)
        editID = term.id; formError = nil; formOrigin = nil; showForm = true
    }
    private func saveTerm() {
        guard canSaveTerm else { return }
        do {
            try KiviDictionaryAdapter.saveGroupedWord(written: written, misspellings: correctMisspelling ? misspelling : nil,
                                               editing: editID, service: model.services.dictionaryService)
            model.refreshTerms()
            query = ""
            showForm = false
            kiviFlashSaved(written.trimmingCharacters(in: .whitespacesAndNewlines), into: $justSaved)
            termDrafts[editID] = nil; written = ""; misspelling = ""
            model.notify(editID == nil ? "word added" : "word updated")
        } catch { formError = error.localizedDescription }
    }
}

struct ShortcutsPage: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var query = ""
    @State private var showForm = false
    @State private var phraseDrafts: [UUID?: (String, String)] = [:]
    @State private var rehearsal = ""
    @State private var trigger = ""
    @State private var expansion = ""
    @State private var editID: UUID?
    @State private var pendingDeletion: ExpansionEntry?
    @FocusState private var triggerFocused: Bool
    @State private var addButtonCenter: CGPoint?
    @State private var pageFrame: CGRect = .zero
    @State private var formOrigin: UnitPoint?
    /// The shortcut just saved, tinted briefly where it lands in the list.
    @State private var justSaved: String?
    var body: some View {
        ScrollView {
            PageContent {
                VStack(alignment: .leading, spacing: KiviSpace.s24) {
                    HStack {
                        PageTitle(title: "phrases")
                        Spacer()
                        Button { beginNewShortcut() } label: {
                            Label("add phrase", systemImage: "plus")
                        }.buttonStyle(KiviButton(primary: true))
                            .kiviReportCenter(into: $addButtonCenter)
                    }
                    if !model.incognito && !model.saved.literal &&
                        UserDefaults.standard.bool(forKey: TargetAppCorrectionLearningService.localEnabledKey) &&
                        (UserDefaults.standard.object(forKey: UserDefaultsKeys.historyEnabled) as? Bool ?? true) {
                        KiviPhraseSuggestion(service: model.services.historyService, saved: model.saved.shortcuts.map(\.expansion)) { repeated in
                            editID = nil; trigger = ""; expansion = repeated; formOrigin = nil; showForm = true
                        }
                    }
                    if model.saved.literal { Text("Phrases paused in literal mode").foregroundStyle(KiviTheme.muted) }
                    let matches = model.saved.shortcuts.filter { query.isEmpty || $0.trigger.localizedCaseInsensitiveContains(query) || $0.expansion.localizedCaseInsensitiveContains(query) }
                    if model.saved.shortcuts.isEmpty {
                        LibraryExample(before: "my sign-off", after: "Thanks again,\nMira") {
                            beginNewShortcut(); trigger = "my sign-off"; expansion = "Thanks again,\nMira"
                        }
                    } else {
                        LibrarySearch(query: $query)
                        if matches.isEmpty { Text("no matching phrases").foregroundStyle(KiviTheme.muted) }
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { item in
                            KiviHoverRow { hoverState in
                            HStack(spacing: KiviSpace.s16) {
                                Button { beginEditing(item) } label: {
                                    HStack(spacing: KiviSpace.s24) {
                                        Text("“\(item.trigger)”").font(KiviType.titleRegular).frame(minWidth: 180, alignment: .leading)
                                        Image(systemName: "arrow.right").font(.system(size: 14)).foregroundStyle(KiviTheme.muted)
                                            .accessibilityHidden(true)
                                        Text(item.expansion).font(KiviType.body).foregroundStyle(KiviTheme.muted).lineLimit(2)
                                        Spacer(minLength: 0)
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                        .accessibilityElement(children: .ignore)
                                        .accessibilityLabel("when you say \(item.trigger), kivi writes \(item.expansion)")
                                }.buttonStyle(.plain)
                                HStack(spacing: KiviSpace.s4) {
                                    IconButton(icon: "doc.on.doc", label: "copy phrase") { model.copy(item.expansion) }
                                    IconButton(icon: "trash", label: "remove phrase", hoverColor: KiviTheme.danger) { pendingDeletion = item }
                                }.foregroundStyle(KiviTheme.muted)
                            }.frame(minHeight: 60).contentShape(Rectangle()).onHover { hoverState.wrappedValue = $0 }
                                .background {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(KiviTheme.green.opacity(justSaved == item.trigger ? 0.12 : 0))
                                        .padding(.horizontal, -KiviSpace.s8)
                                }
                            }
                            if item.id != matches.last?.id {
                                Rectangle().fill(KiviTheme.line).frame(height: 1)
                            }
                        }
                    }.padding(.top, KiviSpace.s6).kiviReveal(1)
                }
            }
        }
        .kiviReportFrame(into: $pageFrame)
        .onChange(of: showForm) { _, open in
            if !open && (!trigger.isEmpty || !expansion.isEmpty) { phraseDrafts[editID] = (trigger, expansion) }
        }
        .kiviInline(item: $pendingDeletion) { item in deletionDialog(for: item) }
        .overlay {
            if showForm {
                libraryFormOverlay(reduceMotion: reduceFormMotion, origin: formOrigin, onDismiss: { showForm = false }) { shortcutForm }
            }
        }
    }
    private func deletionDialog(for item: ExpansionEntry) -> some View {
        VStack(alignment: .leading, spacing: KiviSpace.s24) {
            HStack(alignment: .top, spacing: KiviSpace.s20) {
                Text("delete “\(item.trigger)”?").font(KiviType.display).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                IconButton(icon: "xmark", label: "cancel deletion") { pendingDeletion = nil }
            }
            Text("kivi will no longer expand this phrase into your saved text.")
                .font(KiviType.body).foregroundStyle(KiviTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: KiviSpace.s12) {
                Spacer()
                Button("cancel") { pendingDeletion = nil }
                    .buttonStyle(KiviButton(.quiet)).keyboardShortcut(.defaultAction)
                Button("delete phrase", role: .destructive) {
                    model.saved.shortcuts.removeAll { $0.id == item.id }
                    model.persistShortcuts()
                    pendingDeletion = nil
                }.buttonStyle(KiviButton(.destructive))
            }.padding(.top, KiviSpace.s4)
        }
        .padding(KiviSpace.s32).frame(width: 480).foregroundStyle(KiviTheme.ink)
        .background(KiviTheme.panel)
        .onExitCommand { pendingDeletion = nil }
    }
    private var duplicateShortcut: ExpansionEntry? {
        let phrase = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.saved.shortcuts.first { $0.id != editID && $0.trigger.caseInsensitiveCompare(phrase) == .orderedSame }
    }
    private var reduceFormMotion: Bool { model.saved.reduceMotion || systemReduceMotion }
    private var canSave: Bool {
        !trigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && duplicateShortcut == nil && shortcutChanged && validPattern
    }
    private var validPattern: Bool {
        !KiviPhrasePattern.usesFields(trigger) || KiviPhrasePattern(trigger, output: expansion) != nil
    }
    private var shortcutChanged: Bool {
        guard let editID else { return true }
        guard let original = model.saved.shortcuts.first(where: { $0.id == editID }) else { return false }
        return trigger.trimmingCharacters(in: .whitespacesAndNewlines) != original.trigger || expansion != original.expansion
    }
    private var shortcutForm: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s16) {
            HStack {
                Text(editID == nil ? "add phrase" : "edit phrase").font(KiviTheme.serif(30))
                Spacer()
                IconButton(icon: "xmark", label: "close") { showForm = false }
            }
            VStack(alignment: .leading, spacing: KiviSpace.s12) {
                Text("when i say").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                TextField("e.g. my sign-off", text: $trigger).textFieldStyle(.plain)
                    .font(KiviType.titleRegular).focused($triggerFocused)
                Rectangle().fill(KiviTheme.muted.opacity(0.6)).frame(height: 1)
            }.kiviReveal(1)
            VStack(alignment: .leading, spacing: KiviSpace.s12) {
                Text("kivi writes").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                KiviTextEditor(text: $expansion, prompt: "the text to insert when you say this phrase")
                    .padding(KiviSpace.s12).frame(height: 100)
                    .background(KiviTheme.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(KiviTheme.line))
            }.kiviReveal(2)
            if trigger.isEmpty && expansion.isEmpty {
                Button("try a phrase with changing details") {
                    trigger = "schedule a call with [name] on [day]"
                    expansion = "Hey [name], are you free for a quick call on [day]?"
                    rehearsal = "Schedule a call with Maya on Friday."
                }.buttonStyle(KiviButton(.quiet, size: .small))
            } else if KiviPhrasePattern.usesFields(trigger) {
                Text(validPattern ? "Say the whole phrase. Each field takes one to four words." : "Start with fixed words. Separate fields with words and include each field in the result.")
                    .font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
            }
            if !trigger.isEmpty && !expansion.isEmpty {
                TextField("type your phrase to test it", text: $rehearsal).textFieldStyle(.plain).font(KiviType.body)
                    .padding(10).background(KiviTheme.background, in: RoundedRectangle(cornerRadius: 8))
                if !rehearsal.isEmpty {
                    let result = model.services.snippetService.previewPhrase(trigger: trigger, replacement: expansion, text: rehearsal)
                    Text(result == rehearsal ? "try typing the words from “when i say”" : result).font(KiviType.body).foregroundStyle(KiviTheme.green).lineLimit(3)
                }
            }
            if let duplicate = duplicateShortcut {
                VStack(alignment: .leading, spacing: KiviSpace.s8) {
                    Text("you already use this phrase.").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                    Button("edit existing · " + duplicate.expansion) {
                        phraseDrafts[editID] = (trigger, expansion)
                        beginEditing(duplicate)
                    }.buttonStyle(KiviButton(.quiet, size: .small)).lineLimit(2)
                }
            }
            HStack(spacing: KiviSpace.s12) {
                Spacer()
                Button("cancel") { showForm = false }.buttonStyle(KiviButton(.quiet)).keyboardShortcut(.cancelAction)
                Button(editID == nil ? "save phrase" : "save changes") { saveShortcut() }
                    .buttonStyle(KiviButton(primary: true)).disabled(!canSave)
                    .keyboardShortcut(.return, modifiers: .command)
            }.kiviReveal(3)
        }
        .padding(KiviSpace.s24).frame(width: 560).foregroundStyle(KiviTheme.ink)
        .background(KiviTheme.panel)
        .onAppear { rehearsal = ""; triggerFocused = true }
        .onExitCommand { showForm = false }
    }
    private func beginNewShortcut() {
        (trigger, expansion) = phraseDrafts[nil] ?? ("", ""); editID = nil
        formOrigin = kiviAnchor(addButtonCenter, in: pageFrame)
        showForm = true
    }
    private func beginEditing(_ item: ExpansionEntry) {
        (trigger, expansion) = phraseDrafts[item.id] ?? (item.trigger, item.expansion); editID = item.id; formOrigin = nil; showForm = true
    }
    private func saveShortcut() {
        guard canSave else { return }
        let value = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        if let editID {
            guard let index = model.saved.shortcuts.firstIndex(where: { $0.id == editID }) else { return }
            model.saved.shortcuts[index].trigger = value
            model.saved.shortcuts[index].expansion = expansion
        } else {
            model.saved.shortcuts.append(ExpansionEntry(trigger: value, expansion: expansion))
        }
        if model.persistShortcuts() { phraseDrafts[editID] = nil; showForm = false; trigger = ""; expansion = ""; query = ""; kiviFlashSaved(value, into: $justSaved); model.notify("shortcut saved") }
    }
}

/// A centred form over a dimmed page. With an `origin` (the opening button, in the overlay's unit space)
/// the card grows out of that button and shrinks back into it; without one it rises in at the centre.
func libraryFormOverlay<Content: View>(reduceMotion: Bool, origin: UnitPoint? = nil, onDismiss: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
    ZStack {
        Color.black.opacity(0.58)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture(perform: onDismiss)
            .accessibilityHidden(true)
            .transition(KiviMotion.scrim(reduce: reduceMotion))

        content()
            .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(KiviTheme.line))
            .shadow(color: .black.opacity(0.35), radius: 28, y: 12)
            .padding(KiviSpace.s24)
            // Full-size, so the anchor is measured against the whole overlay; empty space still reaches the scrim.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(origin.map { KiviMotion.grow(from: $0, reduce: reduceMotion) } ?? KiviMotion.modal(reduce: reduceMotion))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .zIndex(10)
}

struct KiviHoverRow<Content: View>: View {
    @State private var hovering = false
    @ViewBuilder var content: (Binding<Bool>) -> Content
    var body: some View {
        content(hoverBinding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, KiviSpace.s8)
            .background(hovering ? KiviTheme.panel.opacity(0.45) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
            .animation(KiviMotion.hover, value: hovering)
    }
    private var hoverBinding: Binding<Bool> {
        Binding(get: { hovering }, set: { hovering = $0 })
    }
}

/// Tints a just-saved row for a moment once the form has closed, so you see where it landed.
@MainActor func kiviFlashSaved(_ key: String, into saved: Binding<String?>) {
    Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(180))
        withAnimation(KiviMotion.out(0.25)) { saved.wrappedValue = key }
        try? await Task.sleep(for: .seconds(1.4))
        if saved.wrappedValue == key { withAnimation(KiviMotion.out(0.6)) { saved.wrappedValue = nil } }
    }
}


private struct KiviPhraseSuggestion: View {
    @ObservedObject var service: HistoryService
    let saved: [String]
    let use: (String) -> Void
    @State private var revealed = false
    var body: some View {
        let recent = service.recentRecords.filter { $0.engineUsed != "typed" }.map(\.finalText)
        if let match = KiviPhrasePattern.repeated(recent, excluding: saved) {
            VStack(alignment: .leading, spacing: KiviSpace.s8) {
                Button(revealed ? "hide repeated phrase" : "review a phrase you dictated \(match.count) times") {
                    revealed.toggle()
                }.buttonStyle(KiviButton(.quiet, size: .small))
                if revealed {
                    Text(match.text).font(KiviType.body)
                    Button("choose what to say") { use(match.text) }.buttonStyle(KiviButton())
                }
            }.onChange(of: match.text) { _, _ in revealed = false }
        }
    }
}
