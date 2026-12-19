import SwiftUI

/// Saved styles and accepted habits share one list.
struct KiviDoesForYouView: View {
    @ObservedObject var conversation: KiviTalkConversation
    @ObservedObject var noticed: KiviNoticedModel
    @Binding var removingChange: UUID?
    /// Shared with the chat so the bird flies into this header; nil under reduce motion.
    var birdSpace: Namespace.ID? = nil
    var reduceMotion = false
    @Binding var menu: ChatDataMenu?
    @FocusState private var focus: ChatDataMenu?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                KiviMascotStage(pose: .idle, size: 52, reduceMotion: reduceMotion)
                    .kiviBirdHandoff(birdSpace).accessibilityHidden(true)
                Text("preferences").font(KiviTheme.heading(34)).accessibilityAddTraits(.isHeader)
                Spacer()
                if noticed.hasEvidence {
                    Button {
                        removingChange = nil
                        menu = .forget
                    } label: {
                        Image(systemName: "eraser").font(KiviType.title)
                            .frame(width: 36, height: 36)
                            .background(KiviTheme.panel, in: Circle())
                    }.buttonStyle(KiviPressStyle()).help("forget past edits")
                        .accessibilityLabel("forget past edits").accessibilityValue(menu == nil ? "collapsed" : "expanded")
                        .focused($focus, equals: .trigger)
                }
            }.padding(.bottom, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    KiviTalkHistoryView(conversation: conversation, removingChange: $removingChange, hasHabits: !noticed.habits.isEmpty)
                    ForEach(noticed.habits) { habit in
                        KiviCardDivider()
                        HStack(spacing: 14) {
                            if habit.everywhere == true {
                                Image(systemName: "globe").foregroundStyle(KiviTheme.green).frame(width: 32)
                            } else {
                                AppGlyph(name: habit.destination, size: 32)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(habit.scopeLabel).font(KiviType.calloutStrong)
                                Text(KiviNoticedModel.label(habit)).font(KiviType.body).foregroundStyle(KiviTheme.ink.opacity(0.8))
                                let evidence = KiviEditLearning.evidence(for: habit, in: noticed.outcomes)
                                if evidence.reversed >= 2 {
                                    Text("You’ve reversed this more than once. Still useful?")
                                        .font(KiviType.footnoteStrong).foregroundStyle(KiviTheme.ink)
                                }
                                Text(noticed.learningEnabled ? evidence.summary : "Edit checks are off.")
                                    .font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                            }
                            Spacer()
                            Button("stop") { noticed.remove(habit) }.buttonStyle(KiviButton(.quiet, size: .small))
                                .accessibilityLabel("Stop \(KiviNoticedModel.label(habit)) in \(habit.scopeLabel)")
                        }.padding(.vertical, 20)
                    }
                    if let notice = noticed.notice {
                        Text(notice).font(KiviType.footnote).foregroundStyle(KiviTheme.muted).padding(.top, 10)
                    }
                }
            }
        }
        .foregroundStyle(KiviTheme.ink)
        .frame(maxWidth: 600).padding(.horizontal, 36).padding(.top, 32).frame(maxWidth: .infinity)
        .disabled(menu != nil).accessibilityHidden(menu != nil)
        .overlay(alignment: .top) {
            if let menu {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.14)
                        .onTapGesture { self.menu = nil }.accessibilityHidden(true)
                    dataPanel(menu)
                        .frame(maxWidth: 600, alignment: .trailing)
                        .padding(.horizontal, 36).padding(.top, 82)
                        .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.97, anchor: .topTrailing)))
                }
            }
        }
        .animation(reduceMotion ? nil : KiviMotion.out(0.16), value: menu)
        .onAppear { noticed.refresh() }
        .onChange(of: menu) { _, value in
            focus = value ?? .trigger
        }
    }

    private func dataPanel(_ state: ChatDataMenu) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Forget past edits?").font(KiviType.title).accessibilityAddTraits(.isHeader)
            Text("Kivi will forget previous edits. Saved habits and dictionary entries stay.")
                .font(KiviType.body).lineSpacing(3).foregroundStyle(KiviTheme.ink.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("cancel") { menu = nil }.buttonStyle(KiviButton(.secondary)).focused($focus, equals: state)
                Button("forget edits") { menu = nil; noticed.forget() }
                    .buttonStyle(KiviButton(.destructive)).disabled(!noticed.hasEvidence)
            }.padding(.top, 10)
        }.padding(19).frame(width: 310, alignment: .leading)
            .foregroundStyle(KiviTheme.ink)
            .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(KiviTheme.ink.opacity(0.12)))
            .shadow(color: .black.opacity(0.22), radius: 18, y: 7)
            .accessibilityElement(children: .contain)
    }
}

enum ChatDataMenu: Hashable { case trigger, forget }

/// A hairline between rows inside a Kivi card.
struct KiviCardDivider: View {
    var body: some View { Rectangle().fill(KiviTheme.line).frame(height: 1) }
}
