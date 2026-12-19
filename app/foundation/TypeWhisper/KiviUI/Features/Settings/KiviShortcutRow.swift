import SwiftUI

struct KiviShortcutRow: View {
    @ObservedObject private var dictation = DictationViewModel.shared
    let slot: HotkeySlotType
    let title: String
    let subtitle: String
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s8) {
            HStack(spacing: KiviSpace.s16) {
                VStack(alignment: .leading, spacing: KiviSpace.s6) {
                    Text(title).font(KiviType.callout)
                    Text(subtitle).font(KiviType.caption).foregroundStyle(KiviTheme.muted)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: KiviSpace.s6) {
                    ForEach(dictation.hotkeys(for: slot), id: \.self) { hotkey in
                        HotkeyRecorderView(label: HotkeyService.displayName(for: hotkey), title: title, presentation: .kivi,
                            onRecord: { save($0, replacing: hotkey) },
                            onClear: { dictation.removeHotkey(hotkey, for: slot); error = nil }, hotkey: hotkey)
                    }
                    HotkeyRecorderView(label: "", title: title, presentation: .kivi,
                        onRecord: { save($0, replacing: nil) }, onClear: {})
                }
            }
            if let error { Text(error).font(KiviType.caption).foregroundStyle(.red) }
        }.padding(KiviSpace.s20)
    }

    private func save(_ key: UnifiedHotkey, replacing previous: UnifiedHotkey?) {
        if let conflict = dictation.isHotkeyAssigned(key, excluding: slot) {
            let names: [HotkeySlotType: String] = [.kiviEdit: "edit", .hybrid: "Kivi key", .pushToTalk: "hold to dictate", .toggle: "toggle recording", .promptPalette: "prompt palette", .recentTranscriptions: "recent takes", .copyLastTranscription: "copy latest take", .pasteLastTranscription: "paste latest take", .recorderToggle: "audio recorder", .undoLastDictation: "undo last dictation", .restoreRawTranscript: "restore original transcript"]
            error = "\(HotkeyService.displayName(for: key)) already controls \(names[conflict] ?? conflict.rawValue). Choose another key for \(title)."
            return
        }
        guard
              ServiceContainer.shared.hotkeyService.isHotkeyAssignedToWorkflow(key, excludingWorkflowId: nil) == nil else {
            error = "A workflow already uses this key. Choose another key for \(title)."
            return
        }
        guard !dictation.hotkeys(for: slot).contains(where: { $0 != previous && $0.conflicts(with: key) }) else {
            error = "this action already has that shortcut."
            return
        }
        if let previous { dictation.replaceHotkey(previous, with: key, for: slot) }
        else { dictation.addHotkey(key, for: slot) }
        error = nil
    }
}
