import SwiftUI

/// Session-only recovery: each unresolved take keeps its own text, even if History is off.
/// Indicator expiry and subsequent dictations deliberately do not change this queue.
struct KiviPendingRecovery {
    struct Item: Identifiable, Equatable {
        let id: UUID
        let text: String
        var destination: String? = nil
    }
    private(set) var items: [Item] = []

    mutating func add(id: UUID, text: String, destination: String? = nil) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !items.contains(where: { $0.id == id }) else { return }
        items.append(Item(id: id, text: text, destination: destination))
    }

    mutating func resolve(_ id: UUID) { items.removeAll { $0.id == id } }
}

enum KiviUnfinishedTake: Equatable {
    case text(KiviPendingRecovery.Item)
    case recording(String)

    static func first(in queue: KiviPendingRecovery, recordings: [DictationRecoveryViewModel.RecoveryItem]) -> Self? {
        if let item = queue.items.first { return .text(item) }
        return recordings.first {
            !$0.isProcessing && !DictationRecoveryAudioStore.isRecentSuccessfulRecording($0.url)
        }.map { .recording($0.id) }
    }
}

/// Successful takes are retained for manual retries, never as Home reminders.
struct KiviRecoveryEntry: View {
    @ObservedObject var dictation: DictationViewModel
    @ObservedObject private var recovery = DictationRecoveryViewModel.shared

    var body: some View {
        if let take = KiviUnfinishedTake.first(in: dictation.pendingInsertionRecovery, recordings: recovery.recoveries) {
            switch take {
            case .text:
                Button("review text") { KiviRecoveryWindow.shared.show() }
                    .buttonStyle(KiviButton(.quiet, size: .small))
            case .recording(let id):
                Button("recover recording") { KiviRecoveryWindow.shared.show(recordingID: id) }
                    .buttonStyle(KiviButton(.quiet, size: .small))
                    .disabled(recovery.isProcessing)
            }
        }
    }
}
