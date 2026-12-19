import SwiftUI
import AppKit
import AVFoundation
import TypeWhisperPluginSDK

@MainActor final class KiviRecoveryWindow {
    static let shared = KiviRecoveryWindow()
    func show(recordingID: String? = nil) {
        let recovery = DictationRecoveryViewModel.shared
        recovery.refreshRecoveries()
        let unfinished = recovery.recoveries.first { !DictationRecoveryAudioStore.isRecentSuccessfulRecording($0.url) }
        if let recordingID = recordingID ?? unfinished?.id, !recovery.isProcessing,
           recovery.recoveries.contains(where: { $0.id == recordingID }) {
            recovery.selectedRecoveryID = recordingID
        }
        KiviNavigation.shared.push(.recovery, "recovery") { KiviRecoveryView() }
    }
}

struct KiviRecoveryView: View {
    @ObservedObject private var workspace = AppModel.shared
    @ObservedObject private var recovery = DictationRecoveryViewModel.shared
    @ObservedObject private var dictation = DictationViewModel.shared
    @State private var showOptions = false
    @State private var showRecordings = false
    @State private var showMore = false
    init() {
        // An older result must never cover a newly interrupted recording.
        _showMore = State(initialValue: DictationRecoveryViewModel.shared.hasRecovery ||
            !DictationViewModel.shared.pendingInsertionRecovery.items.isEmpty)
    }
    @State private var copyStatus: String?
    @State private var player: AVAudioPlayer?
    @State private var playbackError: String?
    @State private var pendingDiscard: DictationRecoveryViewModel.RecoveryItem?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KiviSpace.s24) {
                if let text = recovery.recoveredText, !showMore, !recovery.isProcessing {
                    Text("your words are ready").font(KiviTheme.serif(30))
                    Button("copy text") {
                        copyStatus = workspace.copy(text) ? "copied · paste it where you want to use it" : "couldn’t copy · try again"
                    }.buttonStyle(KiviButton(primary: true))
                    Text(text).font(KiviType.body).textSelection(.enabled)
                    Button("back to home") { workspace.page = .record }.buttonStyle(KiviButton())
                    if recovery.hasRecovery || !dictation.pendingInsertionRecovery.items.isEmpty {
                        Button("see other recordings and text") { showMore = true; copyStatus = nil }
                            .buttonStyle(KiviButton(.quiet))
                    }
                } else {
                    if !dictation.pendingInsertionRecovery.items.isEmpty { pendingWords }
                    if let recording = recovery.selectedRecovery {
                        recordingControls(recording)
                    } else if dictation.pendingInsertionRecovery.items.isEmpty {
                        Text(recovery.isRecoveryStorageDisabled ? "recording recovery is off" : "nothing to recover")
                            .font(KiviTheme.serif(30))
                        Button("back to home") { workspace.page = .record }.buttonStyle(KiviButton())
                    }
                    if showMore, recovery.recoveredText != nil, !recovery.isProcessing {
                        Button("show previous text") { stopPlayback(); showMore = false }.buttonStyle(KiviButton(.quiet))
                    }
                }
            }.padding(KiviSpace.s32).frame(maxWidth: 840, alignment: .leading).frame(maxWidth: .infinity)
        }.foregroundStyle(KiviTheme.ink).background(KiviTheme.background)
            .background(KiviEscapeCapture(enabled: pendingDiscard == nil) {
                if showRecordings { showRecordings = false }
                else if showOptions { showOptions = false }
                else { KiviNavigation.shared.back() }
            })
            .safeAreaInset(edge: .bottom) {
                if let copyStatus {
                    Text(copyStatus).font(KiviType.bodyStrong).foregroundStyle(KiviTheme.ink)
                        .padding(KiviSpace.s12).frame(maxWidth: .infinity).background(KiviTheme.panel)
                }
            }
            .task(id: player.map(ObjectIdentifier.init)) {
                guard let audio = player else { return }
                while audio.isPlaying {
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                }
                if player === audio { player = nil }
            }
            .onAppear { recovery.refreshRecoveries() }
            .onDisappear { stopPlayback(); copyStatus = nil }
            .onChange(of: recovery.lastSavedHistoryRecordID) { _, _ in
                showMore = false
                showOptions = false
                copyStatus = nil
            }
            .onChange(of: recovery.selectedRecoveryID) { _, _ in stopPlayback(); playbackError = nil; showRecordings = false }
            .kiviInline(item: $pendingDiscard) { take in
                VStack(alignment: .leading, spacing: KiviSpace.s20) {
                    Text("delete this recording?").font(KiviType.display)
                    Text(recovery.friendlyName(for: take)).font(KiviType.body).textSelection(.enabled)
                    Text("you won’t be able to get this recording back.").font(KiviType.body).foregroundStyle(KiviTheme.muted)
                    HStack {
                        Button("cancel") { pendingDiscard = nil }.buttonStyle(KiviButton(.quiet)).keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("delete recording", role: .destructive) { stopPlayback(); recovery.discardRecovery(take); pendingDiscard = nil }.buttonStyle(KiviButton(.destructive))
                    }
                }.padding(KiviSpace.s32).frame(width: 450).foregroundStyle(KiviTheme.ink).background(KiviTheme.panel)
            }
    }
    @ViewBuilder
    private func recordingControls(_ recording: DictationRecoveryViewModel.RecoveryItem) -> some View {
        Text("turn your recording into text").font(KiviTheme.serif(30))
        HStack {
            Text(recovery.friendlyName(for: recording)).font(KiviType.titleRegular)
            Spacer()
            if recovery.recoveries.count > 1 {
                Button(showRecordings ? "close list" : "choose another recording") {
                    stopPlayback()
                    showRecordings.toggle()
                }.buttonStyle(KiviButton(.quiet, size: .small)).disabled(recovery.isProcessing)
            }
        }
        if showRecordings && recovery.recoveries.count > 1 {
            ForEach(recovery.recoveries) { item in
                Button {
                    recovery.selectedRecoveryID = item.id
                    showRecordings = false
                } label: {
                    HStack {
                        Text(recovery.friendlyName(for: item))
                        Spacer()
                        if recording.id == item.id { Image(systemName: "checkmark") }
                    }.frame(maxWidth: .infinity)
                }.buttonStyle(KiviButton()).accessibilityAddTraits(recording.id == item.id ? .isSelected : [])
            }
        } else if recovery.isProcessing {
            HStack { ProgressView().controlSize(.small); Text("getting your words…") }
        } else {
            if let message = playbackError ?? recording.friendlyError {
                Text(message).font(KiviType.body).foregroundStyle(KiviTheme.ink)
            }
            let engine = recovery.resolvedEngine
            let provider = engine?.providerId
            let local = provider.flatMap { PluginManager.shared?.loadedTranscriptionPlugin(for: $0)?.manifest.resolvedHosting } == .local
            if !recovery.canTranscribe || engine == nil {
                Text("To get the text, choose another service below. You can still listen here.")
            } else if !local, let engine {
                Text("This sends your recording to " + engine.providerDisplayName + ". To keep it on this Mac, choose a local service in more options.")
                    .font(KiviType.body).foregroundStyle(KiviTheme.muted)
            }
            HStack(spacing: KiviSpace.s12) {
                if let engine, let provider, recovery.canTranscribe {
                    Button(local ? "get text" : "send to " + engine.providerDisplayName) {
                        stopPlayback()
                        playbackError = nil
                        copyStatus = nil
                        showOptions = false
                        recovery.transcribe(expectedProvider: provider)
                    }.buttonStyle(KiviButton(primary: true))
                }
                Button(player == nil ? "listen" : "stop listening") {
                    if player == nil { play() } else { stopPlayback() }
                }.buttonStyle(KiviButton())
                Spacer()
                Button(showOptions ? "fewer options" : "more options") { showOptions.toggle() }
                    .buttonStyle(KiviButton(.quiet, size: .small))
            }
            if showOptions || !recovery.canTranscribe || engine == nil {
                KiviRecoveryChoice(title: "turn speech into text with", selection: $recovery.selectedEngine,
                    options: [(nil, "my usual service")] + recovery.availableEngines
                        .filter { recovery.canUseForTranscription($0) }
                        .map { ($0.providerId as String?, $0.providerDisplayName) })
                if let engine, engine.transcriptionModels.count > 1 {
                    KiviRecoveryChoice(title: "version", selection: $recovery.selectedModel,
                        options: [(nil, "automatic")] + engine.transcriptionModels.map { ($0.id as String?, $0.displayName) })
                }
                if !recovery.canTranscribe {
                    Button("set up speech recognition") { workspace.openAdvanced("models") }.buttonStyle(KiviButton())
                }
                if showOptions {
                    Button("delete recording…") { stopPlayback(); pendingDiscard = recording }
                        .buttonStyle(KiviButton(.quiet))
                }
            }
        }
    }

    private var pendingWords: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s12) {
            Text("did these words appear?").font(KiviTheme.serif(23))
            Text("If the words are missing, copy and paste them before you quit Kivi.")
                .font(KiviType.body).foregroundStyle(KiviTheme.muted)
            ForEach(dictation.pendingInsertionRecovery.items) { item in
                VStack(alignment: .leading, spacing: KiviSpace.s8) {
                    if let destination = item.destination { Text(destination).font(KiviType.bodyStrong) }
                    Text(item.text).font(KiviType.callout).textSelection(.enabled)
                    HStack {
                        Button("copy text") {
                            copyStatus = dictation.copyPendingInsertionRecovery(item.id)
                                ? "copied · check the destination, then paste with ⌘V if needed"
                                : "couldn’t copy · try again"
                        }.buttonStyle(KiviButton(primary: true))
                        Button("already there") {
                            dictation.dismissPendingInsertionRecovery(item.id)
                            copyStatus = nil
                        }.buttonStyle(KiviButton(.quiet))
                            .help("Remove this reminder. Saved history is unchanged.")
                    }
                }
                .padding(KiviSpace.s16).frame(maxWidth: .infinity, alignment: .leading)
                .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func stopPlayback() {
        player?.stop()
        player = nil
    }

    private func play() {
        guard let url = recovery.recoveryURL else { return }
        do {
            let audio = try AVAudioPlayer(contentsOf: url)
            guard audio.play() else { playbackError = "couldn’t play this recording"; return }
            player = audio
            playbackError = nil
        }
        catch { playbackError = "Kivi couldn’t play this recording. You can still try getting the text." }
    }
}

private struct KiviRecoveryChoice: View {
    let title: String
    @Binding var selection: String?
    let options: [(String?, String)]
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s8) {
            Text(title).font(KiviType.caption).foregroundStyle(KiviTheme.muted)
            Button { isOpen.toggle() } label: {
                HStack {
                    Text(options.first(where: { $0.0 == selection })?.1 ?? "choose a \(title)")
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.down")
                }.frame(maxWidth: .infinity)
            }
            .buttonStyle(KiviButton())
            .accessibilityLabel(title)
            .popover(isPresented: $isOpen) {
                ScrollView {
                    VStack(alignment: .leading, spacing: KiviSpace.s6) {
                        ForEach(options.indices, id: \.self) { index in
                            Button {
                                selection = options[index].0
                                isOpen = false
                            } label: {
                                HStack {
                                    Text(options[index].1)
                                    Spacer()
                                    if selection == options[index].0 { Image(systemName: "checkmark") }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(KiviButton())
                            .accessibilityAddTraits(selection == options[index].0 ? .isSelected : [])
                        }
                    }.padding(KiviSpace.s16)
                }
                .frame(width: 420, height: min(320, CGFloat(options.count * 48 + 28)))
                .foregroundStyle(KiviTheme.ink).background(KiviTheme.panel)
                .onExitCommand { isOpen = false }
            }
        }
    }
}
