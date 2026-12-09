import SwiftUI

struct KiviGlobalRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    /// Paused rules stay saved but are left out of dictation. Rules saved before this existed load as on.
    var enabled = true
    init(id: UUID = UUID(), text: String, enabled: Bool = true) { self.id = id; self.text = text; self.enabled = enabled }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

@MainActor enum KiviGlobalRules {
    nonisolated static let key = "kiviGlobalWritingRules"
    static let suggestions = [
        "Remove em dashes from my writing",
        "Fix my grammar without changing my meaning",
        "Use British English spelling",
        "Write numbers as digits",
        "Use short sentences",
        "Format dates and times like 10 October 2026, 8:00 PM. Never invent missing dates or times."
    ]
    static func load(defaults: UserDefaults = .standard) -> [KiviGlobalRule] {
        guard let data = defaults.data(forKey: key), let rules = try? JSONDecoder().decode([KiviGlobalRule].self, from: data) else { return [] }
        return rules
    }
    /// The rules dictation should apply: saved and switched on.
    static func active(defaults: UserDefaults = .standard) -> [KiviGlobalRule] { load(defaults: defaults).filter(\.enabled) }
    static func save(_ rules: [KiviGlobalRule], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        defaults.set(data, forKey: key)
    }
    static func validation(_ text: String, editing: UUID?, rules: [KiviGlobalRule]) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Write a rule first." }
        if trimmed.count > 500 { return "Keep each rule under 500 characters." }
        if rules.contains(where: { $0.id != editing && $0.text.caseInsensitiveCompare(trimmed) == .orderedSame }) { return "This rule is already added." }
        return nil
    }
}

@MainActor final class KiviGlobalRulesEditor: ObservableObject {
    @Published var rules: [KiviGlobalRule]
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults; rules = KiviGlobalRules.load(defaults: defaults)
    }
    @Published var editing = false
    @Published var editingID: UUID?
    @Published var draft = ""
    @Published var removed: (rule: KiviGlobalRule, index: Int)?
    var validation: String? { KiviGlobalRules.validation(draft, editing: editingID, rules: rules) }
    var changed: Bool { editingID.flatMap { id in rules.first { $0.id == id }?.text } != draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    func begin(_ rule: KiviGlobalRule?) { editingID = rule?.id; draft = rule?.text ?? ""; editing = true }
    func cancel() { editing = false }
    func save() {
        guard validation == nil else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = editingID, let index = rules.firstIndex(where: { $0.id == id }) { rules[index].text = text }
        else { rules.append(.init(text: text)) }
        KiviGlobalRules.save(rules, defaults: defaults); cancel()
    }
    func remove() {
        guard let id = editingID, let index = rules.firstIndex(where: { $0.id == id }) else { return }
        removed = (rules[index], index); rules.remove(at: index); KiviGlobalRules.save(rules, defaults: defaults); cancel()
    }
    func remove(_ rule: KiviGlobalRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        removed = (rules[index], index); rules.remove(at: index); KiviGlobalRules.save(rules, defaults: defaults)
        if editingID == rule.id { cancel() }
    }
    func setEnabled(_ rule: KiviGlobalRule, _ enabled: Bool) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }), rules[index].enabled != enabled else { return }
        rules[index].enabled = enabled; KiviGlobalRules.save(rules, defaults: defaults)
    }
    var adding: Bool { editing && editingID == nil }
    func undo() {
        guard let removed else { return }
        rules.insert(removed.rule, at: min(removed.index, rules.count)); KiviGlobalRules.save(rules, defaults: defaults); self.removed = nil
    }
}


/// Global rules as one compact Kivi card: each rule can be paused, edited in place or removed,
/// and new rules are written in the card's last row with suggestions underneath.
struct KiviGlobalRulesView: View {
    @ObservedObject var editor: KiviGlobalRulesEditor
    @State private var showDetails = false
    private var pausedCount: Int { editor.rules.filter { !$0.enabled }.count }
    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s12) {
            HStack(spacing: KiviSpace.s8) {
                Text("global rules").font(KiviType.title)
                Button { showDetails.toggle() } label: {
                    Image(systemName: "info.circle").font(.system(size: 13)).foregroundStyle(KiviTheme.muted)
                        .frame(width: 24, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("how global rules work")
                    .accessibilityValue(showDetails ? "expanded" : "collapsed")
                    .popover(isPresented: $showDetails, arrowEdge: .top) {
                        Text("Applied across apps. App instructions take priority. Literal dictation stays untouched. Switch a rule off to pause it without deleting it.")
                            .font(KiviType.footnote).foregroundStyle(KiviTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(KiviSpace.s16).frame(width: 270, alignment: .leading).background(KiviTheme.panel)
                            .onExitCommand { showDetails = false }
                    }
                Spacer()
                if pausedCount > 0 {
                    Text("\(editor.rules.count - pausedCount) of \(editor.rules.count) on")
                        .font(KiviType.caption).foregroundStyle(KiviTheme.muted)
                }
            }
            VStack(spacing: 0) {
                if editor.rules.isEmpty && !editor.adding {
                    Text("No rules yet. Add your own, or start with a suggestion.")
                        .font(KiviType.body).foregroundStyle(KiviTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, KiviSpace.s16).padding(.vertical, KiviSpace.s12)
                    divider
                }
                ForEach(editor.rules) { rule in
                    KiviSavedRuleRow(editor: editor, rule: rule)
                    divider
                }
                if editor.adding {
                    KiviRuleField(editor: editor, showsSuggestions: true).padding(.horizontal, KiviSpace.s16).padding(.vertical, KiviSpace.s20)
                } else {
                    Button { editor.begin(nil) } label: {
                        Label("add a rule", systemImage: "plus").font(KiviType.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, KiviSpace.s16).frame(height: 44).contentShape(Rectangle())
                    }.buttonStyle(KiviRuleTextButtonStyle(rest: KiviTheme.green.opacity(0.85), hover: KiviTheme.green)).disabled(editor.editing)
                }
            }
            .background(KiviTheme.panel.opacity(0.35))
            .clipShape(RoundedRectangle(cornerRadius: KiviRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: KiviRadius.card, style: .continuous).stroke(KiviTheme.line))
            if editor.removed != nil {
                HStack {
                    Text("rule removed").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                    Button("undo", action: editor.undo).buttonStyle(KiviButton(.quiet, size: .small))
                }
            }
        }.foregroundStyle(KiviTheme.ink)
    }
    private var divider: some View { Rectangle().fill(KiviTheme.line).frame(height: 1) }
}

private struct KiviSavedRuleRow: View {
    @ObservedObject var editor: KiviGlobalRulesEditor
    let rule: KiviGlobalRule
    @State private var hovering = false
    @FocusState private var focus: Control?
    private enum Control { case text, edit, remove, toggle }
    private var isEditing: Bool { editor.editing && editor.editingID == rule.id }
    var body: some View {
        if isEditing {
            KiviRuleField(editor: editor, showsSuggestions: false).padding(.horizontal, KiviSpace.s16).padding(.vertical, KiviSpace.s20)
        } else {
            HStack(spacing: KiviSpace.s12) {
                Button { editor.begin(rule) } label: {
                    Text(rule.text).font(KiviType.body)
                        .foregroundStyle(rule.enabled ? KiviTheme.ink : KiviTheme.muted)
                        .multilineTextAlignment(.leading).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).focused($focus, equals: .text)
                    .help("edit rule").accessibilityLabel("edit rule: \(rule.text)")
                HStack(spacing: KiviSpace.s2) {
                    IconButton(icon: "pencil", label: "edit rule: \(rule.text)") { editor.begin(rule) }
                        .focused($focus, equals: .edit)
                    IconButton(icon: "trash", label: "remove rule: \(rule.text)", hoverColor: KiviTheme.danger) { editor.remove(rule) }
                        .focused($focus, equals: .remove)
                }.opacity(hovering || focus != nil ? 1 : 0).animation(KiviMotion.hover, value: hovering)
                Toggle(isOn: Binding(get: { rule.enabled }, set: { editor.setEnabled(rule, $0) })) {
                    Text("use rule: \(rule.text)")
                }.toggleStyle(SettingsSwitchStyle()).focused($focus, equals: .toggle)
                    .help(rule.enabled ? "pause this rule" : "turn this rule back on")
            }
            .padding(.horizontal, KiviSpace.s16).padding(.vertical, KiviSpace.s12).frame(minHeight: 44)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .disabled(editor.editing)
        }
    }
}

/// The one writing field for both adding and editing a rule, so both behave the same.
private struct KiviRuleField: View {
    @ObservedObject var editor: KiviGlobalRulesEditor
    let showsSuggestions: Bool
    @FocusState private var focused: Bool
    private var suggestions: [String] {
        func key(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "."))).lowercased() }
        let saved = Set(editor.rules.map { key($0.text) })
        return KiviGlobalRules.suggestions.filter { !saved.contains(key($0)) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("How should Kivi write?", text: $editor.draft, axis: .vertical)
                .textFieldStyle(.plain).font(KiviType.body).lineLimit(1...6).focused($focused)
                .padding(.horizontal, KiviSpace.s12).padding(.vertical, KiviSpace.s12)
                .background(KiviTheme.background, in: RoundedRectangle(cornerRadius: KiviRadius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: KiviRadius.control, style: .continuous)
                    .stroke(focused ? KiviTheme.green.opacity(0.6) : KiviTheme.line))
                .accessibilityLabel("rule instructions")
                .onSubmit { if editor.validation == nil && editor.changed { editor.save() } }
                .onExitCommand(perform: editor.cancel)
            if !editor.draft.isEmpty, let validation = editor.validation {
                Text(validation).font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                    .padding(.horizontal, KiviSpace.s12).padding(.top, KiviSpace.s8)
            }
            if showsSuggestions && !suggestions.isEmpty {
                // Aligned with the field's text; hover changes the text colour, never a filled background.
                VStack(alignment: .leading, spacing: KiviSpace.s4) {
                    Text("suggestions").font(KiviType.caption).foregroundStyle(KiviTheme.muted).padding(.bottom, KiviSpace.s4)
                    ForEach(suggestions, id: \.self) { suggestion in
                        Button { editor.draft = suggestion; focused = true } label: {
                            HStack(spacing: KiviSpace.s8) {
                                Image(systemName: "plus").font(.system(size: 10, weight: .medium))
                                Text(suggestion).font(KiviType.footnote).multilineTextAlignment(.leading)
                            }.padding(.vertical, KiviSpace.s6).contentShape(Rectangle())
                        }.buttonStyle(KiviRuleTextButtonStyle(rest: KiviTheme.muted, hover: KiviTheme.ink))
                            .accessibilityLabel("use suggestion: \(suggestion)")
                    }
                }.padding(.horizontal, KiviSpace.s12).padding(.top, KiviSpace.s20)
            }
            HStack(spacing: KiviSpace.s8) {
                Spacer()
                Button("cancel", action: editor.cancel).buttonStyle(KiviButton(.quiet, size: .small))
                Button(editor.editingID == nil ? "add rule" : "save", action: editor.save).buttonStyle(KiviButton(primary: true))
                    .disabled(editor.validation != nil || !editor.changed)
            }.padding(.top, KiviSpace.s20)
        }
        .onAppear { focused = true }
    }
}

/// Text-only feedback: hover brightens the label instead of filling a grey background.
private struct KiviRuleTextButtonStyle: ButtonStyle {
    var rest: Color
    var hover: Color
    func makeBody(configuration: Configuration) -> some View { RowBody(configuration: configuration, rest: rest, hover: hover) }
    private struct RowBody: View {
        let configuration: Configuration
        let rest: Color
        let hover: Color
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label
                .foregroundStyle(isEnabled ? (hovering || configuration.isPressed ? hover : rest) : rest.opacity(0.4))
                .opacity(configuration.isPressed ? 0.7 : 1)
                .onHover { hovering = $0 }
                .animation(KiviMotion.hover, value: hovering)
        }
    }
}
