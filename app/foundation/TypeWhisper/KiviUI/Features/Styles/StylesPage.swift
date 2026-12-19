import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct StylesPage: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @StateObject private var globalRules = KiviGlobalRulesEditor()
    @State private var creatingGroup = false
    @State private var groupName = ""
    @State private var appSearch = ""
    @State private var dialogHeight: CGFloat = 400
    @State private var editing: WritingStyle?
    @State private var editingApp: String?
    @State private var showAppPicker = false
    @State private var showApps = true
    @State private var groupButtonCenter: CGPoint?
    @State private var groupOrigin: UnitPoint?
    @State private var groupApps: [String] = []
    @State private var pickingGroupApp = false
    @State private var hoveredStyleIcon: String?
    @State private var hoveredStyle: String?
    @State private var hoveredApp: String?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .trailing) {
                Color.clear.kiviReportFrame(into: $stylesFrame).accessibilityHidden(true)
                ScrollView {
                    PageContent {
                        // Manage apps opens like a page of its own: it rises in, styles fade away quickly, and back reverses it.
                        if showApps { appManagementPage.transition(KiviMotion.pageSwap(reduce: reduceMotion)) }
                        else { overview.transition(KiviMotion.pageSwap(reduce: reduceMotion)) }
                    }
                }.disabled(drawerIsOpen || modalIsOpen)
                    .accessibilityHidden(drawerIsOpen || modalIsOpen)
                if drawerIsOpen {
                    Color.black.opacity(0.35).transition(KiviMotion.scrim(reduce: reduceMotion)).onTapGesture { closeDrawer() }.accessibilityHidden(true)
                    if let editing {
                        ZStack {
                        StyleDetail(style: editing, appName: editingApp, styles: model.saved.styles, onClose: closeDrawer, onSave: { updated in
                            model.saveStyle(updated, app: editingApp)
                            self.editing = updated
                        }, onOpenApp: openApp, onDelete: {
                            model.deleteStyleGroup(editing.id); closeDrawer()
                        }, onReset: {
                            if let app = editingApp { model.resetAppStyle(app) }; closeDrawer()
                        }, overrideApps: Set(model.saved.appOverrides.keys), hasOverride: editingApp.map { model.saved.appOverrides[$0] != nil } ?? false)
                        .id(editingApp ?? editing.id)
                        }
                        .frame(width: min(700, geometry.size.width))
                        .background { Rectangle().fill(KiviTheme.background).shadow(color: .black.opacity(0.2), radius: 24, x: -6) }
                        // A solid panel slides from (and back to) the edge it lives on; fading it
                        // too would make it read as a ghost. Switching apps inside it swaps in place.
                        .transition(KiviMotion.trailingDrawer(reduce: reduceMotion))
                    }
                }
                if creatingGroup {
                    libraryFormOverlay(reduceMotion: reduceMotion, origin: groupOrigin, onDismiss: { creatingGroup = false }) {
                        VStack(alignment: .leading, spacing: KiviSpace.s24) {
                            Text("new group").font(KiviType.headline)
                            TextField("group name", text: $groupName).textFieldStyle(.plain).font(KiviType.titleRegular)
                                .padding(.vertical, KiviSpace.s12).overlay(alignment: .bottom) { Rectangle().fill(KiviTheme.line).frame(height: 1) }
                                .accessibilityLabel("group name")
                            if !groupApps.isEmpty { Text("Move to this group · " + groupApps.joined(separator: ", ")).font(KiviType.body) }
                            Button("add app") { pickingGroupApp = true }.buttonStyle(KiviButton())
                                .popover(isPresented: $pickingGroupApp) {
                                    AppAssignmentPopover(assignedApps: groupApps, onClose: { pickingGroupApp = false }) { app in
                                        groupApps.append(app); pickingGroupApp = false
                                    }
                                }
                            if !groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !validGroupName {
                                Text("Choose a different group name.").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                            }
                            HStack {
                                Spacer()
                                Button("cancel") { creatingGroup = false }.buttonStyle(KiviButton(.quiet)).keyboardShortcut(.cancelAction)
                                Button("create group") {
                                    let group = WritingStyle(id: UUID().uuidString, name: groupName.trimmingCharacters(in: .whitespacesAndNewlines), subtitle: "", mode: "balanced", rules: "", apps: groupApps.joined(separator: ", "))
                                    model.saveStyle(group, app: nil); creatingGroup = false; editingApp = nil; editing = group
                                }.buttonStyle(KiviButton(primary: true)).disabled(!validGroupName)
                            }
                        }.padding(KiviSpace.s32).frame(width: 480).foregroundStyle(KiviTheme.ink).background(KiviTheme.panel)
                    }
                }

            }
        }
        .onAppear {
            model.refreshWritingPreferences()
            if let app = model.styleAppToOpen {
                model.styleAppToOpen = nil
                openApp(app)
            }
        }
    }
    private var validGroupName: Bool {
        let name = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 60 && !model.saved.styles.contains { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }
    private var modalIsOpen: Bool { creatingGroup }
    private var overview: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: KiviSpace.s12) {
                Button { setShowApps(true) } label: { Label("styles", systemImage: "chevron.left") }.buttonStyle(KiviButton(.quiet))
                PageTitle(title: "groups & rules")
                Spacer()
                Button {
                    groupName = ""; groupApps = []
                    groupOrigin = kiviAnchor(groupButtonCenter, in: stylesFrame)
                    creatingGroup = true
                } label: { Label("new group", systemImage: "plus") }.buttonStyle(KiviButton())
                    .kiviReportCenter(into: $groupButtonCenter)
            }
            VStack(spacing: 0) {
                ForEach(model.saved.styles) { style in
                    styleRow(style)
                    if style.id != model.saved.styles.last?.id { Divider().overlay(KiviTheme.line) }
                }
            }.padding(.top, KiviSpace.s24).kiviReveal(1)
            KiviGlobalRulesView(editor: globalRules).padding(.top, KiviSpace.s40).kiviReveal(2)
        }
    }
    private var filteredApps: [String] { assignedApps.filter { appSearch.isEmpty || $0.localizedCaseInsensitiveContains(appSearch) } }
    private var appManagementPage: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s24) {
            HStack {
                PageTitle(title: "styles")
                Spacer()
                Button("groups & rules") { setShowApps(false) }.buttonStyle(KiviButton())
                Button { showAppPicker = true } label: { Label("add app", systemImage: "plus") }
                    .buttonStyle(KiviButton(primary: true))
                    .popover(isPresented: $showAppPicker, arrowEdge: .trailing) {
                        AppAssignmentPopover(assignedApps: assignedApps, onClose: { showAppPicker = false }) { app in
                            showAppPicker = false; openApp(app)
                        }
                    }
            }
            Text("Choose how your drafts sound in each app. Dictation keeps your wording.").font(KiviType.body).foregroundStyle(KiviTheme.muted).kiviReveal(1)
            if assignedApps.count > 5 || !appSearch.isEmpty {
                TextField("search apps", text: $appSearch).textFieldStyle(.plain).font(KiviType.callout)
                    .padding(KiviSpace.s12).background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(KiviTheme.line)).accessibilityLabel("search app preferences")
                    .kiviReveal(2)
            }
            if filteredApps.isEmpty {
                Text(appSearch.isEmpty ? "No app preferences yet. Add an app to get started." : "No apps found.")
                    .font(KiviType.body).foregroundStyle(KiviTheme.muted).padding(.vertical, KiviSpace.s24)
            } else {
                VStack(spacing: 0) {
                    ForEach(filteredApps, id: \.self) { app in
                        Button { openApp(app) } label: {
                            HStack(spacing: KiviSpace.s12) {
                                AppGlyph(name: app, size: 28)
                                Text(app).font(KiviType.callout)
                                Spacer()
                                let group = model.saved.styles.first { $0.id != "other" && $0.appNames.contains(app) } ?? model.saved.styles.first { $0.id == "other" }
                                let custom = model.saved.appOverrides[app]
                                Text(custom?.usesGroupTone == true ? group?.mode ?? styleForApp(app).mode : styleForApp(app).mode)
                                    .font(KiviType.bodyStrong)
                                Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(KiviTheme.muted)
                            }.padding(.horizontal, KiviSpace.s16).padding(.vertical, KiviSpace.s16).contentShape(Rectangle())
                                .background(hoveredApp == app ? KiviTheme.ink.opacity(0.04) : .clear)
                        }.buttonStyle(.plain).onHover { hoveredApp = $0 ? app : nil }
                        if app != filteredApps.last { Rectangle().fill(KiviTheme.line).frame(height: 1).padding(.leading, 56) }
                    }
                }.background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 10))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(KiviTheme.line))
                    .kiviReveal(3)
            }
        }.foregroundStyle(KiviTheme.ink)

    }
    private var assignedApps: [String] { Array(Set(model.saved.styles.flatMap { $0.apps.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) } } + Array(model.saved.appOverrides.keys))).filter { !$0.isEmpty }.sorted {
        let a = model.saved.appOverrides[$0] != nil, b = model.saved.appOverrides[$1] != nil
        return a == b ? $0 < $1 : a
    } }
    private var drawerIsOpen: Bool { editing != nil }
    private var reduceMotion: Bool { model.saved.reduceMotion || systemReduceMotion }
    /// The styles page in window coordinates, for forms that grow out of their button.
    @State private var stylesFrame: CGRect = .zero
    private func setShowApps(_ open: Bool) {
        withAnimation(reduceMotion ? KiviMotion.reducedFade : KiviMotion.out(open ? 0.28 : 0.2)) { showApps = open }
    }
    private func closeDrawer() {
        editing = nil; editingApp = nil
    }
    private func openApp(_ app: String) {
        do { editingApp = app
            var draft = styleForApp(app)
            if let group = model.saved.styles.first(where: { $0.id != "other" && $0.appNames.contains(app) }) ?? model.saved.styles.first(where: { $0.id == "other" }) {
                draft.id = group.id; draft.name = group.name
            }
            if model.saved.appOverrides[app] == nil { draft.rules = ""; draft.usesGroupTone = true }
            if draft.usesGroupTone == true { draft.mode = model.saved.styles.first { $0.id == draft.id }?.mode ?? draft.mode }
            editing = draft }
    }
    private func styleForApp(_ app: String) -> WritingStyle {
        model.saved.appOverrides[app] ?? model.saved.styles.first(where: { $0.id != "other" && $0.appNames.contains(app) }) ?? model.saved.styles.first(where: { $0.id == "other" }) ?? WritingStyle.defaults[4]
    }
    private func styleRow(_ style: WritingStyle) -> some View {
        Button { hoveredStyleIcon = nil; editingApp = nil; editing = style } label: {
            HStack(spacing: KiviSpace.s16) {
                VStack(alignment: .leading, spacing: KiviSpace.s8) {
                    Text(style.name).font(KiviType.title)
                    if style.id == "other" {
                        Text("everywhere else").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                    } else if style.appNames.isEmpty {
                        Text("no apps yet").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                    } else {
                        HStack(spacing: KiviSpace.s8) {
                            ForEach(style.apps.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }, id: \.self) { app in
                                AppGlyph(name: app, size: 23)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                                    .onHover { hoveredStyleIcon = $0 ? app : nil }
                                    .overlay(alignment: .topLeading) {
                                        if hoveredStyleIcon == app {
                                            Text(app).font(KiviType.caption).foregroundStyle(KiviTheme.ink)
                                                .padding(.horizontal, KiviSpace.s8).padding(.vertical, KiviSpace.s6)
                                                .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 6))
                                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(KiviTheme.line))
                                                .fixedSize().offset(y: 28).allowsHitTesting(false)
                                        }
                                    }
                                    .zIndex(hoveredStyleIcon == app ? 1 : 0)
                            }
                        }.accessibilityHidden(true)
                    }
                }
                Spacer(minLength: 12)
                Text(KiviStyleRouter.load().enabled.contains(style.id) ? style.mode : "default")
                    .font(KiviType.body).foregroundStyle(KiviTheme.muted)
                Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(KiviTheme.muted)
            }.padding(.horizontal, KiviSpace.s12).padding(.vertical, KiviSpace.s24).frame(minHeight: 84).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("\(style.name), \(style.id == "other" ? "everywhere else" : style.apps)")
            .accessibilityValue(KiviStyleRouter.load().enabled.contains(style.id) ? style.mode : "default")
            .onHover { hoveredStyle = $0 ? style.id : (hoveredStyle == style.id ? nil : hoveredStyle) }
            .animation(KiviMotion.hover, value: hoveredStyle == style.id)
            .background(hoveredStyle == style.id ? KiviTheme.panel : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct RecordingLanguageCard: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.kiviDismiss) private var dismiss
    @FocusState private var languageDialogFocused: Bool
    @ObservedObject private var settings = SettingsViewModel.shared
    @State private var autoDetect = SettingsViewModel.shared.languageSelection == .auto
    @State private var secondLanguage = "none"
    @State private var showLanguagePicker = false
    @State private var showSecondLanguagePicker = false
    private func dismissModal() {
        if !showLanguagePicker && !showSecondLanguagePicker { dismiss() }
    }
    var body: some View {
        languageCard.background(KiviTheme.panel).onAppear {
            secondLanguage = settings.languageSelection.selectedCodes.dropFirst().first.flatMap { code in settings.availableLanguages.first { $0.code == code }?.name } ?? "none"
        }
    }
    private var languageCard: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s24) {
            HStack {
                Text("language").font(KiviType.title)
                Spacer()
                IconButton(icon: "xmark", label: "close language", action: dismissModal)
            }
            VStack(alignment: .leading, spacing: KiviSpace.s12) {
                Text("spoken language").font(KiviType.bodyStrong)
                Text("Detect it automatically, or choose a language.").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                HStack(spacing: KiviSpace.s12) {
                KiviChoiceGroup {
                    Button { settings.languageSelection = .auto; autoDetect = true } label: {
                        HStack(spacing: KiviSpace.s8) { if autoDetect { Image(systemName: "checkmark").font(.system(size: 11, weight: .medium)) }; Text("auto-detect") }
                    }.buttonStyle(KiviChoiceStyle(selected: autoDetect))
                        .accessibilityAddTraits(autoDetect ? .isSelected : [])
                }
                Button { showLanguagePicker = true } label: {
                    menuLabel(settings.selectedLanguage.flatMap { code in settings.availableLanguages.first { $0.code == code }?.name } ?? "choose language", width: 180)
                }.buttonStyle(.plain).accessibilityLabel("choose language")
                    .accessibilityValue(settings.selectedLanguage.flatMap { code in settings.availableLanguages.first { $0.code == code }?.name } ?? "auto-detect")
                    .popover(isPresented: $showLanguagePicker) {
                        StyleLanguagePopover(title: "language", choices: settings.availableLanguages.map { .init(id: $0.code, name: $0.name) }, selected: settings.selectedLanguage, onClose: { showLanguagePicker = false }) { code in
                            settings.languageSelection = .exact(code); autoDetect = false; model.saved.locale = code; model.persist()
                            showLanguagePicker = false
                        }
                    }

                }
            }
            Rectangle().fill(KiviTheme.line).frame(height: 1)
            VStack(alignment: .leading, spacing: KiviSpace.s12) {
                Text("second language").font(KiviType.bodyStrong)
                Text("Speak either language, or mix both.").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                Button { showSecondLanguagePicker = true } label: { menuLabel(secondLanguage, width: 145) }
                    .buttonStyle(.plain).accessibilityLabel("second language").accessibilityValue(secondLanguage)
                    .popover(isPresented: $showSecondLanguagePicker) {
                        StyleLanguagePopover(title: "second language", choices: [.init(id: "none", name: "none")] + settings.availableLanguages.map { .init(id: $0.code, name: $0.name) }, selected: secondLanguage == "none" ? "none" : settings.availableLanguages.first { $0.name == secondLanguage }?.code, onClose: { showSecondLanguagePicker = false }) { code in
                            if code == "none" {
                                secondLanguage = "none"
                                if let first = settings.languageSelection.selectedCodes.first { settings.languageSelection = .exact(first) } else { settings.languageSelection = .auto }
                            } else {
                                secondLanguage = settings.availableLanguages.first { $0.code == code }?.name ?? code
                                settings.languageSelection = .hints(Array(Set(settings.languageSelection.selectedCodes.prefix(1) + [code])).sorted())
                            }
                            showSecondLanguagePicker = false
                        }
                    }

            }
            HStack { Spacer(); Button("done", action: dismissModal).buttonStyle(KiviButton(primary: true)) }
        }.padding(KiviSpace.s32).foregroundStyle(KiviTheme.ink)
            .focusable().focusEffectDisabled().focused($languageDialogFocused)
            .onAppear { languageDialogFocused = true }
            .onChange(of: showLanguagePicker) { _, open in if !open { languageDialogFocused = true } }
            .onChange(of: showSecondLanguagePicker) { _, open in if !open { languageDialogFocused = true } }
            .background(KiviEscapeCapture(enabled: !showLanguagePicker && !showSecondLanguagePicker, onEscape: dismissModal))
    }
    private func menuLabel(_ title: String, width: CGFloat) -> some View {
        HStack { Text(title).font(KiviType.body); Spacer(); Image(systemName: "chevron.down").font(.system(size: 10)) }
            .padding(.horizontal, KiviSpace.s12).frame(width: width + 24, height: 32)
            .background(KiviTheme.wash.opacity(KiviTint.rest), in: RoundedRectangle(cornerRadius: KiviRadius.control, style: .continuous))
    }

}

private struct StyleLanguageChoice: Identifiable {
    let id: String
    let name: String
}

private struct StyleLanguagePopover: View {
    let title: String
    let choices: [StyleLanguageChoice]
    let selected: String?
    let onClose: () -> Void
    let onSelect: (String) -> Void
    @State private var search = ""
    private var filteredChoices: [StyleLanguageChoice] {
        choices.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s16) {
            HStack {
                Text(title).font(KiviType.title)
                Spacer()
                IconButton(icon: "xmark", label: "close languages", action: onClose)
            }
            TextField("search languages", text: $search).textFieldStyle(.plain).font(KiviType.body)
                .padding(KiviSpace.s12).background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(KiviTheme.line))
                .accessibilityLabel("search languages")
            ScrollView {
                VStack(alignment: .leading, spacing: KiviSpace.s6) {
                    if filteredChoices.isEmpty {
                        Text("No languages found").font(KiviType.body).foregroundStyle(KiviTheme.muted).padding(.vertical, KiviSpace.s12)
                    }
                    ForEach(filteredChoices) { choice in
                        Button { onSelect(choice.id) } label: {
                            HStack {
                                Text(choice.name)
                                Spacer()
                                if choice.id == selected { Image(systemName: "checkmark").foregroundStyle(KiviTheme.green) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(KiviButton(.row)).accessibilityAddTraits(choice.id == selected ? .isSelected : [])
                    }
                }
            }
        }.padding(KiviSpace.s20).frame(width: 320, height: 390).foregroundStyle(KiviTheme.ink).background(KiviBackground())
            .onExitCommand(perform: onClose)
    }
}

private struct StyleMode: Identifiable {
    var name: String
    var description: String
    var example: String
    var id: String { name }
}

private struct StyleDetail: View {
    @State var style: WritingStyle
    var appName: String?
    let styles: [WritingStyle]
    let onClose: () -> Void
    let onSave: (WritingStyle) -> Void
    let onOpenApp: (String) -> Void
    let onDelete: () -> Void
    let onReset: () -> Void
    let overrideApps: Set<String>
    let hasOverride: Bool
    @State private var showAppPicker = false
    @State private var savedStyle: WritingStyle?
    private var hasChanges: Bool { savedStyle.map { style != $0 } ?? false }
    @State private var confirmDelete = false
    @State private var showStyleChoices = false
    @State private var showRules = false
    @EnvironmentObject private var model: AppModel
    @State private var typed = false
    @State private var sample = ""
    @State private var result: String?
    @State private var failed = false
    @State private var task: Task<Void, Never>?
    private func invalidate() {
        task?.cancel(); task = nil; result = nil; failed = false
    }
    private func preview() {
        invalidate()
        var config = KiviStyleRouter.load()
        var draft = style
        draft.mode = selectedMode
        let destination = appName ?? "Kivi group preview " + UUID().uuidString
        if let appName { config.applyDraft(draft, app: appName) }
        else {
            config.applyDraft(draft, app: nil)
            config.assign(destination, to: draft.id)
        }
        let text = sample
        let terms = model.services.dictionaryService.vocabularyForPrompt(limit: .max)
        task = Task { @MainActor in
            do {
                let output = try await KiviStyleRouter.preview(text, app: destination, configuration: config, rules: KiviGlobalRules.active(), protectedTerms: terms)
                guard !Task.isCancelled else { return }
                result = output
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
            task = nil
        }
    }
    private var sampleSource: String {
        switch category {
        case "developer": "update retry handler only retry 429s keep session active run websocket tests before pushing"
        case "personal": "hey not gonna lie I don’t know if I can make dinner at eight but I’ll call when I’m free"
        case "work": "hey FYI idk if the launch review can stay at 3 tomorrow please check the final numbers by noon and let me know"
        case "email": "hi Maya launch review moved to 3 PM tomorrow please send final numbers by noon thanks Pranav"
        default: "launch review tomorrow at 3 PM deck will be ready before noon"
        }
    }
    private var previewPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(typed ? "local preview" : "tone sample").font(KiviType.bodyStrong)
                Spacer()
                if !typed {
                    Button("try my words") { typed = true }.buttonStyle(KiviButton(size: .small))
                } else {
                    Button("sample") { invalidate(); typed = false }.buttonStyle(KiviButton(.quiet, size: .small))
                    Button(task != nil ? "working…" : failed ? "retry" : "preview", action: preview)
                        .buttonStyle(KiviButton(size: .small))
                        .disabled(task != nil || sample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            HStack(alignment: .top, spacing: 14) {
                if !typed {
                    Text(sampleSource).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(KiviTheme.muted)
                    Image(systemName: "arrow.right").foregroundStyle(KiviTheme.green)
                    Text(modes.first(where: { $0.name == selectedMode })?.example ?? "").frame(maxWidth: .infinity, alignment: .leading)
                } else {
                TextField("type a sentence", text: $sample, axis: .vertical).textFieldStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(KiviTheme.muted)
                if let result {
                    Image(systemName: "arrow.right").foregroundStyle(KiviTheme.green)
                    Text(result == sample ? "unchanged" : result).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                }
            }.font(KiviType.callout).fixedSize(horizontal: false, vertical: true)
            if failed { Text("Couldn’t preview locally. You can still save this draft.").font(KiviType.footnote) }
            Text("Live dictation skips style rewrites.").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
        }.padding(20).background(KiviTheme.background, in: RoundedRectangle(cornerRadius: 12)).padding(.top, 20)
            .onAppear { sample = sampleSource }
            .onChange(of: sample) { invalidate() }.onChange(of: style) { invalidate() }.onDisappear { invalidate() }
    }

    private let drawerColor = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.125, alpha: 1) : NSColor(white: 0.96, alpha: 1) })
    private var category: String { style.id }
    private var modes: [StyleMode] {
        switch category {
        case "developer": return [
            .init(name: "clear", description: "the full instruction, plainly.", example: "First, update the retry handler so it only retries 429s. Then keep the session active and run the websocket tests before pushing."),
            .init(name: "concise", description: "compact wording, all the details.", example: "Update retry handler: retry only 429s, keep session active, run websocket tests before pushing."),
            .init(name: "structured", description: "goal, changes, validation.", example: "Update the retry handler\n• Retry only 429s\n• Keep the session active\n• Run websocket tests before pushing")]
        case "work": return [
            .init(name: "clear", description: "clean sentences, shorthand kept.", example: "Hey, FYI, I do not know if the launch review can stay at 3 tomorrow. Please check the final numbers by noon and let me know."),
            .init(name: "casual", description: "lowercase workplace shorthand.", example: "hey FYI idk if the launch review can stay at 3 tomorrow, please check the final numbers by noon and let me know"),
            .init(name: "formal", description: "everything spelled out, properly.", example: "Hey, for your information, I do not know if the launch review can stay at 3 tomorrow. Please check the final numbers by noon and let me know.")]
        case "personal": return [
            .init(name: "natural", description: "light cleanup, your voice kept.", example: "hey I’m not gonna lie, idk if I can make dinner at 8 but I will call you when I am free"),
            .init(name: "very casual", description: "lowercase, shorthand, zero fuss.", example: "hey ngl idk if i can make dinner at 8 but i will call you when i am free"),
            .init(name: "polished", description: "full punctuation and grammar.", example: "Hey, I am not going to lie, I do not know if I can make dinner at 8, but I will call you when I am free.")]
        case "email": return [
            .init(name: "professional", description: "conventional and to the point.", example: "Hi Maya,\n\nThe launch review moved to 3 tomorrow. Please send the final numbers by noon.\n\nBest,\nPranav"),
            .init(name: "friendly", description: "the same note, with warmth.", example: "Hi Maya,\n\nThe launch review moved to 3 tomorrow. Please send the final numbers by noon.\n\nThanks,\nPranav"),
            .init(name: "formal", description: "highest formality, full forms.", example: "Dear Maya,\n\nThe launch review has been moved to 3 PM tomorrow. Please send the final numbers by noon.\n\nKind regards,\nPranav")]
        default: return [
            .init(name: "balanced", description: "cleaned, but still yours.", example: "The launch review is tomorrow at 3 PM, and the deck will be ready before noon."),
            .init(name: "minimal", description: "compressed to fragments.", example: "launch review tomorrow 3 PM. deck ready before noon"),
            .init(name: "polished", description: "composed, complete sentences.", example: "The launch review will take place tomorrow at 3 PM. The presentation will be ready before noon.")]
        }
    }
    private var selectedMode: String {
        if modes.contains(where: { $0.name == style.mode }) { return style.mode }
        return ["personal": "very casual", "email": "professional", "other": "minimal"][category] ?? modes[0].name
    }
    private var rulesHint: String {
        let hints: String
        switch category {
        case "developer": hints = "• keep code words like useState, npm and git exactly as i say them\n• write prompts for ai tools in clear english, even when i speak hinglish"
        case "work": hints = "• keep messages short. skip greetings and sign-offs\n• put action items as bullet points"
        case "personal": hints = "• keep my hinglish as it is. don't turn it into english\n• no full stop at the end of a message"
        case "email": hints = "• end every email with \"thanks,\" and my name\n• keep paragraphs short, two or three sentences each"
        default: hints = "• use indian spelling, like colour and organise\n• write numbers as digits"
        }
        return "tell kivi how to write here, for example:\n" + hints
    }
    private var apps: [String] { style.apps.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: KiviSpace.s16) {
                Group {
                    if let appName { AppGlyph(name: appName, size: 46) }
                    else { Image(systemName: categoryIcon).font(.system(size: 23, weight: .light)).frame(width: 46, height: 46).background(KiviTheme.panel.opacity(0.9), in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(KiviTheme.line)) }
                }
                VStack(alignment: .leading, spacing: KiviSpace.s6) {
                    Text(appName ?? style.name).font(KiviType.headline)
                    if appName == nil { Text(headerDescription).font(KiviType.body).foregroundStyle(KiviTheme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer()
                IconButton(icon: "xmark", label: "close style", action: onClose)
            }.padding(KiviSpace.s24).frame(maxWidth: .infinity, alignment: .leading)
            Divider().overlay(KiviTheme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if appName != nil {
                        VStack(alignment: .leading, spacing: KiviSpace.s8) {
                            Button { showStyleChoices.toggle() } label: {
                                HStack {
                                    Text("group · \(styles.first { $0.id == style.id }?.name ?? style.name)")
                                    Spacer()
                                    Image(systemName: showStyleChoices ? "chevron.up" : "chevron.down").font(.system(size: 11))
                                }.frame(maxWidth: .infinity).frame(height: 22)
                            }.buttonStyle(KiviButton())
                                .accessibilityLabel("writing category")
                                .accessibilityValue("\(style.name), \(showStyleChoices ? "expanded" : "collapsed")")
                            if showStyleChoices {
                                VStack(alignment: .leading, spacing: KiviSpace.s6) {
                                    Text("choose a group · saved with this style").font(KiviType.footnoteStrong).foregroundStyle(KiviTheme.muted).padding(KiviSpace.s6)
                                    ForEach(styles) { candidate in
                                        Button { let rules = style.rules; let inherit = style.usesGroupTone; style = candidate; style.rules = rules; style.usesGroupTone = inherit; showStyleChoices = false } label: {
                                            HStack {
                                                VStack(alignment: .leading, spacing: KiviSpace.s4) {
                                                    Text(candidate.name).font(KiviType.bodyStrong)
                                                    Text(candidate.subtitle).font(KiviType.caption).foregroundStyle(KiviTheme.muted)
                                                }
                                                Spacer()
                                                if candidate.id == style.id { Image(systemName: "checkmark").foregroundStyle(KiviTheme.green) }
                                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, KiviSpace.s6)
                                        }.buttonStyle(KiviButton(.row))
                                            .accessibilityAddTraits(candidate.id == style.id ? .isSelected : [])
                                    }
                                }.padding(KiviSpace.s12).background(KiviTheme.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(KiviTheme.line))
                            }
                        }.padding(.bottom, KiviSpace.s24)
                    }
                    if appName == nil {
                        Text("group name").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                        TextField("group name", text: $style.name).textFieldStyle(.plain).font(KiviType.titleRegular)
                            .padding(KiviSpace.s12).background(KiviTheme.background, in: RoundedRectangle(cornerRadius: 7))
                            .accessibilityLabel("group name").padding(.bottom, KiviSpace.s20)
                    } else {
                        Text(hasOverride ? "custom rules · group rules still apply unless they conflict" : "inherits group rules · add instructions just for this app below")
                            .font(KiviType.footnote).foregroundStyle(KiviTheme.muted).padding(.bottom, KiviSpace.s16)
                        if hasOverride {
                            Button("reset to group rules", action: onReset).buttonStyle(KiviButton(.quiet, size: .small)).padding(.bottom, KiviSpace.s20)
                        }
                    }
                    Text("how should it sound?").font(KiviType.title).padding(.bottom, KiviSpace.s16)
                    if appName != nil {
                        Button {
                            style.usesGroupTone = true
                            style.mode = styles.first { $0.id == style.id }?.mode ?? style.mode
                        } label: {
                            Label("use group tone", systemImage: style.usesGroupTone == true ? "checkmark.circle.fill" : "circle")
                        }.buttonStyle(KiviButton(.row)).accessibilityAddTraits(style.usesGroupTone == true ? .isSelected : []).padding(.bottom, KiviSpace.s12)
                    }
                    KiviChoiceGroup {
                        ForEach(modes) { mode in
                            Button { style.mode = mode.name; if appName != nil { style.usesGroupTone = false } } label: {
                                Text(mode.name).frame(maxWidth: .infinity)
                            }.buttonStyle(KiviChoiceStyle(selected: selectedMode == mode.name))
                                .accessibilityAddTraits(selectedMode == mode.name ? .isSelected : [])
                        }
                    }
                    Text(modes.first(where: { $0.name == selectedMode })?.description ?? "")
                        .font(KiviType.body).foregroundStyle(KiviTheme.muted).padding(.top, KiviSpace.s12)
                    previewPanel
                    Button { showRules.toggle() } label: {
                        HStack { Text("custom instructions"); Spacer(); Image(systemName: showRules ? "chevron.up" : "chevron.down") }
                    }.buttonStyle(KiviButton()).padding(.top, KiviSpace.s24)
                        .accessibilityValue(showRules ? "expanded" : "collapsed")
                    if showRules {
                    if appName != nil, let inherited = styles.first(where: { $0.id == style.id }), !inherited.rules.isEmpty {
                        Text(inherited.name + " · " + inherited.rules).font(KiviType.footnote).foregroundStyle(KiviTheme.muted).padding(.top, 12)
                    }
                    ZStack(alignment: .topLeading) {
                        if style.rules.isEmpty { Text(rulesHint).font(KiviType.body).foregroundStyle(KiviTheme.muted.opacity(0.7)).lineSpacing(6).padding(KiviSpace.s12).allowsHitTesting(false) }
                        TextEditor(text: $style.rules).accessibilityLabel("custom instructions").font(KiviType.body).scrollContentBackground(.hidden).padding(KiviSpace.s8).background(.clear)
                    }.frame(height: 118).background(KiviTheme.background.opacity(0.45), in: RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).stroke(KiviTheme.line)).padding(.top, KiviSpace.s16)
                    }
                    if appName == nil {
                        let exceptions = apps.filter { overrideApps.contains($0) }
                        if !exceptions.isEmpty { Text("App overrides · " + exceptions.joined(separator: ", ")).font(KiviType.footnote).foregroundStyle(KiviTheme.muted).padding(.top, 12) }
                    }
                    HStack { Spacer(); Button(appName.map { "save for " + $0 } ?? (style.id == "other" || apps.isEmpty ? "save group" : "save for \(apps.count) \(apps.count == 1 ? "app" : "apps")")) { style.mode = selectedMode; style.name = style.name.trimmingCharacters(in: .whitespacesAndNewlines); onSave(style); savedStyle = style }.buttonStyle(KiviButton(primary: true)).disabled(!hasChanges || invalidName) }.padding(.top, KiviSpace.s12)
                    if invalidName { Text("Use a unique group name, up to 60 characters.").font(KiviType.footnote).foregroundStyle(KiviTheme.muted).padding(.top, KiviSpace.s8) }
                    if appName == nil {
                        drawerSection("apps").padding(.top, KiviSpace.s32).padding(.bottom, KiviSpace.s12)
                        VStack(spacing: 0) {
                            ForEach(apps, id: \.self) { app in
                                Button { onOpenApp(app) } label: {
                                    HStack(spacing: KiviSpace.s12) { AppGlyph(name: app, size: 18); Text(app).font(KiviType.callout); Text(overrideApps.contains(app) ? "custom rules" : "app rules").font(KiviType.caption).foregroundStyle(KiviTheme.muted); Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(KiviTheme.muted); Spacer() }.padding(.horizontal, KiviSpace.s16).frame(height: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Rectangle().fill(KiviTheme.line).frame(height: 1)
                            }
                            Button { showAppPicker = true } label: {
                                Label("add app", systemImage: "plus").font(KiviType.callout).foregroundStyle(KiviTheme.green).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, KiviSpace.s16).frame(height: 44)
                            }.buttonStyle(.plain).popover(isPresented: $showAppPicker, arrowEdge: .trailing) {
                                AppAssignmentPopover(assignedApps: apps, onClose: { showAppPicker = false }) { app in
                                    style.apps = (apps + [app]).joined(separator: ", "); showAppPicker = false
                                }
                            }
                        }.background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(KiviTheme.line))
                        if style.id != "other" {
                            if confirmDelete {
                                VStack(alignment: .leading, spacing: KiviSpace.s12) {
                                    Text("Delete this group? Its apps will move to other apps. App-specific rules will be kept.").font(KiviType.body)
                                    HStack {
                                        Button("cancel") { confirmDelete = false }.buttonStyle(KiviButton(.quiet))
                                        Button("delete group", action: onDelete).buttonStyle(KiviButton(.destructive))
                                    }
                                }.padding(.top, KiviSpace.s24)
                            } else {
                                Button("delete group") { confirmDelete = true }.buttonStyle(KiviButton(.quiet, size: .small)).padding(.top, KiviSpace.s24)
                            }
                        }
                    }

                }.padding(KiviSpace.s24)
            }
        }
        .background {
            // A window command works even before a text field becomes first responder.
            Button("cancel style editor") {
                if showStyleChoices { showStyleChoices = false } else { onClose() }
            }.keyboardShortcut(.cancelAction).frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
        }
        .onAppear { if savedStyle == nil { savedStyle = style }; if !style.rules.isEmpty { showRules = true } }.foregroundStyle(KiviTheme.ink).background(drawerColor).overlay(alignment: .leading) { Rectangle().fill(KiviTheme.line).frame(width: 1) }
    }
    private var invalidName: Bool {
        guard appName == nil else { return false }
        let name = style.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name.count > 60 || styles.contains { $0.id != style.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }
    private var headerDescription: String {
        if category == "other" { return "this style is used for every app that isn't in another style." }
        if apps.isEmpty { return "add apps below, then save to use this group’s writing style and rules." }
        if apps.count == 1 { return "this style is used by 1 app. editing the style or its rules changes it for that app." }
        return "this style is shared by \(apps.count) apps. editing the style or its rules changes it for all of them."
    }
    private var categoryIcon: String { "person.2" }
    private func drawerSection(_ title: String) -> some View {
        HStack(spacing: KiviSpace.s12) { Text(title).font(KiviType.bodyStrong); Rectangle().fill(KiviTheme.line).frame(height: 1) }
    }
}

private struct AppAssignmentPopover: View {
    let assignedApps: [String]
    let onClose: () -> Void
    let onSelect: (String) -> Void
    @State private var search = ""
    private var apps: [String] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: KiviSpace.s8) {
                Image(systemName: "app.dashed").font(.system(size: 17))
                Text("add an app").font(KiviType.calloutStrong)
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(KiviTheme.muted) }.buttonStyle(.plain).accessibilityLabel("close apps")
            }.padding(.horizontal, KiviSpace.s20).padding(.top, KiviSpace.s20).padding(.bottom, KiviSpace.s16)
            HStack(spacing: KiviSpace.s8) { Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(KiviTheme.muted); TextField("search running apps", text: $search).textFieldStyle(.plain).font(KiviType.body) }.padding(.horizontal, KiviSpace.s12).frame(height: 34).background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).stroke(KiviTheme.line)).padding(.horizontal, KiviSpace.s16).padding(.bottom, KiviSpace.s12)
            ScrollView {
                VStack(spacing: 0) {
                    if apps.filter({ search.isEmpty || $0.localizedCaseInsensitiveContains(search) }).isEmpty {
                        Text("No running apps found. Browse applications below.").font(KiviType.body).foregroundStyle(KiviTheme.muted).padding(KiviSpace.s20)
                    }
                    ForEach(apps.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { app in
                        let assigned = assignedApps.contains(app)
                        Button { onSelect(app) } label: {
                            HStack(spacing: KiviSpace.s12) { AppGlyph(name: app, size: 22); Text(app).font(KiviType.callout); Spacer(); Image(systemName: assigned ? "checkmark.circle.fill" : "plus.circle").font(.system(size: 17)).foregroundStyle(assigned ? KiviTheme.green : KiviTheme.muted) }.frame(height: 42).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(assigned).padding(.horizontal, KiviSpace.s20)
                    }
                }
            }
            Divider().overlay(KiviTheme.line)
            Button(action: browseApplications) { Label("browse applications…", systemImage: "folder").font(KiviType.body).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, KiviSpace.s20).frame(height: 49) }.buttonStyle(.plain)
        }.frame(width: 380, height: 460).foregroundStyle(KiviTheme.ink).background(KiviBackground()).clipShape(RoundedRectangle(cornerRadius: 18)).onExitCommand(perform: onClose)
    }
    private func browseApplications() {
        let picker = NSOpenPanel()
        picker.title = "Choose an application"
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.allowedContentTypes = [.applicationBundle]
        if picker.runModal() == .OK, let url = picker.url { onSelect(url.deletingPathExtension().lastPathComponent) }
    }
}
