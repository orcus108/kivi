import SwiftUI
import AVFoundation

@MainActor enum KiviPractice {
    static var key: String? {
        DictationViewModel.shared.hotkeys(for: .hybrid).first.map { HotkeyService.displayName(for: $0) }
    }
    static var instruction: String {
        let vm = DictationViewModel.shared
        if ServiceContainer.shared.hotkeyService.dictationHotkeysPaused { return "Dictation keys are paused." }
        if let key { return "Hold \(key) and say a sentence. Release to finish." }
        if let hold = vm.hotkeys(for: .pushToTalk).first { return "Hold \(HotkeyService.displayName(for: hold)) and say a sentence." }
        if let toggle = vm.hotkeys(for: .toggle).first { return "Press \(HotkeyService.displayName(for: toggle)) to start and again to finish." }
        return "Set a dictation key to practice with your voice."
    }
}

/// A small, offline demonstration. Keep the original visible even when no rule applies.
enum KiviPracticePreview {
    static func shorter(_ text: String) -> String {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = source
        for (pattern, replacement) in [
            (#"(?i)^(?:(?:um+|uh+|basically|so basically|i just wanted to say that)[, ]+\s*)+"#, ""),
            (#"(?i)\bin order to\b"#, "to"),
            (#"(?i)\bat this point in time\b"#, "now"),
            (#"(?i)\bdue to the fact that\b"#, "because"),
            (#"(?i)\bon a daily basis\b"#, "daily")
        ] {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        guard !result.isEmpty, result != source else { return source }
        return result.prefix(1).uppercased() + result.dropFirst()
    }
}

struct WelcomePreview: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var speech = AppModel.shared.speech
    @State private var text = ""
    @State private var preview: String?
    @State private var captureID: UUID?
    @State private var status: String?
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @FocusState private var focused: Bool
    private static let example = "Basically, I finished the report in order to share it with Priya."
    private var needsPermission: Bool { microphone != .authorized || !model.bridge.hasAccessibility }
    private var source: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KiviSpace.s16) {
                HStack {
                    if let bird = KiviTheme.image("onboarding-sitting") {
                        Image(nsImage: bird).resizable().scaledToFit().frame(height: 66).accessibilityHidden(true)
                    }
                    Spacer()
                    Button(captureID == nil ? "done" : "cancel recording") {
                        if captureID == nil { model.showWelcome = false } else { cancelCapture() }
                    }.buttonStyle(KiviButton(.quiet)).keyboardShortcut(.cancelAction)
                }
                Text("what did you do today?").font(KiviTheme.greeting(36))
                Text("Choose Speak, then say a sentence. You can also type here.").font(KiviType.body)
                KiviTextEditor(text: $text, prompt: Self.example)
                    .focused($focused).padding(14).frame(height: 104)
                    .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(focused ? KiviTheme.green : KiviTheme.line))
                    .accessibilityLabel("practice sentence")
                    .disabled(captureID != nil)
                    .onChange(of: text) { _, _ in preview = nil; status = nil }
                HStack {
                    if captureID != nil {
                        Button(speech.isRecording ? "finish speaking" : "working…") {
                            model.services.dictationViewModel.kiviStopTalkCapture()
                        }.buttonStyle(KiviButton(primary: true)).disabled(!speech.isRecording)
                    } else {
                        Button("speak") { startCapture() }.buttonStyle(KiviButton(primary: true))
                            .disabled(microphone == .denied || microphone == .restricted)
                        if source.isEmpty {
                            Button("use example") { text = Self.example }
                                .buttonStyle(KiviButton())
                        } else {
                            Button("copy text") { copy(text) }.buttonStyle(KiviButton())
                        }
                        Spacer()
                        if needsPermission {
                            Button("allow access") { open(.permissions) }.buttonStyle(KiviButton(.quiet))
                        }
                    }
                }
                if let status { Text(status).font(KiviType.bodyStrong) }
                if captureID == nil {
                    if let preview {
                        Text("shorter version").font(KiviType.bodyStrong)
                        Text(preview).font(KiviType.callout).textSelection(.enabled)
                        Button("copy shorter version") { copy(preview) }.buttonStyle(KiviButton())
                    } else if !source.isEmpty && KiviPracticePreview.shorter(source) != source {
                        Button("make it shorter") {
                            status = nil
                            preview = KiviPracticePreview.shorter(source)
                        }.buttonStyle(KiviButton(.quiet))
                    }
                    Divider()
                    Text("Speak in any app").font(KiviTheme.serif(25))
                    Text("Click where you want to write. " + KiviPractice.instruction).font(KiviType.body)
                    Button("change shortcut") { open(.keyboardShortcuts) }.buttonStyle(KiviButton(.quiet))
                }
            }
            .frame(width: 540, alignment: .leading).padding(.vertical, KiviSpace.s32)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(KiviTheme.ink).background(KiviTheme.background.ignoresSafeArea())
        .onAppear { focused = true }
        .onDisappear { cancelCapture() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        }
    }

    private func startCapture() {
        let id = UUID()
        captureID = id
        status = nil
        let started = model.services.dictationViewModel.kiviStartTalkCapture(id: id) { result in
            guard captureID == id else { return }
            captureID = nil
            microphone = AVCaptureDevice.authorizationStatus(for: .audio)
            switch result {
            case .success(let spoken): text = source.isEmpty ? spoken : text + " " + spoken
            case .failure(let error):
                if !(error is CancellationError) { status = error.localizedDescription }
            }
        }
        if !started {
            captureID = nil
            status = "Finish your current dictation first, or type a sentence here."
        }
    }

    private func cancelCapture() {
        guard let id = captureID else { return }
        captureID = nil
        model.services.dictationViewModel.kiviCancelTalkCapture(id: id)
    }

    private func copy(_ value: String) {
        status = model.copy(value) ? "copied" : "couldn’t copy · try again"
    }

    private func open(_ section: KiviSettingsSection) {
        model.settingsSection = section.rawValue
        model.page = .settings
        model.showWelcome = false
    }
}
