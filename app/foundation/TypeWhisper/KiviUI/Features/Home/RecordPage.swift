import SwiftUI

struct RecordPage: View {
    @EnvironmentObject var model: AppModel
    let searchEnabled: Bool

    var body: some View {
        RecordContent(speech: model.speech, history: model.history, searchEnabled: searchEnabled)
            .environmentObject(model)
    }
}
private struct RecordContent: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(UserDefaultsKeys.historyEnabled) private var keepHistory = true
    @State private var showingDeleted = false
    @State private var deletedTakes: [Take] = []
    @State private var deletedLoadFailed = false
    private enum HistoryNavigation { case openDeleted, backToHistory }
    @FocusState private var historyNavigation: HistoryNavigation?
    private var feed: KiviHistoryStore { history }
    let speech: SpeechCapture
    @ObservedObject var history: KiviHistoryStore
    let searchEnabled: Bool
    init(speech: SpeechCapture, history: KiviHistoryStore, searchEnabled: Bool) {
        self.speech = speech
        self.history = history
        self.searchEnabled = searchEnabled
    }
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                PageContent {
                    VStack(alignment: .leading, spacing: KiviSpace.s32) {
                        if KiviTheme.usesIllustratedSummaries {
                            KiviSummaryBanner(subject: "words-today", value: history.summary.todayWords == 0 ? "try dictation" : history.summary.todayWords.formatted(),
                                              caption: history.summary.todayWords == 0 ? "speak and see your words" : (history.summary.todayWords == 1 ? "word today" : "words today"),
                                              bannerAspectRatio: min(6, max(3.8, (geometry.size.width - 100) / 176)), artworkPlacement: .home)
                                .kiviReveal(0)
                            recentTakes.kiviReveal(1)
                        } else {
                        HStack(alignment: .top, spacing: KiviSpace.s48) {
                            VStack(alignment: .leading, spacing: KiviSpace.s48) {
                                KiviWritingPad(speech: speech, writing: model.writing, history: history)
                                recentTakes
                            }.frame(maxWidth: .infinity, alignment: .topLeading)
                            if geometry.size.width > 850 {
                                BirdPanel(history: history).frame(width: 300, height: max(460, geometry.size.height - 212))
                            }
                        }
                        if geometry.size.width <= 850 { BirdPanel(history: history).frame(height: 280) }
                        }
                    }.padding(.top, KiviSpace.s16)
                }
            }
        }
        .onAppear { feed.activate() }
        .onDisappear { feed.deactivate() }
    }
    private var reduceMotion: Bool { model.saved.reduceMotion || systemReduceMotion }
    private let historyHeaderSpacing: CGFloat = 22

    private var recentTakes: some View {
        VStack(alignment: .leading, spacing: historyHeaderSpacing) {
            // Recently deleted swaps in place like a small page: it rises in, the history fades out quickly.
            if showingDeleted {
                deletedHistory.transition(KiviMotion.pageSwap(reduce: reduceMotion))
            } else {
                Group {
                    historyHeader
                    activeHistory
                }.transition(KiviMotion.pageSwap(reduce: reduceMotion))
            }
        }
    }

    private var historyHeader: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s20) {
            if feed.source == nil && feed.search.isEmpty && (!model.padText.isEmpty || !model.previousPads.isEmpty) {
                Button("writing pad") { KiviNavigation.shared.pad() }.buttonStyle(KiviButton(.quiet, size: .small))
            }
            if !feed.sections.isEmpty || !feed.search.isEmpty || feed.source != nil || feed.hasDeletedItems || !keepHistory || model.incognito {
                HStack(spacing: KiviSpace.s8) {
                    KiviHistoryControls(history: feed, searchEnabled: searchEnabled,
                                        heading: feed.sections.first.map { dayTitle($0.id) } ?? "history",
                                        reduceMotion: reduceMotion)
                    Spacer(minLength: 8)
                    KiviRecoveryEntry(dictation: model.services.dictationViewModel)
                    if feed.hasDeletedItems { recentlyDeletedButton.fixedSize() }
                }
            } else {
                KiviRecoveryEntry(dictation: model.services.dictationViewModel)
            }
        }
    }

    private var activeHistory: some View {
        LazyVStack(alignment: .leading, spacing: KiviSpace.s24) {
            if let app = feed.source {
                HStack {
                    Button { feed.clearScope() } label: {
                        HStack { AppGlyph(name: app, size: 16); Text("\(app) · \(feed.period)"); Image(systemName: "xmark") }
                    }.buttonStyle(KiviButton()).accessibilityLabel("clear \(app) filter, \(feed.period)")
                    Spacer()
                    Button("back to insights") { feed.clearScope(); model.page = .insights }.buttonStyle(KiviButton(.quiet))
                }
            }
            if !keepHistory || model.incognito {
                Button(model.incognito ? "history paused · incognito" : "history paused · privacy settings") {
                    model.settingsSection = "privacy & data"; model.page = .settings
                }.buttonStyle(KiviButton())
            }
            if feed.sections.isEmpty && !feed.loading && feed.error == nil &&
                (!feed.search.isEmpty || feed.source != nil) {
                Text("no matching dictations")
            }
            ForEach(feed.sections) { section in
                LazyVStack(alignment: .leading, spacing: 0) {
                    if section.id != feed.sections.first?.id || !feed.search.isEmpty {
                        Text(dayTitle(section.id)).font(KiviType.footnoteStrong).foregroundStyle(KiviTheme.muted)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.bottom, KiviSpace.s8)
                    }
                    ForEach(section.takes) { take in
                        HomeTakeRow(
                            take: take,
                            reduceMotion: reduceMotion
                        ) {
                            model.trash(take)
                        }
                        Rectangle().fill(KiviTheme.line.opacity(0.7)).frame(height: 1)
                    }
                }
            }
            if feed.loading {
                Text("loading…").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
            }
            if feed.error != nil {
                HStack {
                    Text("couldn’t load your history").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                    Button("try again") { feed.reload() }.buttonStyle(KiviButton())
                }
            } else if feed.hasMore && !feed.loading {
                Button("show more") { feed.loadMore() }.buttonStyle(KiviButton(.quiet))
                    .onAppear { feed.loadMore() }
            }
        }
    }
    @State private var historyLinkHovered = false

    private var recentlyDeletedButton: some View {
        historyLink("recently deleted", destination: .openDeleted) {
            loadDeletedHistory()
            withAnimation(reduceMotion ? KiviMotion.reducedFade : KiviMotion.out(0.28)) { showingDeleted = true }
            historyNavigation = .backToHistory
        }
    }

    private func historyLink(_ title: LocalizedStringKey, destination: HistoryNavigation, action: @escaping () -> Void) -> some View {
        Button {
            historyLinkHovered = false
            action()
        } label: {
            HStack(spacing: KiviSpace.s6) {
                if destination == .backToHistory { historyChevron("chevron.left") }
                Text(title).font(KiviType.footnoteStrong)
                if destination == .openDeleted { historyChevron("chevron.right") }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(historyLinkHovered || historyNavigation == destination ? KiviTheme.green : KiviTheme.muted)
        .onHover { historyLinkHovered = $0 }
        .focused($historyNavigation, equals: destination)
        .padding(.trailing, KiviSpace.s12)
    }

    private func historyChevron(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .semibold))
            .accessibilityHidden(true)
    }

    // Recently deleted is the same list in another mode: same header row, row
    // layout and empty-state treatment, so switching changes words, not layout.
    private var deletedHistory: some View {
        VStack(alignment: .leading, spacing: historyHeaderSpacing) {
            HStack(spacing: KiviSpace.s8) {
                HStack(alignment: .firstTextBaseline, spacing: KiviSpace.s8) {
                    Text("recently deleted").font(KiviType.footnoteStrong).foregroundStyle(KiviTheme.muted)
                        .accessibilityAddTraits(.isHeader)
                    Text("restore within 30 days").font(KiviType.caption).foregroundStyle(KiviTheme.muted.opacity(0.7))
                }
                .fixedSize()
                .frame(height: 24)
                Spacer(minLength: 8)
                historyLink("back to history", destination: .backToHistory, action: closeDeletedHistory)
                    .keyboardShortcut(.cancelAction)
                    .fixedSize()
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                if deletedLoadFailed {
                    HStack {
                        Text("couldn’t load deleted dictations.").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                        Button("try again") { loadDeletedHistory() }.buttonStyle(KiviButton())
                    }
                } else if deletedTakes.isEmpty {
                    Text("nothing deleted in the last 30 days.")
                        .font(KiviType.body).foregroundStyle(KiviTheme.muted).padding(.vertical, KiviSpace.s24)
                }
                ForEach(deletedTakes) { take in
                    HomeTakeRow(
                        take: take,
                        reduceMotion: reduceMotion,
                        restore: { restoreTake(take) },
                        delete: {}
                    )
                    Rectangle().fill(KiviTheme.line.opacity(0.7)).frame(height: 1)
                }
            }
        }
    }

    private func closeDeletedHistory() {
        withAnimation(reduceMotion ? KiviMotion.reducedFade : KiviMotion.out(0.2)) { showingDeleted = false }
        deletedTakes = []
        historyNavigation = .openDeleted
    }

    private func loadDeletedHistory() {
        do {
            deletedTakes = try feed.recentlyDeleted()
            deletedLoadFailed = false
        } catch {
            deletedTakes = []
            deletedLoadFailed = true
        }
    }

    private func restoreTake(_ take: Take) {
        do {
            try feed.restore(take)
            withAnimation(reduceMotion ? nil : KiviMotion.out(0.22)) { deletedTakes.removeAll { $0.id == take.id } }
            model.notify("take restored")
        } catch {
            model.notify("couldn’t restore the take.")
            loadDeletedHistory()
        }
    }

    private func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "today" }
        if Calendar.current.isDateInYesterday(date) { return "yesterday" }
        return date.formatted(.dateTime.day().month(.wide).year())
    }

 }
private struct HomeTakeRow: View {
    @EnvironmentObject var model: AppModel
    let take: Take
    let reduceMotion: Bool
    /// Set for takes in recently deleted: the row offers restore instead of copy/delete.
    var restore: (() -> Void)? = nil
    let delete: () -> Void
    private var isDeleted: Bool { restore != nil }
    private enum ActionFocus { case copy, trash, restore }
    @FocusState private var actionFocus: ActionFocus?
    @State private var expanded = false
    @State private var copyFeedbackID: UUID?
    @State private var hovered = false
    @State private var fullHeight: CGFloat = 0
    @State private var collapsedHeight: CGFloat = 0
    private var transcript: some View {
        Text(take.text).font(KiviType.callout).foregroundStyle(KiviTheme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    var body: some View {
        HStack(alignment: .top, spacing: KiviSpace.s16) {
            Button { model.selectedTake = take } label: {
                AppGlyph(name: take.source, size: 20).frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(isDeleted)
            .help(take.source)
            .accessibilityLabel(isDeleted ? Text(take.source) : Text("open take from \(take.source)"))
            VStack(alignment: .leading, spacing: KiviSpace.s12) {
                // The preview owns the collapsed layout; the full text keeps one
                // stable layout throughout the reveal. Animating lineLimit itself
                // can draw the full text outside the row's intermediate bounds.
                Button { if !isDeleted { model.selectedTake = take } } label: {
                    transcript.lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { collapsedHeight = $0 }
                        .hidden().accessibilityHidden(true)
                        .frame(height: collapsedHeight > 0 ? (expanded ? max(fullHeight, collapsedHeight) : collapsedHeight) : nil, alignment: .top)
                        .overlay(alignment: .topLeading) {
                            transcript.lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                                .allowsHitTesting(false)
                        }
                        .clipped()
                        // Bound hit testing to the visible preview, not the hidden
                        // full-text height. Selectable text remains in take details.
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(take.text)
                .disabled(isDeleted)
                .accessibilityHint("open take")
                .onKeyPress(keys: ["c"], phases: .down) { press in guard press.modifiers == .command else { return .ignored }; copyTake(); return .handled }
                if fullHeight > collapsedHeight + 1 {
                    Button(expanded ? "show less" : "show more") {
                        setExpanded(!expanded)
                    }.buttonStyle(.plain).font(KiviType.captionStrong).foregroundStyle(KiviTheme.green)
                        .accessibilityValue(expanded ? "expanded" : "collapsed")
                        .onExitCommand { setExpanded(false) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isDeleted {
                Text("\(take.source) · \(timeLabel)").lineLimit(1)
                    .font(KiviType.caption).foregroundStyle(KiviTheme.muted)
                    .monospacedDigit()
                    .frame(height: 24)
            }
            rowActions.frame(height: 24)
        }
        .padding(.horizontal, KiviSpace.s12).padding(.vertical, KiviSpace.s16)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(hovered ? KiviTheme.green.opacity(0.035) : .clear)
                .animation(KiviMotion.hover, value: hovered)
                .contentShape(Rectangle())
                .onTapGesture { if !isDeleted { model.selectedTake = take } }
        }
        .task(id: copyFeedbackID) {
            guard copyFeedbackID != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) }
            catch { return }
            guard !Task.isCancelled else { return }
            copyFeedbackID = nil
        }
        .onHover { hovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text("copy take")) { copyTake() }
        .accessibilityActions {
            if let restore {
                Button("restore take", action: restore)
            } else {
                Button("delete take") { delete() }
            }
        }
    }
    // Deleted takes come from different days, so they carry the day as well.
    private var timeLabel: String {
        isDeleted && !Calendar.current.isDateInToday(take.date)
            ? take.date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
            : take.date.formatted(date: .omitted, time: .shortened)
    }
    @ViewBuilder
    private var rowActions: some View {
        if let restore {
            Button("restore", action: restore).buttonStyle(KiviButton(size: .small))
                .focused($actionFocus, equals: .restore)
                .accessibilityLabel("restore take from \(take.source)")
        } else {
            HStack(spacing: KiviSpace.s12) {
                IconButton(icon: copyFeedbackID == nil ? "square.on.square" : "checkmark", label: copyFeedbackID == nil ? "copy take" : "copied") { copyTake() }
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .animation(reduceMotion ? nil : KiviMotion.out(0.2), value: copyFeedbackID)
                    .focused($actionFocus, equals: .copy)
                IconButton(icon: "trash", label: "delete take", hoverColor: KiviTheme.danger, action: delete)
                    .focused($actionFocus, equals: .trash)
            }
        }
    }

    private func copyTake() {
        if model.copy(take.text) { copyFeedbackID = UUID() }
    }
    private func setExpanded(_ value: Bool) {
        withAnimation(reduceMotion ? nil : KiviMotion.out(0.2)) { expanded = value }
    }
}
private struct KiviLeadingReveal: Shape {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width * progress, height: rect.height))
    }
}
private struct KiviWritingPad: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var speech: SpeechCapture
    @ObservedObject var writing: KiviDraftStore
    @ObservedObject var history: KiviHistoryStore
    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s12) {
            writingPad
            if let error = speech.error { Text(error).font(KiviType.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }
    }
    private var writingPad: some View {
        VStack(spacing: 0) {
            if speech.isRecording {
                VStack(alignment: .leading, spacing: KiviSpace.s16) {
                    HStack { Circle().fill(KiviTheme.green).frame(width: 6, height: 6); Text("listening on your Mac").font(KiviTheme.mono(11)).foregroundStyle(KiviTheme.green); Spacer(); Button("cancel") { model.cancelRecording() }.buttonStyle(.plain).foregroundStyle(KiviTheme.muted) }
                    Text(speech.transcript.isEmpty ? "go on. we're listening." : speech.transcript).font(KiviType.titleRegular).frame(maxWidth: .infinity, minHeight: 73, alignment: .topLeading)
                }.padding(KiviSpace.s20).frame(height: 146)
            } else {
                KiviTextEditor(text: $writing.text, fontSize: 20).lineSpacing(10).padding(.horizontal, KiviSpace.s20).padding(.vertical, KiviSpace.s20).frame(height: 146).accessibilityLabel("Writing area")
            }
            Rectangle().fill(KiviTheme.line).frame(height: 1)
            HStack(spacing: KiviSpace.s6) {
                if speech.isRecording { KiviLiveMeter(meter: speech.meter, reduceMotion: model.saved.reduceMotion).frame(width: 80, height: 20) }
                else if let take = history.recent.first {
                    AppGlyph(name: take.source, size: 16)
                    Text(take.source.lowercased()).font(KiviType.footnote)
                    Text("·").foregroundStyle(KiviTheme.muted)
                    Text(take.date, format: .dateTime.hour().minute()).font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                }
                Spacer(minLength: 8)
                Button { model.toggleRecording() } label: {
                    HStack(spacing: KiviSpace.s6) {
                        if speech.isRecording { Image(systemName: "stop.fill").font(.system(size: 9)); Text("finish take") }
                        else if speech.isBusy { Text("finishing take…") }
                        else {
                            Text("press")
                            Text(model.services.dictationViewModel.hybridHotkeyLabel.isEmpty ? "set shortcut" : model.services.dictationViewModel.hybridHotkeyLabel).font(KiviType.caption).padding(.horizontal, KiviSpace.s6).padding(.vertical, KiviSpace.s2).background(KiviTheme.line, in: RoundedRectangle(cornerRadius: 4))
                            Text("anywhere to talk")
                        }
                    }.font(KiviType.caption).foregroundStyle(speech.isRecording ? KiviTheme.green : KiviTheme.muted)
                }.buttonStyle(.plain).help("Click to record, or use your configured dictation shortcut.").accessibilityLabel(speech.isRecording ? "stop recording" : "start recording")
            }.padding(.horizontal, KiviSpace.s16).frame(height: 45)
            if let message = speech.feedbackMessage {
                Rectangle().fill(KiviTheme.line).frame(height: 1)
                if model.services.dictationViewModel.isInsertionRecoveryFeedback && !speech.isNoSpeechFeedback {
                    KiviInsertionRecoveryNotice(shortcut: model.services.dictationViewModel.insertionRecoveryShortcut,
                                                copy: { model.services.dictationViewModel.performActionFeedbackAction() })
                        .padding(KiviSpace.s20).onHover { model.services.dictationViewModel.setActionFeedbackHovered($0) }
                } else if speech.isNoSpeechFeedback {
                    KiviNoSpeechNotice(model: model.services.dictationViewModel)
                        .padding(KiviSpace.s20).onHover { model.services.dictationViewModel.setActionFeedbackHovered($0) }
                } else {
                    HStack(alignment: .top, spacing: KiviSpace.s12) {
                    Image(systemName: model.services.dictationViewModel.actionFeedbackIcon ?? "info.circle").foregroundStyle(KiviTheme.green)
                    Text(message).font(KiviType.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if let title = speech.feedbackActionTitle {
                        Button(title) { model.services.dictationViewModel.performActionFeedbackAction() }.buttonStyle(KiviButton())
                    }
                }.padding(KiviSpace.s16).onHover { model.services.dictationViewModel.setActionFeedbackHovered($0) }
                }
            }
        }.background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(KiviTheme.line))
        .contextMenu {
            Button("hey kivi…") { model.openEditor() }
            Button("clean up & save") { model.processDraft() }.disabled(model.draft.isEmpty)
            Button("copy") { model.copy(model.draft) }.disabled(model.draft.isEmpty)
            Toggle("literal text", isOn: $model.saved.literal).onChange(of: model.saved.literal) { model.persist() }
            Button("clear writing pad") { model.draft = "" }
            Button("try a sample") { model.draft = "Um, quick update: the design is ready. Please send the review by Thursday." }
        }
    }
}
private struct KiviLiveMeter: View {
    @ObservedObject var meter: KiviAudioMeter
    var reduceMotion: Bool
    var body: some View { Waveform(level: meter.level, reduceMotion: reduceMotion) }
}

struct BirdPanel: View {
    @ObservedObject var history: KiviHistoryStore
    @Environment(\.colorScheme) private var colorScheme
    private var artworkName: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if colorScheme == .light { return hour < 10 ? "bird-panel-L1-dawn-terraces" : "bird-panel-L4-golden-hour-savanna" }
        return hour >= 18 || hour < 5 ? "bird-panel-D6-night-hanami" : "bird-panel-D4-golden-hour-savanna"
    }
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                if let artwork = KiviTheme.image(artworkName) {
                    Image(nsImage: artwork).resizable().interpolation(.none).scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped()
                }
                VStack(alignment: .leading, spacing: KiviSpace.s6) {
                    Text("\(history.summary.todayWords)").font(KiviTheme.mono(22)).foregroundStyle(KiviTheme.ink.opacity(0.75))
                    Text("words took flight today").font(KiviType.bodyStrong).foregroundStyle(KiviTheme.ink.opacity(0.84))
                }.padding(KiviSpace.s20)
            }.clipShape(RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(KiviTheme.line))
        }
    }
}
struct Waveform: View {
    var level: Double
    var reduceMotion = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.10, paused: reduceMotion || systemReduceMotion)) { timeline in
            HStack(spacing: KiviSpace.s4) {
                ForEach(0..<16, id: \.self) { i in
                    let phase = timeline.date.timeIntervalSinceReferenceDate * 6 + Double(i) * 0.8
                    Capsule().fill(KiviTheme.green).frame(width: 3, height: max(3, CGFloat((sin(phase) * 0.5 + 0.5) * max(0.12, level) * 22)))
                }
            }.frame(height: 24)
        }
    }
}

/// A stable pair for one elapsed hour; navigation and the refresh button share it.
struct KiviGreetingCycle {
    private var pair: [(String, String, String)]
    private var position = 0
    private var startedAt: Date
    var current: (String, String, String) { pair[position] }

    init(now: Date = Date(), calendar: Calendar = .current) {
        startedAt = now
        let hour = calendar.component(.hour, from: now)
        let timeGreeting = hour >= 22 || hour < 5
            ? ("still up? he's", "listening.", "")
            : ("midday.", "words", "flowing?")
        let pool = [
            timeGreeting,
            ("a little", "less typing.", "more you."),
            ("your next", "good idea", "starts here."),
            ("a thought worth keeping.", "say it.", ""),
            ("less time", "typing.", "more time doing."),
            ("a little room to", "think out loud.", ""),
            ("start anywhere.", "say what’s", "on your mind.")
        ]
        let first = Int(floor(now.timeIntervalSince1970 / 3600)).quotientAndRemainder(dividingBy: pool.count).remainder
        let index = (first + pool.count) % pool.count
        pair = [pool[index], pool[(index + 1) % pool.count]]
    }

    mutating func advance(now: Date = Date(), calendar: Calendar = .current) {
        if now.timeIntervalSince(startedAt) >= 3600 || now < startedAt {
            self = KiviGreetingCycle(now: now, calendar: calendar)
        } else {
            position = 1 - position
        }
    }
}

struct KiviScratchPage: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("writing pad").font(KiviType.headline)
                    Spacer()
                    if !model.previousPads.isEmpty {
                        Button("switch draft") {
                            if !model.padText.isEmpty { model.previousPads.append(model.padText) }
                            model.padText = model.previousPads.removeFirst()
                        }.buttonStyle(KiviButton())
                    }
                }
                KiviTextEditor(text: $model.padText).frame(maxHeight: .infinity)
                    .background(KiviEscapeCapture(enabled: true) { KiviNavigation.shared.back() })
                HStack {
                    Button("done") { KiviNavigation.shared.back() }.buttonStyle(KiviButton(.quiet)).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("copy") { model.copy(model.padText) }.buttonStyle(KiviButton(primary: true)).disabled(model.padText.isEmpty)
                }
            }.padding(28).frame(maxWidth: 900).background(KiviTheme.panel).foregroundStyle(KiviTheme.ink)
    }
}
