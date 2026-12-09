import SwiftUI

struct KiviTalkHistoryView: View {
    @ObservedObject var conversation: KiviTalkConversation
    @Binding var removingChange: UUID?

    private var visibleChanges: [KiviTalkChangeRecord] {
        conversation.changes.filter { $0.state != .removed && $0.state != .undone }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let error = conversation.historyError {
                VStack(alignment: .leading, spacing: KiviSpace.s12) {
                    Text(error).font(KiviType.body).fixedSize(horizontal: false, vertical: true)
                    Button("try again") { conversation.refreshChanges() }.buttonStyle(KiviButton())
                }.padding(KiviSpace.s20)
            }
            if visibleChanges.isEmpty && conversation.historyError == nil {
                Text("Nothing yet. When you save something I suggest in our conversation, it shows up here.")
                    .font(KiviType.footnote).foregroundStyle(KiviTheme.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(KiviSpace.s20)
            }
            ForEach(Array(visibleChanges.enumerated()), id: \.element.id) { index, record in
                if index > 0 || conversation.historyError != nil { KiviCardDivider() }
                KiviTalkHistoryRow(record: record, canUndo: conversation.canRemoveChange(record), confirmingUndo: Binding(get: { removingChange == record.id }, set: { removingChange = $0 ? record.id : nil })) {
                    conversation.removeChange(record.id)
                }
            }
        }
        .kiviCardSurface()
        .onAppear { conversation.refreshChanges() }
    }
}

/// One saved preference. The rule leads; the app and date are metadata; actions come forward on hover or keyboard focus.
private struct KiviTalkHistoryRow: View {
    let record: KiviTalkChangeRecord
    let canUndo: Bool
    @Binding var confirmingUndo: Bool
    let onUndo: () -> Void
    @State private var details = false
    @State private var hovering = false
    @FocusState private var actionFocused: Bool

    private var showsActions: Bool { hovering || actionFocused || details || confirmingUndo }

    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s12) {
            HStack(alignment: .top, spacing: KiviSpace.s12) {
                VStack(alignment: .leading, spacing: KiviSpace.s8) {
                    Text(record.instructions).font(KiviType.callout).foregroundStyle(KiviTheme.ink).lineSpacing(3)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    meta
                }
                Spacer(minLength: 0)
                actions
            }
            if details {
                ForEach(comparisonGroups, id: \.self) { apps in
                    VStack(alignment: .leading, spacing: KiviSpace.s16) {
                        if comparisonGroups.count > 1 {
                            Text(apps.joined(separator: " · ")).font(KiviType.footnoteStrong)
                        }
                        ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: KiviSpace.s20) {
                            previousValues(apps).frame(width: 230, alignment: .leading)
                            Image(systemName: "arrow.right").foregroundStyle(KiviTheme.muted).padding(.top, KiviSpace.s4).accessibilityHidden(true)
                            snapshot("updated", data: record.after, app: apps[0]).frame(width: 230, alignment: .leading)
                        }
                        VStack(alignment: .leading, spacing: KiviSpace.s20) {
                            previousValues(apps)
                            Image(systemName: "arrow.down").foregroundStyle(KiviTheme.muted).accessibilityHidden(true)
                            snapshot("updated", data: record.after, app: apps[0])
                        }
                        }
                    }.padding(KiviSpace.s16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(KiviTheme.background, in: RoundedRectangle(cornerRadius: KiviRadius.control, style: .continuous))
                }
            }

            if confirmingUndo {
                HStack(spacing: KiviSpace.s8) {
                    Text("Remove this from \(record.apps.joined(separator: " and "))? Later changes stay.")
                        .font(KiviType.footnote).foregroundStyle(KiviTheme.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: KiviSpace.s8)
                    Button("cancel") { confirmingUndo = false }.buttonStyle(KiviButton(.quiet, size: .small))
                    Button("remove") { onUndo(); confirmingUndo = false }.buttonStyle(KiviButton(.destructive, size: .small)).disabled(!canUndo)
                }
            }
            if details && record.state == .saved && !canUndo {
                Text("This entry could not be safely read. Your current preferences have not been changed.")
                    .font(KiviType.caption).foregroundStyle(KiviTheme.muted)
            } else if record.state == .needsReview {
                Text("An interrupted change couldn’t be verified. Review your current rules in Styles.")
                    .font(KiviType.caption).foregroundStyle(KiviTheme.muted)
            }
        }
        .padding(.horizontal, KiviSpace.s20).padding(.vertical, KiviSpace.s16)
        .contentShape(Rectangle())
        .onHover { over in withAnimation(KiviMotion.hover) { hovering = over } }
        .accessibilityElement(children: .contain)
    }

    private var meta: some View {
        HStack(spacing: KiviSpace.s8) {
            ForEach(record.apps, id: \.self) { app in
                HStack(spacing: KiviSpace.s6) {
                    AppGlyph(name: app, size: 14)
                    Text(app).font(KiviType.captionStrong).foregroundStyle(KiviTheme.ink)
                }
                .padding(.leading, KiviSpace.s6).padding(.trailing, KiviSpace.s8).padding(.vertical, 3)
                .background(KiviTheme.wash.opacity(KiviTint.rest), in: Capsule())
            }
            Text(savedLabel).font(KiviType.caption).foregroundStyle(KiviTheme.muted)
                .help(record.date.formatted(date: .complete, time: .shortened))
            if record.state != .saved || !canUndo {
                Text("·  " + stateLabel).font(KiviType.caption).foregroundStyle(KiviTheme.danger)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: KiviSpace.s2) {
            Button { details.toggle(); confirmingUndo = false } label: {
                Image(systemName: details ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(KiviButton(.quiet, size: .small))
            .help(details ? "hide details" : "show what changed")
            .accessibilityLabel(details ? "hide details" : "show what changed")
            .focused($actionFocused)
            if record.state == .saved && canUndo {
                Button { confirmingUndo = true; details = false } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(KiviButton(.quiet, size: .small))
                .help("remove")
                .accessibilityLabel("remove this preference")
                .focused($actionFocused)
                .disabled(confirmingUndo)
            }
        }
        // Faint at rest rather than hidden, so VoiceOver and the keyboard can always reach them; full strength on hover or focus.
        .opacity(showsActions ? 1 : 0.35)
    }

    private var savedLabel: String {
        let sameYear = Calendar.current.isDate(record.date, equalTo: Date(), toGranularity: .year)
        let day = sameYear ? record.date.formatted(.dateTime.day().month(.abbreviated))
                           : record.date.formatted(.dateTime.day().month(.abbreviated).year())
        return "saved " + day
    }

    private var stateLabel: String {
        switch record.state {
        case .saved: canUndo ? "" : "needs review"
        case .undone: "undone"
        case .removed: "removed"
        case .notSaved: "not saved"
        case .needsReview, .applying, .undoing: "needs review"
        }
    }

    // Updated values are shared once even when the apps started differently.
    private var comparisonGroups: [[String]] {
        var groups: [[String]] = []
        for app in record.apps {
            if let index = groups.firstIndex(where: { snapshotText(record.after, app: $0[0], updated: true) == snapshotText(record.after, app: app, updated: true) }) {
                groups[index].append(app)
            } else { groups.append([app]) }
        }
        return groups
    }

    private func previousValues(_ apps: [String]) -> some View {
        let same = apps.allSatisfy { snapshotText(record.before, app: $0) == snapshotText(record.before, app: apps[0]) }
        return VStack(alignment: .leading, spacing: KiviSpace.s20) {
            if same { snapshot("previous", data: record.before, app: apps[0]) }
            else {
                ForEach(apps, id: \.self) { app in snapshot("previous · " + app, data: record.before, app: app) }
            }
        }
    }

    private func snapshot(_ label: String, data: Data?, app: String) -> some View {
        let value = snapshotText(data, app: app, updated: label == "updated")
        let parts = value.components(separatedBy: "\n")
        let hasTone = value.hasPrefix("Tone: ")
        let paragraphs = hasTone ? Array(parts.dropFirst()) : parts
        return VStack(alignment: .leading, spacing: KiviSpace.s12) {
            VStack(alignment: .leading, spacing: KiviSpace.s6) {
                Text(label).font(KiviType.captionStrong).foregroundStyle(KiviTheme.muted)
                if hasTone {
                    Text(parts[0].replacingOccurrences(of: "Tone: ", with: "") + " tone")
                        .font(KiviType.caption).foregroundStyle(KiviTheme.muted)
                }
            }
            Text(paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines))
                .font(KiviType.body).lineSpacing(5).foregroundStyle(KiviTheme.ink).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func snapshotText(_ data: Data?, app: String, updated: Bool = false) -> String {
        let config: KiviStyleConfiguration
        if let data {
            guard let decoded = try? JSONDecoder().decode(KiviStyleConfiguration.self, from: data) else { return "Snapshot unavailable." }
            config = decoded
        } else { config = .init() }
        guard let style = KiviStyleRouter.resolved(appName: app, configuration: config) else { return "Default preferences." }
        let instructions = updated ? record.instructions : style.rules.replacingOccurrences(of: "Latest preference (wins conflicts with older app instructions): ", with: "")
        let result = "Tone: \(style.mode)\n\(instructions)"
        return result
    }
}

/// Model choice remains available after removing its control from the chat header.
struct KiviTalkModelSettings: View {
    @ObservedObject var conversation: KiviTalkConversation
    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s16) {
            Text("chat model").font(KiviType.calloutStrong)
            KiviSettingsChoices(label: "chat model", selection: Binding(get: { conversation.usesGroq }, set: { conversation.selectGroq($0) }),
                                options: [(true, "Groq"), (false, "on this Mac")])
                .disabled(conversation.busy || conversation.listening || conversation.transcribing)
            Text(conversation.usesGroq ? "Groq interprets conversation requests using your saved key. On this Mac keeps the conversation local." : "Conversation requests are interpreted locally, without an API key.")
                .font(KiviType.caption).foregroundStyle(KiviTheme.muted)
        }.padding(KiviSpace.s20)
    }
}
