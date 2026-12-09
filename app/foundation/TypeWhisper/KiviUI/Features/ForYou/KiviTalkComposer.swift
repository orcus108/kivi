import SwiftUI
import AppKit

/// Placeholder and input share NSTextView's font, container and glyph layout.
/// This avoids aligning a SwiftUI Text baseline with an unrelated native caret.
struct KiviTalkComposer: NSViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    @Binding var height: CGFloat
    var contentID: UUID? = nil
    var caretToEndRequest: UUID? = nil
    var isExample = false
    var onSend: () -> Void
    @Environment(\.isEnabled) private var enabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ComposerScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        let editor = ComposerTextView(frame: .zero)
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 4
        editor.textContainerInset = NSSize(width: 0, height: 4)
        editor.font = NSFont(name: "Matter-Regular", size: isExample ? 15 : 14) ?? .systemFont(ofSize: isExample ? 15 : 14)
        editor.textColor = NSColor(KiviTheme.ink)
        editor.insertionPointColor = NSColor(KiviTheme.ink)
        editor.typingAttributes = [.font: NSFont(name: "Matter-Regular", size: isExample ? 15 : 14) ?? .systemFont(ofSize: isExample ? 15 : 14), .foregroundColor: NSColor(KiviTheme.ink)]
        editor.delegate = context.coordinator
        editor.setAccessibilityLabel(isExample ? "before: example dictation" : "message to Kivi")
        editor.setAccessibilityHelp(isExample ? "Type something you might say, then press Return to see the result." : "Press Return to send. Shift-Return starts a new line.")
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scroll.documentView as? ComposerTextView else { return }
        editor.isEditable = enabled
        editor.isExample = isExample
        editor.onSend = onSend
        editor.onHeightChange = { value in
            guard abs(context.coordinator.parent.height - value) > 0.5 else { return }
            context.coordinator.parent.height = value
        }
        editor.textColor = NSColor(KiviTheme.ink)
        editor.insertionPointColor = NSColor(KiviTheme.ink)
        context.coordinator.updateText(editor)
        if !editor.hasMarkedText() {
            editor.typingAttributes = [.font: NSFont(name: "Matter-Regular", size: isExample ? 15 : 14) ?? .systemFont(ofSize: isExample ? 15 : 14), .foregroundColor: NSColor(KiviTheme.ink)]
        }
        editor.needsDisplay = true
        editor.reportHeight()
        if !focused && editor.window?.firstResponder === editor { editor.window?.makeFirstResponder(nil) }
        if focused && enabled && editor.window?.firstResponder !== editor {
            DispatchQueue.main.async { [weak editor] in
                guard context.coordinator.parent.focused, let editor, editor.isEditable, let window = editor.window else { return }
                window.makeFirstResponder(editor)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: KiviTalkComposer
        init(_ parent: KiviTalkComposer) { self.parent = parent }
        private var lastCaretToEndRequest: UUID?
        private var lastContentID: UUID?

        func updateText(_ editor: ComposerTextView) {
            let text = parent.text
            if parent.contentID != lastContentID {
                editor.resetEditingSession()
                lastContentID = parent.contentID
            }
            if editor.string != text {
                editor.resetEditingSession()
                let selection = editor.selectedRange()
                editor.string = text
                editor.setSelectedRange(NSRange(location: min(selection.location, (text as NSString).length), length: 0))
            }
            if let request = parent.caretToEndRequest, request != lastCaretToEndRequest {
                lastCaretToEndRequest = request
                let end = NSRange(location: (editor.string as NSString).length, length: 0)
                editor.setSelectedRange(end)
                editor.scrollRangeToVisible(end)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? ComposerTextView else { return }
            parent.text = editor.string
            editor.needsDisplay = true
            editor.reportHeight()
        }
        func textDidBeginEditing(_ notification: Notification) { parent.focused = true }
        func textDidEndEditing(_ notification: Notification) { parent.focused = false }
    }

    final class ComposerTextView: NSTextView {
        private let editingUndoManager = UndoManager()
        override var undoManager: UndoManager? { editingUndoManager }
        func resetEditingSession() {
            textActions?.close()
            breakUndoCoalescing()
            editingUndoManager.removeAllActions()
        }
        var isExample = false
        var onSend: (() -> Void)?
        var onHeightChange: ((CGFloat) -> Void)?

        func reportHeight() {
            guard let layoutManager, let textContainer else { return }
            layoutManager.ensureLayout(for: textContainer)
            let extraLine = layoutManager.extraLineFragmentTextContainer === textContainer ? layoutManager.extraLineFragmentRect.maxY : 0
            let measured = max(layoutManager.usedRect(for: textContainer).maxY, extraLine) + textContainerInset.height * 2
            let target = isExample ? 120 : min(140, max(26, ceil(measured)))
            DispatchQueue.main.async { [weak self] in self?.onHeightChange?(target) }
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 48 && !hasMarkedText() &&
                event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                if event.modifierFlags.contains(.shift) { window?.selectPreviousKeyView(self) }
                else { window?.selectNextKeyView(self) }
                return
            }
            let isReturn = event.keyCode == 36 || event.keyCode == 76
            if isReturn && isExample && isEditable && !hasMarkedText() {
                insertNewline(nil)
                return
            }
            if isReturn && !isExample && isEditable && !hasMarkedText() {
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if modifiers.contains(.shift) || modifiers.contains(.option) || modifiers.contains(.control) {
                    insertNewline(nil)
                } else if !event.isARepeat && !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    onSend?()
                }
                return
            }
            super.keyDown(with: event)
        }

        private var textActions: NSPopover?

        override func rightMouseDown(with event: NSEvent) { showTextActions(event) }

        override func menu(for event: NSEvent) -> NSMenu? {
            showTextActions(event)
            return nil
        }

        private func showTextActions(_ event: NSEvent) {
            guard let window else { return }
            window.makeFirstResponder(self)
            textActions?.close()
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = false
            let selected = selectedRange().length > 0
            let actions = KiviTalkTextActions(canCut: isEditable && selected, canCopy: selected,
                                             canPaste: isEditable && NSPasteboard.general.string(forType: .string) != nil,
                                             canUndo: isEditable && undoManager?.canUndo == true, canRedo: isEditable && undoManager?.canRedo == true,
                                             hasText: !string.isEmpty) { [weak self, weak popover] action in
                popover?.close()
                guard let self else { return }
                if action == "macOS text tools…" { showSystemTextTools(event) }
                else { performTextAction(action) }
            }
            popover.contentViewController = NSHostingController(rootView: actions.preferredColorScheme(effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light))
            textActions = popover
            popover.show(relativeTo: NSRect(origin: convert(event.locationInWindow, from: nil), size: NSSize(width: 1, height: 1)), of: self, preferredEdge: .maxY)
        }

        func performTextAction(_ action: String) {
            guard isEditable || !["undo", "redo", "cut", "paste"].contains(action) else { return }
            switch action {
            case "undo": undoManager?.undo()
            case "redo": undoManager?.redo()
            case "cut": cut(nil)
            case "copy": copy(nil)
            case "paste": pasteAsPlainText(nil)
            case "select all": selectAll(nil)
            default: break
            }
        }

        private func showSystemTextTools(_ event: NSEvent) {
            // Explicit macOS handoff preserves spelling, Writing Tools, Services and AutoFill.
            if let menu = super.menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard string.isEmpty, let font, let textContainer else { return }
            let storage = NSTextStorage(string: isExample ? "type something you might say" : "message kivi", attributes: [
                .font: font,
                .foregroundColor: NSColor(KiviTheme.muted).withAlphaComponent(0.6)
            ])
            let layout = NSLayoutManager()
            let container = NSTextContainer(size: textContainer.size)
            container.lineFragmentPadding = textContainer.lineFragmentPadding
            storage.addLayoutManager(layout)
            layout.addTextContainer(container)
            let glyphs = layout.glyphRange(for: container)
            layout.drawGlyphs(forGlyphRange: glyphs, at: textContainerOrigin)
        }
    }

    final class ComposerScrollView: NSScrollView {
        override func layout() {
            super.layout()
            guard let editor = documentView as? ComposerTextView else { return }
            if abs(editor.frame.width - contentSize.width) > 0.5 {
                editor.setFrameSize(NSSize(width: contentSize.width, height: max(contentSize.height, editor.frame.height)))
            }
            editor.reportHeight()
        }
    }
}

/// Kivi owns everyday editing actions; optional platform tools remain an explicit handoff.
private struct KiviTalkTextActions: View {
    let canCut: Bool
    let canCopy: Bool
    let canPaste: Bool
    let canUndo: Bool
    let canRedo: Bool
    let hasText: Bool
    let perform: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s4) {
            action("undo", shortcut: "⌘Z", enabled: canUndo)
            action("redo", shortcut: "⇧⌘Z", enabled: canRedo)
            Rectangle().fill(KiviTheme.line).frame(height: 1).padding(.vertical, KiviSpace.s4)
            action("cut", shortcut: "⌘X", enabled: canCut)
            action("copy", shortcut: "⌘C", enabled: canCopy)
            action("paste", shortcut: "⌘V", enabled: canPaste)
            action("select all", shortcut: "⌘A", enabled: hasText)
            Rectangle().fill(KiviTheme.line).frame(height: 1).padding(.vertical, KiviSpace.s4)
            action("macOS text tools…", shortcut: "", enabled: true)
        }.padding(KiviSpace.s8).frame(width: 220).background(KiviTheme.background)
    }

    private func action(_ name: String, shortcut: String, enabled: Bool) -> some View {
        Button { perform(name) } label: {
            HStack {
                Text(name)
                Spacer()
                Text(shortcut).foregroundStyle(KiviTheme.muted)
            }.font(KiviType.footnote).padding(.horizontal, KiviSpace.s8).padding(.vertical, KiviSpace.s8)
                .frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(KiviTalkTextActionStyle()).disabled(!enabled)
    }
}

private struct KiviTalkTextActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(enabled ? KiviTheme.ink : KiviTheme.muted)
            .background(enabled && (hovered || configuration.isPressed) ? KiviTheme.line : .clear, in: RoundedRectangle(cornerRadius: 6))
            .onHover { hovered = $0 }
    }
}
