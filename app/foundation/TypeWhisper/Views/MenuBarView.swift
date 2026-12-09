import SwiftUI
import Combine
import TypeWhisperPluginSDK

/// Observe only menu-relevant changes, not audio levels or partial transcripts.
@MainActor
private final class MenuBarState: ObservableObject {
    @Published var dictationState = DictationViewModel.shared.state
    @Published var canDictate = DictationViewModel.shared.canDictate
    @Published var hasRecoverableRecording = ServiceContainer.shared.audioRecordingService.latestRecoveryRecordingURL != nil
    @Published var dictationHotkeysPaused = ServiceContainer.shared.hotkeyService.dictationHotkeysPaused
    @Published var hotkeyLabelsVersion = 0
    private var cancellables = Set<AnyCancellable>()

    func refreshAvailability() { canDictate = DictationViewModel.shared.canDictate }

    init() {
        let services = ServiceContainer.shared
        DictationViewModel.shared.$state.removeDuplicates()
            .receive(on: DispatchQueue.main).assign(to: &$dictationState)
        services.modelManagerService.objectWillChange
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.canDictate = DictationViewModel.shared.canDictate }
            .store(in: &cancellables)
        services.audioRecordingService.$recoverableRecordingURL.map { $0 != nil }
            .removeDuplicates().receive(on: DispatchQueue.main).assign(to: &$hasRecoverableRecording)
        services.hotkeyService.$dictationHotkeysPaused.removeDuplicates()
            .receive(on: DispatchQueue.main).assign(to: &$dictationHotkeysPaused)
        DictationViewModel.shared.$hotkeyLabelsVersion
            .receive(on: DispatchQueue.main).assign(to: &$hotkeyLabelsVersion)
    }
}

/// Match ordinary dictation availability, including automatic model restoration
/// and its existing recovery fallback. In-memory model loading is not setup.
enum KiviMenuDictationAction: Equatable {
    case start, stop, busy, unavailable
    init(state: DictationViewModel.State, canDictate: Bool) {
        switch state {
        case .recording: self = .stop
        case .processing, .inserting, .promptSelection, .promptProcessing: self = .busy
        default: self = canDictate ? .start : .unavailable
        }
    }
}

@MainActor
enum MenuBarActionDispatcher {
    /// Settings is active when these specialist selection actions are clicked.
    /// Restore the prior app and verify activation before reading its selection.
    static func performInLastExternalApplication(_ action: @escaping @MainActor @Sendable () -> Void) {
        guard let target = ActivationSourceTracker.shared.lastExternalApplication, !target.isTerminated else {
            AppModel.shared.notify("Select text in another app first.")
            return
        }
        target.activate(options: [])
        Task { @MainActor in
            for _ in 0..<10 {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier {
                    action()
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            AppModel.shared.notify("Couldn’t return to the selected app. Try again.")
        }
    }

    static func performAfterMenuDismissal(
        _ action: @escaping @MainActor @Sendable () -> Void
    ) {
        RunLoop.main.perform(inModes: [.default]) {
            Task { @MainActor in
                action()
            }
        }
    }
}

private struct PluginCommandButton: View {
    let pluginId: String
    let command: PluginCommandDescriptor
    @ObservedObject var pluginManager: PluginManager

    var body: some View {
        Button {
            pluginManager.performPluginCommand(pluginId: pluginId, commandId: command.id)
        } label: {
            if let systemImageName = command.systemImageName {
                Label {
                    Text(verbatim: command.title)
                } icon: {
                    Image(systemName: systemImageName)
                }
            } else {
                Text(verbatim: command.title)
            }
        }
        .disabled(!command.isEnabled)
    }
}

struct PluginAppCommands: Commands {
    @ObservedObject var pluginManager: PluginManager

    var body: some Commands {
        CommandMenu(String(localized: "Integrations")) {
            let contributions = pluginManager.userInterfaceContributions.filter {
                !$0.appMenuCommands.isEmpty || !$0.primaryMenuBarCommands.isEmpty
            }
            if contributions.isEmpty {
                Button(String(localized: "No Integration Commands")) {}
                    .disabled(true)
            } else {
                ForEach(contributions, id: \.pluginId) { contribution in
                    Menu {
                        ForEach(contribution.appMenuCommands + contribution.primaryMenuBarCommands.filter { primary in
                            !contribution.appMenuCommands.contains(where: { $0.id == primary.id })
                        }) { command in
                            PluginCommandButton(
                                pluginId: contribution.pluginId,
                                command: command,
                                pluginManager: pluginManager
                            )
                        }
                    } label: {
                        Text(verbatim: contribution.pluginName)
                    }
                }
            }
        }
    }
}

/// The menu bar icon opens a standard macOS menu: it is system space used for
/// one-second commands. Kivi's own look lives in its windows (see AGENTS.md).
struct MenuBarView: View {
    @Environment(\.openWindow) private var openWindow
    @StateObject private var status = MenuBarState()
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var devices = ServiceContainer.shared.audioDeviceService
    @ObservedObject private var history = ServiceContainer.shared.historyService
    @ObservedObject private var recent = ServiceContainer.shared.recentTranscriptionStore

    private var dictationAction: KiviMenuDictationAction {
        KiviMenuDictationAction(state: status.dictationState, canDictate: status.canDictate)
    }

    private var statusLine: String {
        switch dictationAction {
        case .stop: return "Listening…"
        case .busy: return "Processing…"
        case .unavailable: return "Dictation unavailable"
        case .start:
            if case .error = status.dictationState { return "Needs attention" }
            if status.dictationHotkeysPaused { return "Ready · shortcuts paused" }
            return "Ready · \(shortcutHint)"
        }
    }

    private var shortcutHint: String {
        _ = status.hotkeyLabelsVersion
        let dictation = DictationViewModel.shared
        if let key = dictation.hotkeys(for: .hybrid).first {
            return "Hold \(HotkeyService.displayName(for: key)) or tap to dictate"
        }
        if let key = dictation.hotkeys(for: .pushToTalk).first {
            return "Hold \(HotkeyService.displayName(for: key)) to dictate"
        }
        if let key = dictation.hotkeys(for: .toggle).first {
            return "Press \(HotkeyService.displayName(for: key)) to dictate"
        }
        return "no dictation shortcut set"
    }

    private var lastTranscript: String? {
        let text = recent.latestEntry(historyRecords: history.recentRecords)?.finalText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        guard let text, !text.isEmpty else { return nil }
        return text.count > 34 ? "“\(text.prefix(34).trimmingCharacters(in: .whitespaces))…”" : "“\(text)”"
    }

    private var microphone: Binding<String> {
        Binding(get: { devices.selectedDeviceUID ?? "" },
                set: { devices.selectedDeviceUID = $0.isEmpty ? nil : $0 })
    }

    var body: some View {
        Text(statusLine)
        if dictationAction == .stop {
            Button("Stop Dictation") { MenuBarActionDispatcher.performAfterMenuDismissal { DictationViewModel.shared.kiviToggleRecording() } }
        } else if dictationAction == .unavailable {
            Button("Set Up Dictation…") { openKivi(section: "advanced tools") }
        } else if status.dictationHotkeysPaused || shortcutHint == "no dictation shortcut set" {
            Button("Set Dictation Shortcut…") { openKivi(section: "shortcuts") }
        }
        Divider()
        Button("Paste Last Transcript") {
            MenuBarActionDispatcher.performAfterMenuDismissal { DictationViewModel.shared.pasteLastTranscription() }
        }.disabled(lastTranscript == nil)
        if let lastTranscript {
            Text(lastTranscript)
        }
        if status.hasRecoverableRecording {
            Button("Recover Last Recording…") {
                MenuBarActionDispatcher.performAfterMenuDismissal { KiviRecoveryWindow.shared.show() }
            }
        }
        Divider()
        Menu("Microphone") {
            Picker("Microphone", selection: microphone) {
                Text("System Default").tag("")
                ForEach(devices.inputDevices) { device in
                    Text(device.name).tag(device.uid)
                }
                if let uid = devices.selectedDeviceUID, !devices.inputDevices.contains(where: { $0.uid == uid }) {
                    Text("\(devices.disconnectedDeviceName ?? "Selected microphone") (disconnected)").tag(uid)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        Divider()
        Button("Open Kivi") { openKivi() }
        Button("Settings…") { openKivi(section: "general") }.keyboardShortcut(",")
        Divider()
        Button("Quit Kivi") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
            .onAppear { ManagedAppWindowOpener.shared.openWindow = openWindow }
    }

    private func openKivi(section: String? = nil) {
        MenuBarActionDispatcher.performAfterMenuDismissal {
            if let section {
                model.settingsSection = section
                model.page = .settings
            } else {
                model.page = .record
            }
            ManagedAppWindowOpener.shared.open(id: "settings")
        }
    }
}
