import SwiftUI
import AppKit
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        KiviWindowConfiguratorView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = nsView.window else { return }
            KiviWindowConfiguratorView.configure(window)
        }
    }
}

final class KiviWindowConfiguratorView: NSView {
    private weak var observedWindow: NSWindow?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        guard observedWindow !== window else { return }

        NotificationCenter.default.removeObserver(self)
        observedWindow = window

        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(fullScreenTransitionFinished(_:)),
                name: name,
                object: window
            )
        }
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.window else { return }
            Self.configure(window)
        }
    }

    @objc private func fullScreenTransitionFinished(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.window else { return }
            Self.configure(window)
        }
    }

    static func configure(_ window: NSWindow) {
        window.identifier = NSUserInterfaceItemIdentifier("kivi-main")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = KiviTheme.sidebarNSColor
        window.collectionBehavior.remove(.fullScreenNone)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isMovableByWindowBackground = false
        // Keep the native controls, with a larger title-bar hit region.
        guard !window.styleMask.contains(.fullScreen) else { return }
        for (index, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let button = window.standardWindowButton(kind), let container = button.superview else { continue }
            var frame = container.frame
            let top = frame.maxY
            frame.size.height = max(frame.height, 52)
            frame.origin.y = top - frame.height
            container.frame = frame
            let center = container.convert(NSPoint(x: 24 + CGFloat(index) * 23, y: window.frame.height - 26), from: nil)
            button.setFrameOrigin(NSPoint(x: center.x - button.frame.width / 2, y: center.y - button.frame.height / 2))
        }
    }

}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var accountMenuVisible = false
    @State private var inviteVisible = false
    @State private var inviteCopyStatus: String?
    @FocusState private var inviteButtonFocused: Bool
    @FocusState private var inviteCopyFocused: Bool
    private static let inviteLink = "https://github.com/orcus108/kivi"
    @FocusState private var accountButtonFocused: Bool
    @FocusState private var accountMenuFocus: String?
    @State private var sidebarVisible = true
    @State private var windowIsFullScreen = false
    @FocusState private var focusedNav: Page?
    @State private var visibleNavLabel: Page?
    @State private var navLabelWarm = false
    @State private var navLabelLastShown = Date.distantPast
    private var navLabelCandidate: Page? { sidebarVisible ? nil : (hoveredNav ?? focusedNav) }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reducePageMotion: Bool { model.saved.reduceMotion || systemReduceMotion }
    var body: some View {
        VStack(spacing: 0) {
            windowHeader
            KiviPendingRecoveryBar(dictation: model.services.dictationViewModel)
            HStack(spacing: 0) {
                sidebar.frame(width: sidebarVisible ? 264 : 76)
                ZStack(alignment: .topLeading) {
                    KiviBackground()
                    ZStack(alignment: .topLeading) {
                        Group {
                            switch model.page {
                            case .record: RecordPage(searchEnabled: !accountMenuVisible)
                            case .talk: KiviTalkPage(conversation: model.talk)
                            case .insights: InsightsPage(history: model.services.historyService)
                            case .dictionary: DictionaryPage()
                            case .shortcuts: ShortcutsPage()
                            case .styles: StylesPage()
                            case .settings: SettingsPage()
                            }
                        }
                        .id(model.page)
                        // The new page rises in as its sections follow (`kiviReveal`); the old one simply fades, quicker.
                        .transition(reducePageMotion ? .identity : .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 8)),
                            removal: .opacity.animation(.easeOut(duration: 0.1))
                        ))
                    }
                    .animation(reducePageMotion ? nil : KiviMotion.out(0.28), value: model.page)
                    if let take = model.selectedTake {
                        TakeDetail(take: take).id(take.id).frame(width: 430).frame(maxHeight: .infinity)
                            .background(KiviBackground()).overlay(alignment: .leading) { Rectangle().fill(KiviTheme.line).frame(width: 1) }
                            // Shadow cast by a plain shape, so sliding the panel doesn't re-derive it from every subview.
                            .background { Rectangle().fill(KiviTheme.background).shadow(color: .black.opacity(0.18), radius: 18, x: -4) }
                            .transition(KiviMotion.trailingDrawer(reduce: reducePageMotion))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing).zIndex(5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(KiviTheme.line.opacity(0.55)))
                .padding(.trailing, KiviSpace.s8).padding(.bottom, KiviSpace.s8)
            }
        }
        .font(KiviTheme.body()).foregroundStyle(KiviTheme.ink)
        .background(KiviSidebarBackground()).frame(minWidth: 1000, minHeight: 650)
        .ignoresSafeArea(.container, edges: .top)
        .overlayPreferenceValue(KiviNavLabelAnchors.self) { anchors in
            GeometryReader { geometry in
                if let page = visibleNavLabel, !sidebarVisible, let anchor = anchors[page] {
                    let row = geometry[anchor]
                    Text(page.title)
                        .font(KiviType.bodyStrong).foregroundStyle(KiviTheme.ink)
                        .padding(.horizontal, KiviSpace.s12).frame(height: 36)
                        .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(KiviTheme.line))
                        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                        .fixedSize()
                        .id(page)
                        .transition(navLabelWarm || reducePageMotion ? .identity
                                    : .opacity.combined(with: .scale(scale: 0.96, anchor: .leading)).animation(KiviMotion.out(0.14)))
                        .offset(x: row.maxX + 8, y: row.midY - 18)
                        .accessibilityHidden(true)
                }
            }.allowsHitTesting(false)
        }
        .task(id: navLabelCandidate) {
            // Once one label is showing, sweeping to a neighbour shows the next
            // immediately and without animation; only the first label waits.
            let warm = visibleNavLabel != nil || Date().timeIntervalSince(navLabelLastShown) < 0.4
            if visibleNavLabel != nil { navLabelLastShown = Date() }
            visibleNavLabel = nil
            guard let candidate = navLabelCandidate else { return }
            // Keyboard focus labels are instant too: keyboard actions never animate.
            navLabelWarm = warm || hoveredNav != candidate
            if hoveredNav == candidate && !warm {
                do { try await Task.sleep(for: .milliseconds(300)) }
                catch { return }
            }
            guard !Task.isCancelled, navLabelCandidate == candidate else { return }
            visibleNavLabel = candidate
        }
        .overlay(alignment: .bottom) {
            // Scoped so the toast's spring never leaks into page content changing in the same tick.
            ZStack(alignment: .bottom) {
            if let toast = model.toast {
                HStack(spacing: KiviSpace.s12) {
                    Circle().fill(KiviTheme.green).frame(width: 6, height: 6)
                    // A replacement message swaps in place rather than re-entering the whole pill.
                    Text(toast).font(KiviType.footnote).id(toast)
                        .transition(reducePageMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
                    IconButton(icon: "xmark", label: "dismiss") { model.toast = nil }
                }
                    .padding(.leading, KiviSpace.s16).padding(.trailing, KiviSpace.s6).padding(.vertical, KiviSpace.s4)
                    .background(KiviTheme.panel, in: Capsule()).overlay(Capsule().stroke(KiviTheme.line))
                    .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
                    // Hovering holds the message so it can be read without racing the timer.
                    .onHover { model.holdToast($0) }
                    .padding(.bottom, KiviSpace.s24).padding(.horizontal, KiviSpace.s32)
                    // Enters and leaves through the same bottom edge.
                    .transition(reducePageMotion ? .opacity : .asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 16)).combined(with: .scale(scale: 0.97, anchor: .bottom)),
                        removal: .opacity.combined(with: .offset(y: 10))
                    ))
            }
            }
            .animation(reducePageMotion ? KiviMotion.reducedFade : .spring(duration: 0.28, bounce: 0), value: model.toast)
        }
        .overlay(alignment: .bottomLeading) {
            ZStack(alignment: .bottomLeading) {
                if accountMenuVisible || inviteVisible {
                    Color.clear.contentShape(Rectangle()).onTapGesture { closeSidebarPanel() }
                        .background(KiviEscapeCapture(enabled: !model.showWelcome, onEscape: closeSidebarPanel))
                }
                ZStack(alignment: .bottomLeading) {
                    if accountMenuVisible {
                        // Grows out of the account row beneath it.
                        accountMenu
                            .frame(width: 232)
                            .transition(KiviMotion.popover(from: .bottomLeading, reduce: reducePageMotion))
                    }
                }
                .allowsHitTesting(accountMenuVisible)
                .padding(.leading, KiviSpace.s16).padding(.bottom, 76)
                if inviteVisible {
                    invitePanel
                        .frame(width: 232)
                        .padding(.leading, KiviSpace.s16).padding(.bottom, 117)
                        .transition(KiviMotion.popover(from: .bottomLeading, reduce: reducePageMotion))
                }
            }
        }
        .onChange(of: accountMenuVisible) { if accountMenuVisible { accountMenuFocus = "incognito" } }
        .onChange(of: inviteVisible) { inviteCopyFocused = inviteVisible }
        .onChange(of: sidebarVisible) {
            if !sidebarVisible {
                accountMenuVisible = false
                inviteVisible = false
            }
        }
        .overlay {
            if model.showWelcome {
                WelcomePreview().environmentObject(model).ignoresSafeArea(.container, edges: .top)
                    .transition(.asymmetric(insertion: .opacity.animation(reducePageMotion ? KiviMotion.reducedFade : KiviMotion.out(0.35)),
                                            removal: .opacity.animation(reducePageMotion ? KiviMotion.reducedFade : KiviMotion.out(0.22))))
            }
        }
        
        .onAppear {
            if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "kivi-main" }) {
                windowIsFullScreen = window.styleMask.contains(.fullScreen)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { notification in
            guard let window = notification.object as? NSWindow, window.identifier?.rawValue == "kivi-main" else { return }
            windowIsFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { notification in
            guard let window = notification.object as? NSWindow, window.identifier?.rawValue == "kivi-main" else { return }
            windowIsFullScreen = false
        }
        .onChange(of: model.page) { model.selectedTake = nil; visibleNavLabel = nil; accountMenuVisible = false; inviteVisible = false }
        .environment(\.kiviReduceMotion, model.saved.reduceMotion)
    }
    // The header and navigation share one continuous outer surface.
    private var windowHeader: some View {
        HStack(spacing: 0) {
            IconButton(icon: "sidebar.left", label: sidebarVisible ? "collapse sidebar" : "expand sidebar") {
                withAnimation(reducePageMotion ? nil : .timingCurve(0.22, 0.8, 0.25, 1, duration: 0.42)) {
                    sidebarVisible.toggle()
                }
            }
            .accessibilityValue(sidebarVisible ? "expanded" : "collapsed")
            Spacer(minLength: 0)
        }
        .padding(.leading, windowIsFullScreen ? 24 : 98)
        .frame(height: 52)
        .animation(reducePageMotion ? nil : .easeInOut(duration: 0.2), value: windowIsFullScreen)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            KiviSidebarWordmark(expansion: sidebarVisible ? 1 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 50)
                .padding(.top, KiviSpace.s8).padding(.bottom, KiviSpace.s12)
            Rectangle().fill(KiviTheme.line).frame(height: 1).padding(.horizontal, sidebarVisible ? KiviSpace.s16 : KiviSpace.s12).padding(.bottom, KiviSpace.s12)
            nav(.record)
            nav(.talk)
            nav(.insights); nav(.dictionary); nav(.shortcuts); nav(.styles)
            Spacer()
            inviteButton
            Rectangle().fill(KiviTheme.line).frame(height: 1).padding(.horizontal, sidebarVisible ? 16 : 10)
            Button {
                sidebarVisible = true
                inviteVisible = false
                accountMenuVisible = true
            } label: {
                HStack(spacing: 10) {
                    Text("v").font(KiviType.captionStrong).foregroundStyle(KiviTheme.background)
                        .frame(width: 22, height: 22).background(KiviTheme.green, in: Circle())
                        .overlay(alignment: .bottomTrailing) {
                            if !sidebarVisible && model.incognito {
                                Circle().fill(KiviTheme.green).frame(width: 6, height: 6)
                                    .overlay(Circle().stroke(KiviTheme.background, lineWidth: 1))
                                    .offset(x: 3, y: 2)
                            }
                        }
                    if sidebarVisible {
                        Text("Vedant Misra").font(KiviType.footnoteStrong).foregroundStyle(KiviTheme.ink.opacity(0.85)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    if sidebarVisible && model.incognito {
                        Image(systemName: "eye.slash").font(.system(size: 12)).foregroundStyle(KiviTheme.green)
                    }
                    if sidebarVisible {
                        Image(systemName: "chevron.up").font(.system(size: 9, weight: .medium)).foregroundStyle(KiviTheme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 40).padding(.horizontal, 10)
                .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(KiviAccountRowStyle(focused: accountButtonFocused, selected: accountMenuVisible))
            .focused($accountButtonFocused).focusEffectDisabled()
            .accessibilityLabel(model.incognito ? "account menu, incognito on" : "account menu")
            .accessibilityValue(accountMenuVisible ? "expanded" : "collapsed")
            .help("Incognito and settings")
            .padding(.horizontal, 14).padding(.vertical, KiviSpace.s16) // 14 + 10 keeps footer text on the nav labels’ edge
        }
    }
    private var inviteButton: some View {
        Button {
            sidebarVisible = true
            accountMenuVisible = false
            inviteCopyStatus = nil
            inviteVisible = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "person.badge.plus")
                    .font(.system(size: 14))
                    .foregroundStyle(KiviTheme.muted)
                    .frame(width: 22)
                if sidebarVisible {
                    Text("Invite friends")
                        .font(KiviType.footnoteStrong)
                        .foregroundStyle(KiviTheme.ink.opacity(0.85))
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: sidebarVisible ? .leading : .center)
            .frame(height: 38)
            .padding(.horizontal, 10)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(KiviAccountRowStyle(focused: inviteButtonFocused, selected: inviteVisible))
        .focused($inviteButtonFocused).focusEffectDisabled()
        .accessibilityLabel("Invite friends")
        .accessibilityValue(inviteVisible ? "expanded" : "collapsed")
        .help("Invite friends")
        .padding(.horizontal, 14).padding(.bottom, KiviSpace.s8) // aligned with nav labels
    }

    private var invitePanel: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s12) {
            VStack(alignment: .leading, spacing: KiviSpace.s8) {
                Text("Know someone who’d rather talk than type? Send them Kivi!")
                    .font(KiviType.body)
                    .foregroundStyle(KiviTheme.ink)
                Text("Get a free month of Kivi Pro when a friend starts using Kivi.")
                    .font(KiviType.footnote)
                    .foregroundStyle(KiviTheme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            Button {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                if pasteboard.setString(Self.inviteLink, forType: .string) {
                    inviteCopyStatus = "Copied"
                } else {
                    inviteCopyStatus = "Couldn’t copy. Try again."
                }
            } label: {
                Label(inviteCopyStatus == "Copied" ? "Copied" : "Copy invite link",
                      systemImage: inviteCopyStatus == "Copied" ? "checkmark" : "link")
                    .font(KiviType.footnoteStrong)
                    .foregroundStyle(KiviTheme.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 34)
                    .padding(.horizontal, KiviSpace.s8)
                    .background(KiviTheme.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(KiviAccountRowStyle(focused: inviteCopyFocused))
            .focused($inviteCopyFocused).focusEffectDisabled()
            if let inviteCopyStatus, inviteCopyStatus != "Copied" {
                Text(inviteCopyStatus).font(KiviType.caption).foregroundStyle(KiviTheme.ink)
            }
        }
        .padding(KiviSpace.s12)
        .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(KiviTheme.line))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
    }

    private func closeSidebarPanel() {
        if inviteVisible {
            inviteVisible = false
            inviteButtonFocused = true
        } else {
            closeAccountMenu()
        }
    }

    private func closeAccountMenu() {
        accountMenuVisible = false
        accountButtonFocused = true
    }

    private var accountMenu: some View {
        VStack(spacing: KiviSpace.s4) {
            accountMenuRow("incognito", icon: "eye.slash") {
                // Same switch physics as Settings; the whole row is the hit target.
                Capsule().fill(model.incognito ? KiviTheme.green.opacity(0.72) : KiviTheme.muted.opacity(0.3))
                    .frame(width: 30, height: 18)
                    .overlay(alignment: model.incognito ? .trailing : .leading) {
                        Circle().fill(model.incognito ? KiviTheme.background : KiviTheme.muted)
                            .frame(width: 12, height: 12).padding(3)
                    }
                    .animation(reducePageMotion ? nil : KiviMotion.toggle, value: model.incognito)
            } action: {
                model.incognito.toggle()
                model.notify(model.incognito ? "incognito on · new takes are not saved" : "incognito off")
            }
            .accessibilityValue(model.incognito ? "on" : "off")
            accountMenuRow("settings", icon: "gearshape") {
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(KiviTheme.muted)
            } action: {
                closeAccountMenu()
                model.page = .settings
            }
        }
        .padding(KiviSpace.s6).background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(KiviTheme.line))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
    }

    private func accountMenuRow<Trailing: View>(_ title: String, icon: String, @ViewBuilder trailing: () -> Trailing, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: KiviSpace.s12) {
                Image(systemName: icon).font(.system(size: 14)).foregroundStyle(KiviTheme.muted).frame(width: 18)
                Text(title).font(KiviType.body).foregroundStyle(KiviTheme.ink)
                Spacer(minLength: 8)
                trailing()
            }.padding(.horizontal, KiviSpace.s12).frame(height: 38).contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(KiviAccountRowStyle(focused: accountMenuFocus == title))
        .focused($accountMenuFocus, equals: title).focusEffectDisabled().accessibilityLabel(title)
        .onKeyPress(.downArrow) { moveAccountFocus(from: title, offset: 1); return .handled }
        .onKeyPress(.upArrow) { moveAccountFocus(from: title, offset: -1); return .handled }
    }

    private func moveAccountFocus(from title: String, offset: Int) {
        let rows = ["incognito", "settings"]
        guard let index = rows.firstIndex(of: title) else { return }
        accountMenuFocus = rows[(index + offset + rows.count) % rows.count]
    }

    private func nav(_ page: Page) -> some View {
        Button {
            model.selectedTake = nil
            withAnimation(reducePageMotion ? nil : KiviMotion.out(0.28)) { model.page = page }
        } label: {
            HStack(spacing: 0) {
                Image(systemName: page.icon)
                    .font(.system(size: 16))
                    .foregroundStyle(model.page == page || hoveredNav == page ? KiviTheme.green : KiviTheme.muted)
                    .frame(width: 18, height: 40)
                    .padding(.leading, 29).padding(.trailing, 9) // centres the icon in the 76 pt collapsed rail
                    .fixedSize()
                if sidebarVisible {
                    Text(page.title).font(KiviType.title)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 40)
            .background(hoveredNav == page && model.page != page ? KiviTheme.panel.opacity(0.55) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .clipped()
            // Outside the clip, so the pill can travel across rows as it moves to the new page.
            .background {
                if model.page == page {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(KiviTheme.green.opacity(0.10))
                        .matchedGeometryEffect(id: "nav-pill", in: navSpace)
                }
            }
            .contentShape(Rectangle())
        }
        .focused($focusedNav, equals: page)
        .anchorPreference(key: KiviNavLabelAnchors.self, value: .bounds) { [page: $0] }
        .onKeyPress(.escape) {
            guard visibleNavLabel != nil else { return .ignored }
            visibleNavLabel = nil
            return .handled
        }
        .buttonStyle(.plain).onHover { hoveredNav = $0 ? page : (hoveredNav == page ? nil : hoveredNav) }.animation(KiviMotion.hover, value: hoveredNav == page).accessibilityLabel(page.title)
    }
    @State private var hoveredNav: Page?
    /// The sidebar's selection pill glides between items, so you see where you're going.
    @Namespace private var navSpace
}

private struct KiviSidebarWordmark: View, Animatable {
    @Environment(\.colorScheme) private var colorScheme
    var expansion: CGFloat
    nonisolated var animatableData: CGFloat {
        get { expansion }
        set { expansion = newValue }
    }
    private var resolvedWordmark: CGImage? {
        guard let image = KiviTheme.image("kivi-wordmark"),
              let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua) else { return nil }
        // Resolve the asset using SwiftUI's current scheme, not AppKit's cached
        // appearance. A concrete image also invalidates the previous template rendering.
        var resolved: CGImage?
        appearance.performAsCurrentDrawingAppearance {
            resolved = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return resolved
    }
    private var wordmark: some View {
        Group {
            if let image = resolvedWordmark {
                Image(decorative: image, scale: 1)
                    .renderingMode(colorScheme == .light ? .template : .original)
                    .resizable().scaledToFit()
                    .id(colorScheme)
            } else {
                Text("kivi").font(KiviTheme.serif(49)).fixedSize()
            }
        }
        .foregroundStyle(KiviTheme.ink)
        .frame(width: 70, height: 50)
    }
    var body: some View {
        ZStack(alignment: .leading) {
            // Keep the existing wordmark artwork; its tail retracts behind the initial.
            wordmark
                .mask(alignment: .leading) { Rectangle().frame(width: 24) }
            wordmark
                .offset(x: -24 - 18 * (1 - expansion))
                .frame(width: 46, height: 50, alignment: .leading)
                .clipped()
                .mask(alignment: .trailing) { Rectangle().frame(width: 46 * expansion) }
                .opacity(expansion)
                .offset(x: 24)
        }
        .frame(width: 70, height: 50, alignment: .leading)
        .offset(x: 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("kivi")
    }
}

private struct KiviNavLabelAnchors: PreferenceKey {
    nonisolated static var defaultValue: [Page: Anchor<CGRect>] { [:] }
    nonisolated static func reduce(value: inout [Page: Anchor<CGRect>], nextValue: () -> [Page: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private struct KiviAccountRowStyle: ButtonStyle {
    var focused = false
    var selected = false
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(KiviTheme.ink.opacity(configuration.isPressed ? 0.09 : (hovered || selected ? 0.045 : 0)), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(focused ? KiviTheme.green.opacity(0.65) : .clear))
            .onHover { hovered = $0 }
    }
}

/// NSTextView handles cancelOperation before SwiftUI's ancestor onExitCommand.
/// Consume plain Escape for an active interaction in this window.
struct KiviEscapeCapture: NSViewRepresentable {
    var enabled: Bool
    var onEscape: () -> Void
    func makeNSView(context: Context) -> CaptureView { CaptureView() }
    func updateNSView(_ view: CaptureView, context: Context) { view.enabled = enabled; view.onEscape = onEscape }
    static func dismantleNSView(_ view: CaptureView, coordinator: ()) { view.removeMonitor() }

    final class CaptureView: NSView {
        var enabled = false
        var onEscape: (() -> Void)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.enabled, event.keyCode == 53, event.window === self.window,
                      event.modifierFlags.intersection([.shift, .option, .command, .control]).isEmpty else { return event }
                if let editor = self.window?.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
                self.onEscape?()
                return nil
            }
        }
        func removeMonitor() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
    }
}
