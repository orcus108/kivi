import SwiftUI
import AppKit
import Combine

struct KiviNoSpeechNotice: View {
    @ObservedObject var model: DictationViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false
    @State private var hoveredTitle: String?

    var body: some View {
        HStack(spacing: 10) {
            if model.isInsertionRecoveryFeedback {
                Image(systemName: "checkmark").foregroundStyle(KiviTheme.green)
            } else {
                HStack(spacing: 2) {
                    ForEach(0..<5) { index in
                        Capsule().frame(width: 2, height: settled ? 2 : CGFloat([5, 11, 16, 9, 5][index]))
                    }
                }
                .foregroundStyle(KiviTheme.muted)
                .frame(height: 18)
                .onAppear {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.45)) { settled = true }
                }
            }
            Text(model.actionFeedbackMessage ?? "").foregroundStyle(KiviTheme.ink)
            if let title = model.actionFeedbackActionTitle {
                action(title, icon: model.canRetryNoSpeech ? "arrow.clockwise" : "doc.on.doc") {
                    model.performActionFeedbackAction()
                }
                .help(model.canRetryNoSpeech ? "Transcribe this saved recording again" : "Copy recovered text")
            }
            if model.showMicSettings {
                action("Mic settings", icon: "mic", perform: model.openMicrophoneSettings)
            }
        }
        .font(KiviTheme.body(14))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title).underline(hoveredTitle == title)
            }
            .foregroundStyle(KiviTheme.green)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredTitle = $0 ? title : nil }
    }
}

struct KiviInsertionRecoveryNotice: View {
    let shortcut: String?
    var copy: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s12) {
            Text("your text is ready").font(KiviType.headline).foregroundStyle(KiviTheme.green)
            if let shortcut {
                (Text("press ").foregroundColor(KiviTheme.muted)
                 + Text(shortcut).foregroundColor(KiviTheme.ink)
                 + Text(" to paste").foregroundColor(KiviTheme.muted))
                    .font(KiviType.callout)
            } else {
                Button("copy your text", action: copy).buttonStyle(KiviButton(primary: true))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor final class KiviAdvancedWindow {
    static let shared = KiviAdvancedWindow()
    func show(_ section: String) {
        if section == "recovery" { KiviRecoveryWindow.shared.show(); return }
        let mapping: [String: SettingsTab] = ["general": .general, "appearance": .appearance, "dictionary": .dictionary, "shortcuts": .snippets, "models": .integrations, "microphone": .dictation, "hotkeys": .hotkeys, "recovery": .dictationRecovery, "files": .fileTranscription, "recorder": .recorder, "workflows": .workflows, "privacy": .advanced]
        let target = mapping[section] ?? .general
        KiviNavigation.shared.push(.advanced, "advanced tools") {
            SettingsView(initialTab: target).tint(KiviTheme.green)
        }
        // Reassert the destination after the opening click/menu event completes.
        DispatchQueue.main.async { SettingsNavigationCoordinator.shared.navigate(to: target) }
    }
}

struct KiviSelectionEditorView: View {
    @ObservedObject var editor: IntentSelectionEditor
    @State private var copied = false
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                workspace.frame(minHeight: geometry.size.height)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var workspace: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s16) {
            HStack {
                Text("edit text").font(KiviTheme.serif(35))
                Spacer()
            }
            HStack(alignment: .top, spacing: KiviSpace.s16) {
                column("original", text: $editor.source, prompt: "Paste text to edit", locked: editor.inputLocked || editor.isCaptured)
                if editor.hasBasePreview {
                    column("preview", text: $editor.result, prompt: "Review your wording here", locked: editor.inputLocked || !editor.hasBasePreview)
                }
            }
            if let correction = editor.correction, editor.hasCurrentPreview {
                Button("remember spelling  ·  " + correction.heard + " → " + correction.spelling) { editor.rememberSpelling() }
                    .buttonStyle(KiviButton(.quiet, size: .small))
            }
            HStack {
                KiviField(title: "Make it shorter, or replace Tuesday with Friday", text: $editor.instruction)
                    .disabled(editor.inputLocked).onSubmit { editor.rewrite() }
                if editor.listening {
                    Button("finish") { editor.finishVoice() }.buttonStyle(KiviButton(primary: true))
                } else {
                    Button("say a change") { editor.voice() }
                        .buttonStyle(KiviButton()).disabled(editor.inputLocked)
                }
                Button("make changes") { editor.rewrite() }
                    .buttonStyle(KiviButton(primary: !editor.hasCurrentPreview)).disabled(!editor.canGenerate)
            }
            Text(editor.message).font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                .textSelection(.enabled).frame(minHeight: 36, alignment: .topLeading)
            HStack {
                if editor.busy || editor.listening {
                    Button("cancel") { editor.cancel() }.buttonStyle(KiviButton(.quiet)).disabled(editor.isMutating)
                }
                if !editor.hasBasePreview && !editor.canUndo {
                    if !editor.source.isEmpty {
                        Button("copy original") { AppModel.shared.copy(editor.originalForCopy) }.buttonStyle(KiviButton(.quiet))
                    }
                } else {
                    Button("copy original") { AppModel.shared.copy(editor.originalForCopy) }.buttonStyle(KiviButton()).disabled(editor.source.isEmpty)
                    Spacer()
                    if editor.canUndo { Button("undo") { editor.undo() }.buttonStyle(KiviButton()) }
                    Button(copied ? "copied" : ("copy text")) { copied = AppModel.shared.copy(editor.result) }
                        .buttonStyle(KiviButton(primary: !editor.hasTarget)).disabled(!editor.hasCurrentPreview)
                    if editor.hasTarget {
                        Button("apply") { editor.apply() }
                            .buttonStyle(KiviButton(primary: true)).disabled(!editor.canApply)
                    } else {
                        Button("keep writing") {
                            let model = AppModel.shared
                            if !model.padText.isEmpty && model.padText != editor.result { model.previousPads.append(model.padText) }
                            model.padText = editor.result
                            KiviNavigation.shared.pad()
                        }.buttonStyle(KiviButton()).disabled(!editor.hasCurrentPreview)
                    }
                }
            }
        }.padding(KiviSpace.s32).frame(maxWidth: 1080, maxHeight: .infinity).background(KiviBackground())
            .foregroundStyle(KiviTheme.ink)
            .background(KiviEscapeCapture(enabled: !editor.isMutating) {
                if editor.busy || editor.listening { editor.cancel() }
                else { editor.dismiss() }
            })
            .onDisappear { editor.leaveWorkspace() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
                if (event.object as? NSWindow)?.identifier?.rawValue == "kivi-main" { editor.leaveWorkspace() }
            }
            .onChange(of: editor.result) { _, _ in copied = false }
    }

    private func column(_ title: String, text: Binding<String>, prompt: String, locked: Bool) -> some View {
        VStack(alignment: .leading, spacing: KiviSpace.s8) {
            Text(title).font(KiviTheme.mono(11)).frame(height: 18).foregroundStyle(title == "preview" ? KiviTheme.green : KiviTheme.muted)
            KiviTextEditor(text: text, prompt: prompt).accessibilityLabel(title).padding(KiviSpace.s12).frame(minHeight: 125)
                .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(title == "preview" ? KiviTheme.green.opacity(0.25) : KiviTheme.line))
                .disabled(locked)
        }
    }
}
