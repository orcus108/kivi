import SwiftUI
import AppKit
import AVFoundation

@MainActor final class KiviRecoveryWindow {
    static let shared = KiviRecoveryWindow()
    private var window: NSWindow?
    func show() {
        if window == nil {
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 620), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            panel.title = "Kivi · recording recovery"
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: KiviRecoveryView())
            panel.minSize = NSSize(width: 620, height: 480)
            panel.center()
            window = panel
        }
        DictationRecoveryViewModel.shared.refreshRecoveries()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct KiviRecoveryView: View {
    @ObservedObject private var workspace = AppModel.shared
    @ObservedObject private var recovery = DictationRecoveryViewModel.shared
    @State private var player: AVAudioPlayer?
    @State private var playbackError: String?
    @State private var pendingDiscard: DictationRecoveryViewModel.RecoveryItem?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KiviSpace.s24) {
                Text("pick up where you left off").font(KiviTheme.serif(30))
                Text("cancelled and interrupted recordings stay here. listen to a take, then recover its words. recovered words appear here for you to copy. history follows your existing settings.")
                    .font(KiviType.body).foregroundStyle(KiviTheme.muted)
                if recovery.recoveries.isEmpty {
                    Label(recovery.isRecoveryStorageDisabled ? "recording recovery is turned off" : "no recordings to recover", systemImage: "waveform")
                        .font(KiviType.titleRegular).padding(.vertical, KiviSpace.s24)
                } else {
                    KiviRecoveryChoice(title: "recording", selection: $recovery.selectedRecoveryID,
                                       options: recovery.recoveries.map { ($0.id as String?, $0.fileName) })
                        .disabled(recovery.isProcessing)
                    HStack(spacing: KiviSpace.s12) {
                        Button("listen") { play() }.buttonStyle(KiviButton())
                        Button("stop playback") { player?.stop() }.buttonStyle(KiviButton())
                        Spacer()
                        Button("discard…") { pendingDiscard = recovery.selectedRecovery }.buttonStyle(KiviButton(.quiet))
                    }.disabled(recovery.isProcessing)
                    KiviRecoveryChoice(title: "speech engine", selection: $recovery.selectedEngine,
                                       options: [(nil, "use my current engine")] + recovery.availableEngines
                                        .filter { recovery.canUseForTranscription($0) }
                                        .map { ($0.providerId as String?, $0.providerDisplayName) })
                        .disabled(recovery.isProcessing)
                    if let engine = recovery.resolvedEngine, engine.transcriptionModels.count > 1 {
                        KiviRecoveryChoice(title: "model", selection: $recovery.selectedModel,
                                           options: [(nil, "default model")] + engine.transcriptionModels.map { ($0.id as String?, $0.displayName) })
                            .disabled(recovery.isProcessing)
                    }
                    Text("uses your selected engine and existing language settings. a cloud engine sends this recording to its provider.")
                        .font(KiviType.caption).foregroundStyle(KiviTheme.muted)
                    if !recovery.canTranscribe && !recovery.isProcessing {
                        Text("this engine is not ready. choose a configured engine above, or prepare it in Settings → speech engine.")
                            .font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                    }
                    HStack {
                        if recovery.isProcessing { ProgressView().controlSize(.small); Text("recovering your words…").font(KiviType.body) }
                        Spacer()
                        Button("try transcription again") { player?.stop(); recovery.transcribe() }
                            .buttonStyle(KiviButton(primary: true)).disabled(!recovery.canTranscribe)
                    }
                }
                if let error = recovery.errorMessage ?? playbackError {
                    Text(error).font(KiviType.body).foregroundStyle(.red).textSelection(.enabled)
                }
                if let text = recovery.recoveredText {
                    Divider()
                    Text("recovered words").font(KiviTheme.serif(23))
                    if let name = recovery.lastSavedRecoveryFileName { Text(name).font(KiviType.caption).foregroundStyle(KiviTheme.muted) }
                    Text(text).font(KiviType.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Button("copy") { AppModel.shared.copy(text) }.buttonStyle(KiviButton(primary: true))
                        Button("open takes") {
                            AppModel.shared.history.search = ""
                            AppModel.shared.history.source = nil
                            AppModel.shared.history.period = "all time"
                            AppModel.shared.history.kind = "all"
                            AppModel.shared.page = .record
                            ManagedAppWindowOpener.shared.open(id: "settings")
                        }.buttonStyle(KiviButton())
                    }
                }
            }.padding(KiviSpace.s32).frame(maxWidth: .infinity, alignment: .leading)
        }.foregroundStyle(KiviTheme.ink).background(KiviTheme.background)
            .preferredColorScheme(workspace.saved.appearance == "system" ? nil : workspace.saved.appearance == "light" ? .light : .dark)
            .onAppear { recovery.refreshRecoveries() }
            .onDisappear { player?.stop() }
            .onChange(of: recovery.selectedRecoveryID) { _, _ in player?.stop(); playbackError = nil }
            .sheet(item: $pendingDiscard) { take in
                VStack(alignment: .leading, spacing: KiviSpace.s20) {
                    Text("discard this recording?").font(KiviType.display)
                    Text(take.fileName).font(KiviType.body).textSelection(.enabled)
                    Text("this removes the saved audio from recovery. it cannot be undone.").font(KiviType.body).foregroundStyle(KiviTheme.muted)
                    HStack {
                        Button("cancel") { pendingDiscard = nil }.buttonStyle(KiviButton(.quiet)).keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("discard recording", role: .destructive) { player?.stop(); recovery.discardRecovery(take); pendingDiscard = nil }.buttonStyle(KiviButton())
                    }
                }.padding(KiviSpace.s32).frame(width: 450).foregroundStyle(KiviTheme.ink).background(KiviTheme.panel)
            }
    }
    private func play() {
        guard let url = recovery.recoveryURL else { return }
        do { player?.stop(); player = try AVAudioPlayer(contentsOf: url); player?.play(); playbackError = nil }
        catch { playbackError = "could not play this recording: \(error.localizedDescription)" }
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
