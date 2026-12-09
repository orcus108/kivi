import SwiftUI

/// Everything Kivi changes on your behalf, in one place, told from Kivi's side:
/// what it does for you (saved preferences), what it's learning (edits → habits), and a quiet way to start fresh.
struct KiviDoesForYouView: View {
    @ObservedObject var conversation: KiviTalkConversation
    @ObservedObject var noticed: KiviNoticedModel
    @Binding var removingChange: UUID?
    /// Shared with the chat so the bird flies into this header; nil under reduce motion.
    var birdSpace: Namespace.ID? = nil
    var reduceMotion = false
    var onCleared: () -> Void = {}
    @State private var revealed = false
    @State private var confirmingForget = false
    @State private var confirmingClear = false

    private var savedCount: Int {
        conversation.changes.filter { $0.state != .removed && $0.state != .undone }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KiviSpace.s48) {
                header

                block("what I do for you", note: "Preferences you saved while we talked.") {
                    KiviTalkHistoryView(conversation: conversation, removingChange: $removingChange)
                }.modifier(KiviStaggeredReveal(step: 1, revealed: revealed))

                block("what I’m learning", note: nil) { learningCard }
                    .modifier(KiviStaggeredReveal(step: 2, revealed: revealed))

                if noticed.hasEvidence || !conversation.messages.isEmpty {
                    startFresh.modifier(KiviStaggeredReveal(step: 3, revealed: revealed))
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, KiviSpace.s40).padding(.top, KiviSpace.s16).padding(.bottom, KiviSpace.s64)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            noticed.refresh()
            // The header arrives with the page; each section follows a beat behind it, top to bottom.
            if reduceMotion { revealed = true } else { withAnimation(KiviMotion.out(0.3)) { revealed = true } }
        }
        .onExitCommand { confirmingForget = false; confirmingClear = false }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: KiviSpace.s16) {
            // The same resting bird as the chat, so the one that flies up is the one that lands here.
            KiviMascotStage(pose: .idle, size: 52, reduceMotion: reduceMotion)
                .kiviBirdHandoff(birdSpace)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: KiviSpace.s6) {
                Text("what kivi does for you").font(KiviTheme.heading()).foregroundStyle(KiviTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(summary).font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var summary: String {
        let things = switch savedCount {
        case 0: "nothing saved yet"
        case 1: "1 thing I do for you"
        default: "\(savedCount) things I do for you"
        }
        return [things, noticed.learningEnabled ? "learning is on" : "learning is off", "everything stays on this Mac"]
            .joined(separator: "  ·  ")
    }

    // MARK: Learning

    private var learningCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: KiviSpace.s16) {
                VStack(alignment: .leading, spacing: KiviSpace.s4) {
                    Text("learn from my edits").font(KiviType.bodyStrong).foregroundStyle(KiviTheme.ink)
                    Text("I look only at text I typed for you. When you keep fixing the same thing, I’ll ask before doing it for you.")
                        .font(KiviType.footnote).foregroundStyle(KiviTheme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: KiviSpace.s16)
                Toggle("learn from my edits", isOn: Binding(get: { noticed.learningEnabled }, set: { noticed.setLearning($0) }))
                    .labelsHidden().toggleStyle(SettingsSwitchStyle())
            }
            .padding(KiviSpace.s20)

            KiviCardDivider()

            VStack(alignment: .leading, spacing: KiviSpace.s12) {
                if noticed.habits.isEmpty {
                    Text(noticed.learningEnabled ? "No habits yet." : "Learning is off, so I’m not looking at your edits.")
                        .font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                } else {
                    Text(noticed.habits.count == 1 ? "1 habit you said yes to" : "\(noticed.habits.count) habits you said yes to")
                        .font(KiviType.captionStrong).foregroundStyle(KiviTheme.muted)
                    ForEach(noticed.habits) { habit in
                        HStack(spacing: KiviSpace.s12) {
                            AppGlyph(name: habit.destination, size: 18)
                            VStack(alignment: .leading, spacing: KiviSpace.s2) {
                                Text(KiviNoticedModel.label(habit)).font(KiviType.body).foregroundStyle(KiviTheme.ink)
                                Text(habit.destination).font(KiviType.caption).foregroundStyle(KiviTheme.muted)
                            }
                            Spacer(minLength: 0)
                            Button("stop") { noticed.remove(habit) }.buttonStyle(KiviButton(.quiet, size: .small))
                                .accessibilityLabel("Stop \(KiviNoticedModel.label(habit)) in \(habit.destination)")
                        }
                    }
                }
                if let notice = noticed.notice {
                    Text(notice).font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                }
            }
            .padding(.horizontal, KiviSpace.s20).padding(.vertical, KiviSpace.s16)
        }
        .kiviCardSurface()
    }

    // MARK: Start fresh

    private var startFresh: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s8) {
            Text("start fresh").font(KiviType.captionStrong).foregroundStyle(KiviTheme.muted).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: KiviSpace.s4) {
                if noticed.hasEvidence {
                    resetRow(confirming: $confirmingForget, label: "forget what I’ve noticed",
                             question: "Forget the edits I’ve seen so far? Habits you kept stay.", action: "forget") {
                        noticed.forget()
                    }
                }
                if !conversation.messages.isEmpty {
                    resetRow(confirming: $confirmingClear, label: "clear our conversation",
                             question: "Clear our messages? Everything above keeps working.", action: "clear") {
                        conversation.deleteChat(conversation.chatID); onCleared()
                    }
                    .disabled(!conversation.canSwitchChat)
                }
            }
            // Quiet buttons carry their own inset; pull them back so their text lines up with the column.
            .padding(.leading, -8)
        }
    }

    private func resetRow(confirming: Binding<Bool>, label: String, question: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: KiviSpace.s8) {
            if confirming.wrappedValue {
                Text(question).font(KiviType.footnote).foregroundStyle(KiviTheme.ink).padding(.leading, 8)
                Button("cancel") { confirming.wrappedValue = false }.buttonStyle(KiviButton(.quiet, size: .small))
                Button(action) { perform(); confirming.wrappedValue = false }.buttonStyle(KiviButton(.destructive, size: .small))
            } else {
                Button(label) { confirming.wrappedValue = true }.buttonStyle(KiviButton(.quiet, size: .small))
            }
        }
    }

    // MARK: Building blocks

    private func block<Content: View>(_ title: String, note: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: KiviSpace.s16) {
            VStack(alignment: .leading, spacing: KiviSpace.s4) {
                Text(title).font(KiviTheme.section(22)).foregroundStyle(KiviTheme.ink).accessibilityAddTraits(.isHeader)
                if let note {
                    Text(note).font(KiviType.footnote).foregroundStyle(KiviTheme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            content()
        }
    }
}

/// A hairline between rows inside a Kivi card.
struct KiviCardDivider: View {
    var body: some View { Rectangle().fill(KiviTheme.line).frame(height: 1) }
}

extension View {
    /// The Kivi card: panel fill, hairline border, card radius.
    func kiviCardSurface() -> some View {
        self.frame(maxWidth: .infinity, alignment: .leading)
            .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: KiviRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: KiviRadius.card, style: .continuous).stroke(KiviTheme.line))
    }
}

/// Sections of a page arriving one after another: a short fade and a 6 pt rise, 40 ms apart.
struct KiviStaggeredReveal: ViewModifier {
    var step: Int
    var revealed: Bool
    func body(content: Content) -> some View {
        content.opacity(revealed ? 1 : 0).offset(y: revealed ? 0 : 6)
            .animation(KiviMotion.out(0.3).delay(Double(step) * 0.04), value: revealed)
    }
}
