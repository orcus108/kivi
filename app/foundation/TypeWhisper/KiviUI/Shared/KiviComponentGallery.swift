import SwiftUI
import AppKit

/// Every shared control in every state, plus a few real compositions.
/// Rendered to PNG by `KiviDesignGallerySnapshotTests` so the system can be reviewed
/// in one image per appearance, without driving the app.
struct KiviComponentGallery: View {
    private let states: [(String, Bool, Bool, Bool)] = [
        ("rest", false, false, true), ("hover", true, false, true), ("pressed", true, true, true), ("disabled", false, false, false)
    ]
    private let kinds: [(String, KiviButton.Kind, String)] = [
        ("primary", .primary, "save style"), ("secondary", .secondary, "manage apps"),
        ("quiet", .quiet, "cancel"), ("destructive", .destructive, "delete group"), ("row", .row, "Slack")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s32) {
            Text("kivi components").font(KiviTheme.heading(30))
            section("buttons · regular") { buttonMatrix(size: .regular) }
            section("buttons · small") { buttonMatrix(size: .small) }
            section("primary · ink (for you)") {
                HStack(spacing: KiviSpace.s16) {
                    ForEach(states, id: \.0) { state in
                        KiviButtonChrome(kind: .primary, size: .regular, tint: .ink, hovered: state.1, pressed: state.2, enabled: state.3) { Text("save preference") }
                    }
                }
            }
            section("choices and icons") {
                HStack(alignment: .center, spacing: KiviSpace.s24) {
                    KiviChoiceGroup {
                        ForEach(Array(["natural", "concise", "formal", "casual"].enumerated()), id: \.offset) { index, name in
                            KiviChoiceChrome(selected: index == 1, hovered: index == 2, pressed: false, enabled: true) { Text(name).frame(width: 64) }
                        }
                    }
                    HStack(spacing: KiviSpace.s8) {
                        KiviIconChrome(hovered: false, pressed: false, enabled: true) { Image(systemName: "square.on.square") }
                        KiviIconChrome(hovered: true, pressed: false, enabled: true) { Image(systemName: "pencil") }
                        KiviIconChrome(hovered: true, pressed: false, enabled: true, hoverColor: KiviTheme.danger) { Image(systemName: "trash") }
                        KiviIconChrome(hovered: false, pressed: false, enabled: false) { Image(systemName: "xmark") }
                    }
                }
            }
            section("in context") {
                HStack(alignment: .top, spacing: KiviSpace.s24) {
                    settingsCard.frame(width: 440)
                    VStack(alignment: .leading, spacing: KiviSpace.s24) {
                        confirmCard
                        proposalActions
                    }.frame(width: 380)
                }
            }
        }
        .padding(KiviSpace.s48)
        .frame(width: 1000, alignment: .leading)
        .foregroundStyle(KiviTheme.ink)
        .background(KiviBackground())
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: KiviSpace.s12) {
            Text(title).font(KiviTheme.mono(11)).foregroundStyle(KiviTheme.muted)
            content()
        }
    }

    private func buttonMatrix(size: KiviButton.Size) -> some View {
        Grid(alignment: .leading, horizontalSpacing: KiviSpace.s24, verticalSpacing: KiviSpace.s12) {
            GridRow {
                Text("").frame(width: 90, alignment: .leading)
                ForEach(states, id: \.0) { Text($0.0).font(KiviTheme.mono(10)).foregroundStyle(KiviTheme.muted) }
            }
            ForEach(kinds, id: \.0) { kind in
                GridRow {
                    Text(kind.0).font(KiviType.caption).foregroundStyle(KiviTheme.muted).frame(width: 90, alignment: .leading)
                    ForEach(states, id: \.0) { state in
                        KiviButtonChrome(kind: kind.1, size: size, hovered: state.1, pressed: state.2, enabled: state.3) {
                            if kind.1 == .row {
                                HStack(spacing: KiviSpace.s8) { Image(systemName: "bubble.left").font(.system(size: 12)); Text(kind.2); Spacer() }.frame(width: 150)
                            } else { Text(kind.2) }
                        }
                    }
                }
            }
        }
    }

    private var settingsCard: some View {
        VStack(spacing: 0) {
            row("speech engine", "Parakeet · ready") { KiviButtonChrome(kind: .secondary, size: .small, hovered: false, pressed: false, enabled: true) { Text("manage engines") } }
            Rectangle().fill(KiviTheme.line).frame(height: 1).padding(.horizontal, KiviSpace.s20)
            row("export your dictations", "save this app’s history as a text file") { KiviButtonChrome(kind: .secondary, size: .small, hovered: true, pressed: false, enabled: true) { Text("export") } }
            Rectangle().fill(KiviTheme.line).frame(height: 1).padding(.horizontal, KiviSpace.s20)
            VStack(alignment: .leading, spacing: KiviSpace.s12) {
                Text("dictation mode").font(KiviType.calloutStrong)
                KiviChoiceGroup {
                    KiviChoiceChrome(selected: true, hovered: false, pressed: false, enabled: true) { Text("hold").frame(maxWidth: .infinity) }
                    KiviChoiceChrome(selected: false, hovered: false, pressed: false, enabled: true) { Text("toggle").frame(maxWidth: .infinity) }
                    KiviChoiceChrome(selected: false, hovered: false, pressed: false, enabled: true) { Text("both").frame(maxWidth: .infinity) }
                }
            }.padding(KiviSpace.s20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: KiviRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: KiviRadius.card, style: .continuous).stroke(KiviTheme.line))
    }

    private func row<Trailing: View>(_ title: String, _ detail: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: KiviSpace.s20) {
            VStack(alignment: .leading, spacing: KiviSpace.s6) {
                Text(title).font(KiviType.calloutStrong)
                Text(detail).font(KiviType.body).foregroundStyle(KiviTheme.muted)
            }
            Spacer(minLength: 4)
            trailing()
        }.padding(.horizontal, KiviSpace.s20).padding(.vertical, KiviSpace.s12).frame(minHeight: 66)
    }

    private var confirmCard: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s16) {
            Text("delete “work chat”?").font(KiviType.title)
            Text("Its apps move to other apps. App-specific rules are kept.").font(KiviType.body).foregroundStyle(KiviTheme.muted)
            HStack(spacing: KiviSpace.s8) {
                Spacer()
                KiviButtonChrome(kind: .quiet, size: .regular, hovered: false, pressed: false, enabled: true) { Text("cancel") }
                KiviButtonChrome(kind: .destructive, size: .regular, hovered: false, pressed: false, enabled: true) { Text("delete group") }
            }
        }
        .padding(KiviSpace.s24)
        .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: KiviRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: KiviRadius.panel, style: .continuous).stroke(KiviTheme.line))
    }

    private var proposalActions: some View {
        HStack(spacing: KiviSpace.s8) {
            KiviButtonChrome(kind: .quiet, size: .small, hovered: false, pressed: false, enabled: true) { Text("discard") }
            Spacer()
            KiviButtonChrome(kind: .secondary, size: .regular, hovered: false, pressed: false, enabled: true) { Text("refresh proposal") }
            KiviButtonChrome(kind: .primary, size: .regular, tint: .ink, hovered: false, pressed: false, enabled: true) { Text("save preference") }
        }
    }
}

enum KiviGallerySnapshot {
    /// Renders the gallery offscreen with the given appearance. Adaptive colours resolve
    /// against the hosting view's appearance, so light and dark both render faithfully.
    @MainActor static func png(dark: Bool, scale: CGFloat = 2) -> Data? {
        png(KiviComponentGallery(), dark: dark, scale: scale)
    }

    /// Renders any view, sized to `size` or to its own fitting size.
    @MainActor static func png<V: View>(_ view: V, dark: Bool, size fixed: CGSize? = nil, scale: CGFloat = 2) -> Data? {
        KiviTheme.registerFonts()
        KiviGrain.isVisible = false
        defer { KiviGrain.isVisible = true }
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let size = fixed ?? host.fittingSize
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        var data: Data?
        (host.appearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: rep)
            data = rep.representation(using: .png, properties: [:])
        }
        window.contentView = nil
        return data
    }
}
