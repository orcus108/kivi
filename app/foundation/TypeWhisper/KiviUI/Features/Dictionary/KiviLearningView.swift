import SwiftUI

/// Both settings surfaces control the same complete automatic-learning behavior.
/// Reading an older capture-only preference does not silently change it.
struct KiviLearningSwitch: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var service = ServiceContainer.shared.targetAppCorrectionLearningService
    @AppStorage(TargetAppCorrectionLearningService.localEnabledKey) private var enabled = true
    @AppStorage(TargetAppCorrectionLearningService.automaticLearningKey) private var automatic = true

    var body: some View {
        Toggle("learn from corrections", isOn: Binding(
            get: { enabled && automatic },
            set: { value in
                enabled = value
                automatic = value
                if !value { service.stopDetection(); service.dismissReview() }
            }
        ))
        .labelsHidden()
        .toggleStyle(SettingsSwitchStyle())
        .disabled(model.incognito)
    }
}

/// A nonactivating acknowledgment keeps typing in the destination editor.
@MainActor
final class KiviLearnedWordsPanel: NSPanel {
    init(service: TargetAppCorrectionLearningService) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 350, height: 126),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        acceptsMouseMovedEvents = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = NSHostingView(rootView: KiviLearnedWordsNotice(service: service))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func showFeedback() {
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            setFrameOrigin(NSPoint(x: visible.maxX - frame.width - 24, y: visible.minY + 32))
        }
        orderFrontRegardless()
    }
}

private struct KiviLearnedWordsNotice: View {
    @ObservedObject var service: TargetAppCorrectionLearningService

    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s12) {
            HStack {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(KiviTheme.green)
                Text("learning your words").font(KiviType.calloutStrong)
                Spacer()
                Button { service.hideLearningFeedback() } label: { Image(systemName: "xmark").font(.system(size: 11)) }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss learned words notice")
            }
            Text(service.reviewMessage ?? "Saved in your dictionary.")
                .font(KiviType.footnote).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Button("undo learning") { service.undoReviewedCorrections() }
                .font(KiviType.captionStrong).buttonStyle(.plain).foregroundStyle(KiviTheme.green)
        }
        .foregroundStyle(KiviTheme.ink)
        .padding(KiviSpace.s16)
        .frame(width: 350, height: 126, alignment: .leading)
        .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(KiviTheme.line))
        .onHover { service.setLearningFeedbackHovered($0) }
    }
}
