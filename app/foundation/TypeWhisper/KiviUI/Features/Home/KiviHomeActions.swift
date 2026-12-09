import SwiftUI

/// Session-only recovery: each unresolved take keeps its own text, even if History is off.
/// Indicator expiry and subsequent dictations deliberately do not change this queue.
struct KiviPendingRecovery {
    struct Item: Identifiable, Equatable {
        let id: UUID
        let text: String
    }
    private(set) var items: [Item] = []

    mutating func add(id: UUID, text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !items.contains(where: { $0.id == id }) else { return }
        items.append(Item(id: id, text: text))
    }

    mutating func resolve(_ id: UUID) { items.removeAll { $0.id == id } }
}

struct KiviPendingRecoveryBar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var dictation: DictationViewModel

    var body: some View {
        if let item = dictation.pendingInsertionRecovery.items.first {
            HStack(spacing: KiviSpace.s16) {
                Image(systemName: "doc.on.clipboard").foregroundStyle(KiviTheme.green)
                VStack(alignment: .leading, spacing: KiviSpace.s4) {
                    Text(dictation.pendingInsertionRecovery.items.count == 1
                         ? "your text is ready"
                         : "\(dictation.pendingInsertionRecovery.items.count) takes ready to copy")
                        .font(KiviType.bodyStrong)
                    Text(item.text).font(KiviType.footnote).foregroundStyle(KiviTheme.muted).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button("copy") {
                    if dictation.copyPendingInsertionRecovery(item.id) {
                        model.notify("copied — paste with ⌘V")
                    } else { model.notify("couldn’t copy — please try again") }
                }.buttonStyle(KiviButton(primary: true))
                Button("dismiss") { dictation.dismissPendingInsertionRecovery(item.id) }
                    .buttonStyle(KiviButton(.quiet))
                    .help("Dismiss this recovery reminder. Saved history is unchanged.")
            }
            .padding(.horizontal, KiviSpace.s20).padding(.vertical, KiviSpace.s12)
            .foregroundStyle(KiviTheme.ink)
            .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(KiviTheme.line))
            .padding(.horizontal, KiviSpace.s16).padding(.bottom, KiviSpace.s12)
            .accessibilityElement(children: .contain)
        }
    }
}

