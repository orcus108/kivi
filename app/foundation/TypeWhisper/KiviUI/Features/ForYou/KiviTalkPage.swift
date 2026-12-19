import SwiftUI
import AppKit

struct KiviTalkPage: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @ObservedObject var conversation: KiviTalkConversation
    @StateObject private var noticed = KiviNoticedModel()
    @State private var composerFocused = false
    @State private var composerCaretRequest: UUID?
    @State var showSavedInstructions = false
    @State private var showExistingRules = false
    @State private var showLearned = false
    @State var clearingChatID: UUID?
    @FocusState private var cancelFocused: Bool
    @State private var dataMenu: ChatDataMenu?
    @State private var removingChange: UUID?
    @State private var composerHeight: CGFloat = 26
    @State private var awaitingSample = false
    @State private var mascotHovered = false
    @State private var mascotLook: CGSize = .zero
    @State private var mascotChai = false
    @State private var mascotHoverTask: Task<Void, Never>?
    @State private var mascotHeart = false
    @State private var mascotHeartTask: Task<Void, Never>?
    @State private var exampleDraft = ""
    @State private var exampleFocus = false
    @State private var exampleHeight: CGFloat = 120
    @State private var followingLatest = true
    @State private var scrollRequest = UUID()
    /// The bird hands off between the chat's floating mascot and the header of "your preferences".
    @Namespace private var birdSpace

    private var reduceMotion: Bool { systemReduceMotion || model.saved.reduceMotion }
    private var previewRunning: Bool { conversation.busy && !conversation.requestingReply && conversation.proposal != nil }

    private var isEmpty: Bool { conversation.messages.isEmpty && conversation.proposal == nil }

    var body: some View {
        VStack(spacing: 0) {
            if showLearned {
                VStack(spacing: 0) {
                    header.disabled(dataMenu != nil)
                    KiviDoesForYouView(conversation: conversation, noticed: noticed, removingChange: $removingChange,
                                       birdSpace: reduceMotion ? nil : birdSpace, reduceMotion: reduceMotion, menu: $dataMenu)
                }
                // The page rises slightly as it fades in, and sinks a little as it leaves.
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 10)),
                                                                  removal: .opacity.combined(with: .offset(y: 6))))
            } else {
              VStack(spacing: 0) {
                  toolbar
                  if welcome {
                      landing
                  } else {
                      thread
                      if !awaitingSample { inputBar }
                  }
              }
              .disabled(clearingChatID != nil).accessibilityHidden(clearingChatID != nil)
              .overlay(alignment: .topLeading) {
                  if let id = clearingChatID {
                      Color.black.opacity(0.18).onTapGesture { dismissClear() }.accessibilityHidden(true)
                      clearConfirmation(id).padding(.leading, 22).padding(.top, 60)
                  }
              }
              .transition(.opacity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(KiviEscapeCapture(enabled: clearingChatID != nil || showLearned || showSavedInstructions || awaitingSample || conversation.busy || conversation.listening || conversation.transcribing) { handleEscape() })
        .onAppear { composerFocused = true; noticed.refresh() }
        .onDisappear { conversation.cancelVoice(); clearingChatID = nil }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            conversation.refreshChangesIfNeeded()
        }
        .onChange(of: conversation.chatID) {
            clearingChatID = nil; removingChange = nil; showSavedInstructions = false
            followingLatest = true; scrollRequest = UUID(); composerCaretRequest = UUID()
        }
        .onChange(of: conversation.proposal?.id) { showSavedInstructions = false; awaitingSample = false; exampleDraft = "" }
        .onChange(of: showLearned) { removingChange = nil }
        .onExitCommand(perform: handleEscape)
        .onChange(of: conversation.messages.last?.id) {
            if let message = conversation.messages.last, message.role == "assistant" { announce(message.text) }
        }
        .onChange(of: conversation.error) { if let error = conversation.error { announce(error) } }
        .onChange(of: conversation.notice) { if let notice = conversation.notice { announce(notice) } }
        .onChange(of: conversation.busy) { if conversation.busy { announce(conversation.status) } }
    }

    private var welcome: Bool { isEmpty && noticed.suggestions.isEmpty && !conversation.busy }
    private var saved: [KiviTalkChangeRecord] { conversation.changes.filter { $0.state == .saved } }
    private var canClear: Bool {
        conversation.canSwitchChat && conversation.chatError == nil &&
            (!conversation.messages.isEmpty || !conversation.draft.isEmpty || conversation.recoveredVoiceText != nil || conversation.proposal != nil)
    }

    private func dismissClear() {
        clearingChatID = nil
        if awaitingSample { exampleFocus = true } else { composerFocused = true }
    }

    private func clearConfirmation(_ id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Clear this chat?").font(KiviType.title).accessibilityAddTraits(.isHeader)
            Text("This permanently deletes the messages and draft in this chat. Saved preferences stay.")
                .font(KiviType.body).lineSpacing(3).foregroundStyle(KiviTheme.ink.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("cancel") { dismissClear() }.buttonStyle(KiviButton(.secondary)).focused($cancelFocused)
                Button("clear chat") {
                    guard id == conversation.chatID, canClear else { return }
                    conversation.deleteChat(id)
                    dismissClear()
                }.buttonStyle(KiviButton(.destructive)).disabled(!canClear || id != conversation.chatID)
            }.padding(.top, 10)
        }.padding(19).frame(width: 328, alignment: .leading).foregroundStyle(KiviTheme.ink)
            .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(KiviTheme.ink.opacity(0.12)))
            .shadow(color: .black.opacity(0.22), radius: 18, y: 7)
            .accessibilityElement(children: .contain)
            .onAppear { cancelFocused = true }
    }

    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack {
                Button {
                    composerFocused = false; exampleFocus = false
                    clearingChatID = conversation.chatID
                } label: {
                    Label("clear chat", systemImage: "trash")
                }.buttonStyle(KiviButton(.quiet, size: .small)).disabled(!canClear)
                Spacer()
                Button { setLearned(true) } label: {
                    Label("preferences", systemImage: "slider.horizontal.3")
                }.buttonStyle(KiviButton(.quiet, size: .small)).disabled(!conversation.canSwitchChat)
            }.frame(minHeight: welcome ? 26 : 66).overlay {
                if !welcome {
                    Button { setLearned(true) } label: {
                        KiviMascotStage(pose: mascotPose, size: 66, reduceMotion: reduceMotion, look: mascotLook)
                            .kiviBirdHandoff(birdSpace, enabled: !reduceMotion)
                    }.buttonStyle(KiviPressStyle()).disabled(!conversation.canSwitchChat)
                        .accessibilityLabel("your preferences")
                }
            }
        }.padding(.horizontal, 22).padding(.vertical, 14)
    }

    private var landing: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    mascot
                    Text(saved.isEmpty ? "how should Kivi write for you?" : "what would you change?")
                        .font(KiviTheme.greeting(40)).foregroundStyle(KiviTheme.ink)
                        .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    Text(saved.isEmpty ? "Tell me what to change. You’ll see an example before you decide."
                         : "Pick an app and tell me how you’d like to sound.")
                        .font(KiviType.callout).foregroundStyle(KiviTheme.ink.opacity(0.72))
                        .multilineTextAlignment(.center).padding(.top, 10)
                    inputBar.padding(.top, 18)
                    feedback
                    if conversation.draft.isEmpty && !conversation.listening && !conversation.transcribing {
                        let item = "Use a warmer tone in Mail"
                        Button {
                            conversation.draft = item
                            composerCaretRequest = UUID()
                            composerFocused = true
                        } label: {
                            HStack(spacing: 12) {
                                let app = "Mail"
                                if let icon = KiviAppIconCache.shared.icon(for: app) {
                                    Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                                } else {
                                    Image(systemName: "text.quote").foregroundStyle(KiviTheme.green).frame(width: 22)
                                }
                                Text(item).font(KiviType.body).foregroundStyle(KiviTheme.ink.opacity(0.88)).multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "arrow.up.left").foregroundStyle(KiviTheme.muted)
                            }.frame(maxWidth: 440).contentShape(Rectangle())
                        }.buttonStyle(KiviButton(.row)).help("insert example to edit")
                    }
                }.padding(.horizontal, 24).frame(maxWidth: 720)
                    .padding(.bottom, 56).frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
    }


    private var thread: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ZStack(alignment: .bottom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            Spacer(minLength: 0)
                            let anchor = conversation.messages.last(where: { $0.preference != nil })?.id
                            ForEach(conversation.messages) { message in
                                if message.preference == nil {
                                    messageView(message).padding(.top, startsTurn(message) ? KiviSpace.s12 : 0)
                                } else if message.id == anchor, let proposal = conversation.proposal {
                                    kiviBubble(conversation.previewIntroduction).padding(.top, 12)
                                    proposalMessages(proposal).padding(.top, 5).id("active-preview")
                                } else if let past = message.preference, neighbour(message, 1)?.role == "user" {
                                    Text(Self.appList(past.apps) + " · " + past.instructions)
                                        .font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                                        .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                                }
                            }
                            if anchor == nil, let proposal = conversation.proposal {
                                proposalMessages(proposal).padding(.top, 10).id("active-preview")
                            }
                            if conversation.proposal == nil, let preference = conversation.archivedPreference, conversation.archivedPreferenceState == "not saved" {
                                VStack(alignment: .leading, spacing: KiviSpace.s12) {
                                    HStack(spacing: KiviSpace.s8) {
                                        Text(preference.apps.joined(separator: " · ")).foregroundStyle(KiviTheme.ink)
                                        Text(conversation.archivedPreferenceState ?? "not saved").foregroundStyle(KiviTheme.muted)
                                    }.font(KiviType.caption)
                                    Text(preference.instructions).font(KiviType.body).foregroundStyle(KiviTheme.ink)
                                    if conversation.archivedPreferenceState == "not saved" {
                                        HStack {
                                            Button("review") { conversation.reviewArchivedPreference() }.buttonStyle(KiviButton())
                                            discardButton
                                        }.disabled(!conversation.canSwitchChat)
                                    }
                                }.padding(.leading, Self.avatarIndent)
                            }
                            if conversation.busy && !previewRunning {
                                kiviRow {
                                    KiviTypingDots(reduceMotion: reduceMotion)
                                        .padding(.horizontal, 15).padding(.vertical, 13)
                                        .background(Self.bubbleGrey, in: bubble(kivi: true, tail: true))
                                }.padding(.top, KiviSpace.s8)
                                    .accessibilityElement(children: .ignore).accessibilityLabel("Kivi is typing")
                            }
                            if conversation.undoReceipt != nil && conversation.archivedPreferenceState == "saved" && conversation.proposal == nil && !conversation.busy {
                                HStack(spacing: KiviSpace.s12) {
                                    Button("undo") { conversation.undo() }.buttonStyle(KiviChipStyle())

                                }.padding(.leading, Self.avatarIndent)
                                    .disabled(conversation.busy || conversation.listening || conversation.transcribing)
                            }
                            feedback.padding(.leading, Self.avatarIndent)
                            if conversation.proposal == nil && !conversation.busy && !conversation.canRetry { kiviNow.padding(.top, conversation.messages.isEmpty ? 0 : KiviSpace.s12) }
                            Color.clear.frame(height: 1).id("talk-bottom")
                                .background {
                                    GeometryReader { marker in
                                        Color.clear.preference(key: KiviTalkBottomKey.self, value: marker.frame(in: .named("kivi-talk-thread")).maxY)
                                    }
                                }
                        }.frame(maxWidth: Self.column, alignment: .leading).padding(.horizontal, KiviSpace.s40).padding(.top, 12).padding(.bottom, KiviSpace.s16)
                            .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .bottom)
                    }
                    .coordinateSpace(name: "kivi-talk-thread")
                    .accessibilityElement(children: .contain).accessibilityLabel("conversation with Kivi")
                    .onPreferenceChange(KiviTalkBottomKey.self) { bottom in
                        followingLatest = bottom <= viewport.size.height + 80
                    }
                    .onAppear { proxy.scrollTo("talk-bottom", anchor: .bottom) }
                    .onChange(of: scrollRequest) {
                        if awaitingSample { proxy.scrollTo("active-preview", anchor: .center) }
                        else { proxy.scrollTo("talk-bottom", anchor: .bottom) }
                    }
                    .onChange(of: conversation.messages.count) { if followingLatest { proxy.scrollTo("talk-bottom", anchor: .bottom) } }
                    .onChange(of: conversation.proposal?.id) { if followingLatest { proxy.scrollTo("talk-bottom", anchor: .bottom) } }
                    .onChange(of: conversation.previewedSample) { if followingLatest { proxy.scrollTo("talk-bottom", anchor: .bottom) } }
                    .onChange(of: conversation.error) { if followingLatest { proxy.scrollTo("talk-bottom", anchor: .bottom) } }
                    .onChange(of: conversation.notice) { if followingLatest { proxy.scrollTo("talk-bottom", anchor: .bottom) } }
                    .onChange(of: noticed.suggestions.first?.id) { if followingLatest { proxy.scrollTo("talk-bottom", anchor: .bottom) } }
                    if !followingLatest {
                        Button { followingLatest = true; proxy.scrollTo("talk-bottom", anchor: .bottom) } label: {
                            Label("latest message", systemImage: "arrow.down")
                        }.buttonStyle(KiviButton()).padding(.bottom, KiviSpace.s12)
                    }
                }
            }
        }
    }

    // MARK: Kivi speaks first

    /// A detected habit takes priority over generic starters.
    @ViewBuilder private var kiviNow: some View {
        if let suggestion = noticed.suggestions.first {
            VStack(alignment: .leading, spacing: 14) {
                Label("noticed in your edits", systemImage: "eye")
                    .font(KiviType.footnoteStrong).foregroundStyle(KiviTheme.green)
                Text(suggestion.title).font(KiviType.title).foregroundStyle(KiviTheme.ink)
                Text(suggestion.evidence).font(KiviType.body).foregroundStyle(KiviTheme.ink.opacity(0.75))
                if suggestion.kind == .replace {
                    comparison(suggestion.phrase, suggestion.replacement)
                } else {
                    comparison(suggestion.example.original, suggestion.preview)
                    Text(suggestion.allowsEverywhere
                         ? "You also do this elsewhere. Choose where to use it for future dictations outside Literal mode."
                         : "Only for future dictations here, outside Literal mode.")
                        .font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                }
                ViewThatFits(in: .horizontal) {
                    HStack { habitActions(suggestion) }
                    VStack(alignment: .leading) { habitActions(suggestion) }
                }.disabled(conversation.busy || conversation.listening || conversation.transcribing)
            }.padding(20).frame(maxWidth: 600, alignment: .leading)
                .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(KiviTheme.line))
        }
    }

    @ViewBuilder private func habitActions(_ suggestion: KiviHabitSuggestion) -> some View {
        Button(suggestion.action) { answer(suggestion, yes: true) }.buttonStyle(KiviChipStyle(prominent: true))
        if suggestion.allowsEverywhere {
            Button("Use everywhere") { answer(suggestion, yes: true, everywhere: true) }
                .buttonStyle(KiviButton(.quiet))
        }
        Button("no thanks") { answer(suggestion, yes: false) }.buttonStyle(KiviButton(.quiet))
    }

    private static func noticedLine(_ suggestion: KiviHabitSuggestion) -> String {
        suggestion.title + " (" + suggestion.evidence.lowercased() + "). Want me to remember this?"
    }

    private func answer(_ suggestion: KiviHabitSuggestion, yes: Bool, everywhere: Bool = false) {
        let question = Self.noticedLine(suggestion)
        let reply: String
        let you: String
        if yes {
            you = everywhere ? "Use everywhere" : suggestion.action
            noticed.adopt(suggestion, everywhere: everywhere)
            reply = noticed.notice ?? "done 🙌"
        } else {
            you = "no thanks"
            noticed.dismiss(suggestion)
            reply = "no worries, I’ll leave it as it is"
        }
        noticed.notice = nil
        followingLatest = true
        conversation.recordLocalExchange([("assistant", question), ("user", you), ("assistant", reply)])
    }

    // MARK: Bubbles

    static let avatarIndent: CGFloat = 0
    static let column: CGFloat = 760
    /// The kivi bird's own body green (#BBD987), for your bubbles, the send button and the main quick reply.
    static let brightGreen = Color(red: 187/255, green: 217/255, blue: 135/255)
    /// Text on that green: the bird's outline colour (#263A29).
    static let bubbleInk = Color(red: 38/255, green: 58/255, blue: 41/255)
    /// Kivi's bubbles: a soft grey lifted off the background.
    static let bubbleGrey = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.17, alpha: 1)
            : NSColor(white: 0.925, alpha: 1)
    })

    private func bubble(kivi: Bool, tail: Bool) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
    }

    /// A Kivi line on the left; the mascot at the top is Kivi's face, so bubbles carry no avatar.
    private func kiviRow<Content: View>(avatar: Bool = true, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            content()
            Spacer(minLength: 60)
        }
    }

    /// Kivi texts in short bursts: a blank line in its reply starts a new bubble.
    private func kiviBubble(_ text: String, tail: Bool = true) -> some View {
        let parts = text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(Array((parts.isEmpty ? [text] : parts).enumerated()), id: \.offset) { _, part in singleBubble(part) }
        }
    }

    private func singleBubble(_ text: String) -> some View {
        kiviRow {
            Text(text).font(KiviType.body).lineSpacing(3).foregroundStyle(KiviTheme.ink).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Self.bubbleGrey, in: bubble(kivi: true, tail: true))
                .accessibilityLabel("Kivi: " + text)
        }
    }

    private func sendMessage() {
        guard clearingChatID == nil, !awaitingSample, conversation.canSend else { return }
        followingLatest = true; scrollRequest = UUID()
        showSavedInstructions = false; conversation.send(); composerFocused = true
    }

    private func handleEscape() {
        if clearingChatID != nil { dismissClear() }
        else if dataMenu != nil { dataMenu = nil }
        else if removingChange != nil { removingChange = nil }
        else if showLearned { setLearned(false) }
        else if showSavedInstructions { showSavedInstructions = false }
        else if awaitingSample { finishExample() }
        else if conversation.listening || conversation.transcribing { conversation.cancelVoice() }
        else if conversation.busy { conversation.stop() }
        else { composerFocused = false }
    }

    private func announce(_ text: String) {
        guard !text.isEmpty else { return }
        NSAccessibility.post(element: NSApp.mainWindow as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// Opens or closes "your preferences": a quick ease-out in, a slightly quicker one back.
    private func setLearned(_ open: Bool) {
        let animation: Animation = reduceMotion ? KiviMotion.reducedFade : KiviMotion.out(open ? 0.28 : 0.2)
        withAnimation(animation) { showLearned = open }
        if !open { if awaitingSample { exampleFocus = true } else { composerFocused = true } }
    }

    /// Back from "your preferences".
    private var header: some View {
        HStack {
            Button { setLearned(false) } label: {
                Label("back to chat", systemImage: "chevron.left")
            }.buttonStyle(KiviButton(.quiet, size: .small))
            Spacer()
        }.padding(.horizontal, KiviSpace.s24).padding(.top, KiviSpace.s16).padding(.bottom, KiviSpace.s8)
    }

    /// Kivi itself, floating over the top of the chat. Its pose follows the conversation; clicking it shows what Kivi does for you.
    private var mascot: some View {
        Button {
            guard !(conversation.busy || conversation.listening || conversation.transcribing) else { return }
            setLearned(true)
        } label: {
            KiviMascotStage(pose: mascotPose, size: 90, reduceMotion: reduceMotion, look: mascotLook)
                .kiviBirdHandoff(birdSpace, enabled: !reduceMotion)
                .frame(width: 110, height: 104)
            .contentShape(Rectangle())
        }.buttonStyle(KiviPressStyle())
            // A fixed hover box, so the bird's hop can't move the pointer out of it and make it flicker.
            .frame(width: 110, height: 104)
            .contentShape(Rectangle())
            // Kivi's eyes follow the pointer anywhere near it; linger over the bird itself and it has a chai.
            .background(KiviPointerTracker { point in trackPointer(point) }
                .frame(width: Self.lookArea.width, height: Self.lookArea.height))
            .onChange(of: conversation.undoReceipt?.changeID) { _, saved in if saved != nil { flashHeart() } }
            .help("your preferences")
            .accessibilityLabel("kivi: your preferences")
            .padding(.top, KiviSpace.s12)
    }

    /// The pose for what's happening right now, most immediate first.
    private var mascotPose: KiviMascotPose {
        if mascotChai { return .chai }
        if conversation.listening || conversation.transcribing { return .headphones }
        if conversation.busy { return .writing }
        if mascotHeart { return .heart }
        if conversation.error != nil || conversation.previewError != nil { return .confused }
        if conversation.unchangedPreview && conversation.keepsWords { return .idle }
        if conversation.proposal == nil && !noticed.suggestions.isEmpty { return .reading }
        if Self.isLateNight() { return .sleepy }
        return .idle
    }

    private func flashHeart() {
        mascotHeartTask?.cancel(); mascotHeart = true
        mascotHeartTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { mascotHeart = false }
        }
    }

    /// The area around Kivi where its eyes follow the pointer, centred on the mascot button (110 × 104).
    static let lookArea = CGSize(width: 440, height: 280)

    private func trackPointer(_ point: CGPoint?) {
        let area = Self.lookArea
        // The bird's eyes sit about 21 pt above the button's centre.
        let eyes = CGPoint(x: area.width / 2, y: area.height / 2 - 21)
        let button = CGRect(x: (area.width - 110) / 2, y: (area.height - 104) / 2, width: 110, height: 104)
        if let point {
            let dx = point.x - eyes.x, dy = point.y - eyes.y
            let distance = max(hypot(dx, dy), 1)
            let reach = min(distance / 90, 1)
            mascotLook = CGSize(width: dx / distance * reach, height: dy / distance * reach)
        } else {
            mascotLook = .zero
        }
        let hovering = point.map { button.contains($0) } ?? false
        guard hovering != mascotHovered else { return }
        mascotHovered = hovering
        mascotHoverTask?.cancel()
        if hovering {
            // Easter egg: linger on Kivi and it has a chai with you.
            mascotHoverTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled && mascotHovered { mascotChai = true }
            }
        } else { mascotChai = false }
    }

    /// Midnight to 5 a.m.: Kivi is sleepy too.
    static func isLateNight(_ date: Date = Date()) -> Bool {
        let hour = Calendar.current.component(.hour, from: date)
        return hour < 5
    }

    /// One rounded pill, as in messaging apps: the text, then the mic and a round send button inside it.
    private var inputBar: some View {
        let hasText = !conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let voiceActive = conversation.listening || conversation.transcribing
        return VStack(spacing: KiviSpace.s4) {
            HStack(alignment: .bottom, spacing: KiviSpace.s6) {
                if voiceActive {
                    HStack(spacing: KiviSpace.s8) {
                        Circle().fill(conversation.listening ? KiviTheme.danger : KiviTheme.muted).frame(width: 7, height: 7)
                        Text(conversation.listening ? "listening…" : "transcribing on your Mac…")
                            .font(KiviType.body).foregroundStyle(KiviTheme.muted)
                        Spacer(minLength: 0)
                        Button("cancel") { conversation.cancelVoice() }.buttonStyle(KiviButton(.quiet, size: .small))
                    }.frame(minHeight: 32)
                } else {
                    KiviTalkComposer(text: $conversation.draft, focused: Binding(get: { composerFocused }, set: { composerFocused = $0 }), height: $composerHeight, contentID: conversation.chatID, caretToEndRequest: composerCaretRequest, onSend: sendMessage)
                        .frame(height: composerHeight).padding(.vertical, 3)
                        .accessibilityLabel("message to Kivi")
                    if !conversation.busy {
                        Button { conversation.toggleVoice(model.services.dictationViewModel) } label: {
                            Image(systemName: "mic").font(.system(size: 15)).frame(width: 32, height: 32)
                        }.buttonStyle(KiviIconButtonStyle())
                            .help("dictate a message").accessibilityLabel("dictate a message")
                    }
                }
                if conversation.busy {
                    roundButton("stop.fill", label: "stop response", filled: false) { conversation.stop() }
                } else if conversation.listening {
                    roundButton("checkmark", label: "finish recording", filled: true) { conversation.toggleVoice(model.services.dictationViewModel) }
                } else if !voiceActive {
                    roundButton("arrow.up", label: "send message", filled: hasText, action: sendMessage)
                        .disabled(!conversation.canSend || awaitingSample)
                }
            }
            .padding(.leading, KiviSpace.s20).padding(.trailing, KiviSpace.s6).padding(.vertical, welcome ? 12 : 8)
            .background(Self.bubbleGrey, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(composerFocused ? KiviTheme.green.opacity(0.55) : KiviTheme.line))
            if conversation.draft.count > 1800 {
                Text("\(conversation.draft.count)/2000").font(KiviType.caption)
                    .foregroundStyle(conversation.draft.count > 2000 ? KiviTheme.danger : KiviTheme.muted)
                    .accessibilityLabel("\(conversation.draft.count) of 2000 characters")
            }
        }
        .frame(maxWidth: Self.column).padding(.horizontal, KiviSpace.s40).padding(.top, KiviSpace.s8).padding(.bottom, KiviSpace.s20)
    }

    private func roundButton(_ symbol: String, label: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .bold))
                .foregroundStyle(filled ? Self.bubbleInk : KiviTheme.muted)
                .frame(width: 32, height: 32)
                .background(filled ? Self.brightGreen : KiviTheme.muted.opacity(0.18), in: Circle())
                .contentShape(Circle())
        }.buttonStyle(KiviPressStyle()).help(label).accessibilityLabel(label)
            .keyboardShortcut(label == "send message" ? .return : .init("."), modifiers: .command)
            .animation(reduceMotion ? nil : KiviMotion.out(0.15), value: filled)
    }

    @ViewBuilder private var feedback: some View {
        if conversation.error != nil || conversation.notice != nil || conversation.canRetry || conversation.chatError != nil || conversation.recoveredVoiceText != nil {
            VStack(alignment: .leading, spacing: KiviSpace.s8) {
                if let error = conversation.chatError {
                    Text(error).font(KiviType.body).foregroundStyle(KiviTheme.muted)
                    Button("resume saving chats") { conversation.recoverChatHistory() }.buttonStyle(KiviButton(.quiet, size: .small))
                    Text("The unreadable archive will be kept as a local backup.").font(KiviType.caption).foregroundStyle(KiviTheme.muted)
                }
                if let error = conversation.error {
                    Text(error).font(KiviType.body).foregroundStyle(KiviTheme.ink)
                        .fixedSize(horizontal: false, vertical: true).accessibilityLabel("Error: " + error)
                }
                if let notice = conversation.notice {
                    Text(notice).font(KiviType.body).foregroundStyle(KiviTheme.muted)
                }
                if let text = conversation.recoveredVoiceText {
                    Text("unsent spoken text").font(KiviType.captionStrong).foregroundStyle(KiviTheme.muted)
                    Text(text).font(KiviType.body).textSelection(.enabled)
                    HStack(spacing: KiviSpace.s20) {
                        Button("add to draft") { conversation.useRecoveredVoiceText(); composerCaretRequest = UUID(); composerFocused = true }.buttonStyle(KiviButton(.quiet, size: .small))
                        Button("copy") { model.copy(text) }.buttonStyle(KiviButton(.quiet, size: .small))
                        Button("dismiss") { conversation.dismissRecoveredVoiceText() }.buttonStyle(KiviButton(.quiet, size: .small))
                    }
                }
                if conversation.needsFreshTopic {
                    if conversation.draft.isEmpty {
                        Button("start fresh with my last request") {
                            conversation.startFreshTopic(); composerFocused = true
                        }.buttonStyle(KiviChipStyle(prominent: true))
                    } else {
                        Text("Copy and clear your draft to recover the previous request.")
                    }
                } else if conversation.canRetry {
                    HStack(spacing: KiviSpace.s20) {
                        Button("try again") { followingLatest = true; conversation.retry(); composerFocused = true }
                            .buttonStyle(KiviButton(.quiet, size: .small))
                        if conversation.draft.isEmpty {
                            Button("edit request") {
                                conversation.editFailedRequest()
                                composerCaretRequest = UUID(); composerFocused = true
                            }.buttonStyle(KiviButton(.quiet, size: .small))
                        }
                    }
                }
            }.padding(.vertical, KiviSpace.s8)
        }
    }

    private func messageView(_ message: KiviTalkMessage) -> some View {
        let last = endsTurn(message)
        return Group {
            if message.startsNewContext == true {
                Text(message.text).font(KiviType.footnote).foregroundStyle(KiviTheme.muted).frame(maxWidth: .infinity)
            } else if message.role == "user" {
                userBubble(message.text, tail: last)
            } else {
                kiviBubble(message.text, tail: last)
            }
        }
    }

    private func neighbour(_ message: KiviTalkMessage, _ offset: Int) -> KiviTalkMessage? {
        guard let index = conversation.messages.firstIndex(where: { $0.id == message.id }) else { return nil }
        let other = index + offset
        return conversation.messages.indices.contains(other) ? conversation.messages[other] : nil
    }
    private func startsTurn(_ message: KiviTalkMessage) -> Bool {
        guard let previous = neighbour(message, -1) else { return false }
        return previous.role != message.role
    }
    /// The last bubble of a run carries the tail (and Kivi's avatar). A Kivi message followed by a card keeps it too.
    private func endsTurn(_ message: KiviTalkMessage) -> Bool {
        guard let next = neighbour(message, 1) else { return !(message.role == "assistant" && conversation.proposal != nil) }
        return next.role != message.role
    }

    // MARK: Review a style

    private func proposalMessages(_ proposal: KiviTalkProposal) -> some View {
        let results = previewGroups(proposal)
        let current = appRules(proposal)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                if let first = proposal.apps.first { AppGlyph(name: first, size: 22) }
                Text(Self.appList(proposal.apps)).font(KiviType.calloutStrong)
                Spacer()
                if !awaitingSample {
                    Button {
                        withAnimation(reduceMotion ? nil : KiviMotion.out(0.18)) {
                            showExistingRules = false
                            showSavedInstructions.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if showSavedInstructions { Image(systemName: "arrow.left") }
                            Text(showSavedInstructions ? "preview" : "view rule")
                            if !showSavedInstructions { Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)) }
                        }.font(KiviType.footnoteStrong).foregroundStyle(KiviTheme.ink.opacity(0.75))
                    }.buttonStyle(KiviButton(.row, size: .small))
                }
            }
            if awaitingSample {
                exampleEditor
            } else if showSavedInstructions {
                ruleDetail(proposal, current: current)
            } else if !conversation.proposalIsCurrent {
                Text("Your writing settings changed.")
                HStack {
                    Button("refresh preview") { conversation.refreshProposal() }.buttonStyle(KiviChipStyle(prominent: true))
                    discardButton
                }
            } else if previewRunning {
                Text("trying your example…").foregroundStyle(KiviTheme.muted)
            } else {
                if results.isEmpty {
                    Text(conversation.previewError ?? "Preview stopped.").fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(results, id: \.text) { result in
                        if results.count > 1 {
                            Text(Self.appList(result.apps)).font(KiviType.footnoteStrong).foregroundStyle(KiviTheme.green)
                        }
                        if result.text == conversation.sample.trimmingCharacters(in: .whitespacesAndNewlines) {
                            Text(result.text).font(KiviType.callout).lineSpacing(3).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(conversation.keepsWords ? "Wording preserved" : "No change in this example.")
                                .font(KiviType.body).foregroundStyle(KiviTheme.ink.opacity(0.75))
                        } else {
                            comparison(conversation.sample, result.text)
                        }
                    }
                }
                let emphasizeExample = conversation.unchangedPreview && !conversation.keepsWords
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { previewActions(empty: results.isEmpty, emphasizeExample: emphasizeExample) }
                    VStack(alignment: .leading) { previewActions(empty: results.isEmpty, emphasizeExample: emphasizeExample) }
                }
            }
        }.font(KiviType.body).foregroundStyle(KiviTheme.ink)
            .padding(18).frame(maxWidth: 660, alignment: .leading)
            .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 18))
            .disabled(conversation.busy || conversation.listening || conversation.transcribing)
    }

    private func ruleDetail(_ proposal: KiviTalkProposal, current: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(proposal.instructions)
                .font(KiviType.titleRegular).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled).padding(.leading, 14)
                .overlay(alignment: .leading) { Capsule().fill(KiviTheme.green).frame(width: 3) }
            if !current.isEmpty {
                Button {
                    showExistingRules.toggle()
                } label: {
                    Label("existing rules", systemImage: showExistingRules ? "chevron.down" : "chevron.right")
                }.buttonStyle(KiviButton(.quiet, size: .small))
                if showExistingRules {
                    Text(current).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Text("The new rule takes priority.").font(KiviType.footnote)
                }
            }
            KiviCardDivider()
            Label("Styles only. Live dictation stays unchanged.", systemImage: "line.diagonal")
                .font(KiviType.footnote).foregroundStyle(KiviTheme.ink.opacity(0.72))
        }.transition(.opacity)
    }

    private var discardButton: some View {
        Button("discard") { conversation.discardProposal(); composerFocused = true }.buttonStyle(KiviButton(.quiet))
    }

    @ViewBuilder private func previewActions(empty: Bool, emphasizeExample: Bool) -> some View {
        if empty {
            Button("retry") { conversation.preview() }.buttonStyle(KiviChipStyle(prominent: true)).disabled(!canPreview)
        } else {
            Button("save to styles") { conversation.apply() }
                .buttonStyle(KiviChipStyle(prominent: !emphasizeExample)).disabled(!conversation.canApply)
        }
        Button("try my words") {
            exampleDraft = ""; awaitingSample = true; composerFocused = false
            exampleFocus = true; scrollRequest = UUID()
        }.buttonStyle(KiviButton(emphasizeExample ? .primary : .quiet))
        discardButton
    }

    private func comparison(_ before: String, _ after: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(before).foregroundStyle(KiviTheme.ink.opacity(0.68))
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("Before: " + before)
            Image(systemName: "arrow.right").foregroundStyle(KiviTheme.green).accessibilityHidden(true)
            Text(after).foregroundStyle(KiviTheme.ink)
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("After: " + after)
        }.font(KiviType.callout).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    private var exampleEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Try an example on this Mac").font(KiviType.bodyStrong)
            KiviTalkComposer(text: $exampleDraft, focused: $exampleFocus, height: $exampleHeight, isExample: true, onSend: {})
                .frame(height: exampleHeight).padding(10).background(Self.bubbleGrey, in: RoundedRectangle(cornerRadius: 12))
            if exampleDraft.count > 1800 { Text("\(exampleDraft.count)/2000").font(KiviType.caption) }
            HStack {
                Button("preview") {
                    conversation.sample = exampleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    finishExample(); conversation.preview()
                }.buttonStyle(KiviChipStyle(prominent: true))
                    .disabled(exampleDraft.count > 2000 || exampleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("cancel") { finishExample() }.buttonStyle(KiviButton(.quiet))
            }
        }
    }

    private func finishExample() {
        awaitingSample = false; exampleFocus = false; composerFocused = true; scrollRequest = UUID()
    }

    private func userBubble(_ text: String, tail: Bool) -> some View {
        HStack {
            Spacer(minLength: 60)
            Text(text).font(KiviType.body).lineSpacing(3).foregroundStyle(Self.bubbleInk).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Self.brightGreen, in: bubble(kivi: false, tail: tail))
                .accessibilityLabel("You: " + text)
        }
    }

    private var canPreview: Bool {
        let text = conversation.sample.trimmingCharacters(in: .whitespacesAndNewlines)
        return !conversation.busy && !conversation.listening && !conversation.transcribing && !text.isEmpty && text.count <= 2000 && conversation.proposalIsCurrent
    }

    static func appList(_ apps: [String]) -> String {
        switch apps.count {
        case 0: return ""
        case 1: return apps[0]
        default: return apps.dropLast().joined(separator: ", ") + " and " + apps.last!
        }
    }

    private struct PreviewResult {
        var apps: [String]
        let text: String
    }

    private func previewGroups(_ proposal: KiviTalkProposal) -> [PreviewResult] {
        guard conversation.proposalIsCurrent, conversation.previewedSample == conversation.sample else { return [] }
        var results: [PreviewResult] = []
        for app in proposal.apps {
            guard let text = conversation.previews[app] else { continue }
            if let index = results.firstIndex(where: { $0.text == text }) { results[index].apps.append(app) }
            else { results.append(.init(apps: [app], text: text)) }
        }
        return results
    }

    /// App and group rules already active for these apps. Global rules apply everywhere, so they're left out.
    private func appRules(_ proposal: KiviTalkProposal) -> String {
        let config = proposal.before.flatMap { try? JSONDecoder().decode(KiviStyleConfiguration.self, from: $0) } ?? KiviStyleConfiguration()
        return proposal.apps.compactMap { app -> String? in
            var parts: [String] = []
            if let group = config.group(for: app), config.enabled.contains(group.id) || config.enabled.contains("app:" + app),
               !group.rules.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append(group.rules) }
            if let style = config.overrides[app], config.enabled.contains("app:" + app),
               !style.rules.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append(style.rules) }
            return parts.isEmpty ? nil : app + ": " + parts.joined(separator: " ")
        }.joined(separator: "\n")
    }
}


private struct KiviTalkBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}


/// Three dots in a bubble while Kivi is replying.
private struct KiviTypingDots: View {
    var reduceMotion: Bool
    var body: some View {
        if reduceMotion {
            dots(phase: -1)
        } else {
            TimelineView(.animation(minimumInterval: 0.12)) { context in
                dots(phase: Int(context.date.timeIntervalSinceReferenceDate / 0.3) % 3)
            }
        }
    }
    private func dots(phase: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<3) { index in
                Circle().fill(KiviTheme.muted.opacity(phase == index ? 1 : 0.45)).frame(width: 7, height: 7)
                    .offset(y: phase == index ? -2 : 0)
            }
        }.frame(height: 16).animation(.easeInOut(duration: 0.25), value: phase)
    }
}


/// Quick replies as rounded chips, like attachments under a message.
struct KiviChipStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(KiviType.bodyStrong)
            .foregroundStyle(prominent ? KiviTalkPage.bubbleInk : KiviTheme.ink)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(prominent ? KiviTalkPage.brightGreen : (hovered ? KiviTalkPage.bubbleGrey : Color.clear),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(prominent ? Color.clear : KiviTheme.line))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .onHover { hovered = $0 }
            .animation(KiviMotion.hover, value: hovered)
    }
}

/// Plain press feedback for icon-like buttons.
struct KiviPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.94 : 1).opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

enum KiviMascotPose: String, CaseIterable {
    case idle, writing, headphones, reading, confused, heart, wink, sleepy, chai
    var label: String {
        switch self {
        case .idle: "kivi"
        case .writing: "kivi is typing"
        case .headphones: "kivi is listening"
        case .reading: "kivi noticed something"
        case .confused: "kivi is puzzled"
        case .heart: "kivi is happy"
        case .wink: "kivi winks"
        case .sleepy: "kivi is sleepy"
        case .chai: "kivi is having chai"
        }
    }
}

/// Swaps poses with a squash and pop: the old pose squishes away while the new one
/// grows in slightly small and settles with a bounce. Reduced motion keeps only a fade.
struct KiviMascotStage: View {
    var pose: KiviMascotPose
    var size: CGFloat
    var reduceMotion: Bool
    var look: CGSize = .zero
    @State private var squash = false

    var body: some View {
        ZStack {
            KiviMascot(pose: pose, size: size, look: look, reduceMotion: reduceMotion)
                .id(pose)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .scale(scale: 0.78, anchor: .bottom).combined(with: .opacity),
                    removal: .scale(scale: 1.12, anchor: .bottom).combined(with: .opacity)))
        }
        .frame(width: size, height: size)
        .scaleEffect(x: squash ? 1.08 : 1, y: squash ? 0.9 : 1, anchor: .bottom)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.42, bounce: 0.5), value: pose)
        .onChange(of: pose) {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.08)) { squash = true }
            withAnimation(.spring(duration: 0.4, bounce: 0.55).delay(0.08)) { squash = false }
        }
        .accessibilityElement().accessibilityLabel(pose.label)
    }
}

/// One pose of the kivi bird. At rest it has drawn eyes that follow the pointer and blink now and then.
/// Falls back to the plain bird, then to a letter mark, when artwork isn't in the build.
struct KiviMascot: View {
    var pose: KiviMascotPose = .idle
    var size: CGFloat
    var look: CGSize = .zero
    var reduceMotion = false
    @State private var blinking = false

    private static let openImage = NSImage(named: "kivi_mascot_open")
    private static let ink = Color(red: 38/255, green: 58/255, blue: 41/255)

    var body: some View {
        if pose == .idle, let open = Self.openImage {
            Image(nsImage: open).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .overlay { eyes }
                .accessibilityHidden(true)
                .task(id: reduceMotion) { await blinkLoop() }
        } else if let image = Self.image(for: pose) {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: size, height: size).accessibilityHidden(true)
        } else {
            Text("k").font(KiviTheme.greeting(size * 0.55)).foregroundStyle(KiviTheme.green)
                .frame(width: size, height: size)
                .background(KiviTheme.green.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
        }
    }

    /// Eye positions measured on the 198 × 238 artwork: left (70, 78), right (120, 69).
    private var eyes: some View {
        let height = size, width = size * 198 / 238, originX = (size - width) / 2
        let scale = height / 238
        let eyeW = 11 * scale, eyeH = 14 * scale, travel = 4 * scale
        let offset = CGSize(width: look.width * travel, height: look.height * travel * 0.8)
        return ZStack(alignment: .topLeading) {
            ForEach([CGPoint(x: 70, y: 78), CGPoint(x: 120, y: 69)], id: \.x) { center in
                Capsule().fill(Self.ink)
                    .frame(width: eyeW, height: blinking ? max(1.2, eyeH * 0.12) : eyeH)
                    .overlay(alignment: .topTrailing) {
                        Circle().fill(.white.opacity(blinking ? 0 : 0.85)).frame(width: eyeW * 0.36, height: eyeW * 0.36)
                            .offset(x: -eyeW * 0.12, y: eyeH * 0.12)
                    }
                    .position(x: originX + center.x * scale + offset.width, y: center.y * scale + offset.height)
            }
        }
        .frame(width: size, height: size, alignment: .topLeading)
        .animation(.spring(duration: 0.28, bounce: 0.2), value: look)
        .animation(.easeInOut(duration: 0.08), value: blinking)
        .allowsHitTesting(false)
    }

    private func blinkLoop() async {
        guard !reduceMotion else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Double.random(in: 2.8...5.5)))
            if Task.isCancelled { return }
            blinking = true
            try? await Task.sleep(for: .milliseconds(120))
            blinking = false
        }
    }

    static func image(for pose: KiviMascotPose) -> NSImage? {
        if pose != .idle, let image = NSImage(named: "kivi_pose_" + pose.rawValue) { return image }
        return NSImage(named: "kivi_mascot") ?? KiviTheme.image("kivi_mascot")
    }
}


/// Where the pointer is over this area, from a native tracking area (nil once it leaves).
/// SwiftUI's own hover resets when the bird's artwork is swapped; this one doesn't, and it never takes clicks.
struct KiviPointerTracker: NSViewRepresentable {
    var onMove: (CGPoint?) -> Void
    func makeNSView(context: Context) -> TrackingView { TrackingView() }
    func updateNSView(_ view: TrackingView, context: Context) { view.onMove = onMove }
    final class TrackingView: NSView {
        var onMove: ((CGPoint?) -> Void)?
        override var isFlipped: Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
            report(window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) })
        }
        private func report(_ point: CGPoint?) {
            let inside = point.flatMap { bounds.contains($0) ? $0 : nil }
            DispatchQueue.main.async { [weak self] in self?.onMove?(inside) }
        }
        override func mouseEntered(with event: NSEvent) { report(convert(event.locationInWindow, from: nil)) }
        override func mouseMoved(with event: NSEvent) { report(convert(event.locationInWindow, from: nil)) }
        override func mouseExited(with event: NSEvent) { onMove?(nil) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

extension View {
    /// The kivi bird flies between the chat and "your preferences" by sharing one identity in `space`.
    @ViewBuilder func kiviBirdHandoff(_ space: Namespace.ID?, enabled: Bool = true) -> some View {
        if let space, enabled { matchedGeometryEffect(id: "kivi-bird", in: space) } else { self }
    }
}
