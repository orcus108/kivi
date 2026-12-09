import SwiftUI
import AppKit
import CoreText

enum KiviTheme {
    // Set false to restore both pre-banner page layouts.
    static let usesIllustratedSummaries = true
    private static func adaptive(_ dark: NSColor, _ light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    static let ink = adaptive(NSColor(red: 0.91, green: 0.90, blue: 0.85, alpha: 1), NSColor(red: 0.14, green: 0.17, blue: 0.12, alpha: 1))
    /// Kivi green. Dark mode uses the kivi bird's body green (#BBD987), the same as the chat bubbles; light mode keeps a deeper green so text and hairlines stay readable on white.
    static let green = adaptive(NSColor(red: 187/255, green: 217/255, blue: 135/255, alpha: 1), NSColor(red: 0.35, green: 0.53, blue: 0.22, alpha: 1))
    static let muted = adaptive(NSColor(red: 0.49, green: 0.51, blue: 0.47, alpha: 1), NSColor(red: 0.44, green: 0.46, blue: 0.40, alpha: 1))
    // A near-black frame surrounds a deeper black page.
    static let sidebarNSColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 9/255, green: 10/255, blue: 9/255, alpha: 1)
            : NSColor(white: 249/255, alpha: 1)
    }
    // Light surfaces use Radix Gray 1/2/3/6 (body/frame/panel/border).
    static let background = adaptive(NSColor(white: 5/255, alpha: 1), NSColor(white: 252/255, alpha: 1))
    static let sidebarBackground = Color(nsColor: sidebarNSColor)
    static let panel = adaptive(NSColor(red: 0.105, green: 0.108, blue: 0.105, alpha: 1), NSColor(white: 240/255, alpha: 1))
    static let line = adaptive(NSColor(red: 39/255, green: 43/255, blue: 37/255, alpha: 1), NSColor(white: 217/255, alpha: 1))
    static func body(_ size: CGFloat = 15) -> Font { .custom("Matter-Regular", size: size) }
    static func medium(_ size: CGFloat = 15) -> Font { .custom("Matter-Medium", size: size) }
    // Set to false to restore the previous Petrona headings without changing other styling.
    static let usesKaliceHeadings = true
    static func serif(_ size: CGFloat = 34) -> Font {
        usesKaliceHeadings
            ? .custom("Kalice-Regular", size: size)
            : .custom("Petrona", size: size).weight(.medium)
    }
    static func heading(_ size: CGFloat = 30) -> Font { serif(size) }
    static func section(_ size: CGFloat = 24) -> Font { serif(size) }
    static func greeting(_ size: CGFloat = 45) -> Font { .custom("Kalice-Regular", size: size) }
    static func mono(_ size: CGFloat = 12) -> Font { .custom("MatterSemiMono-Regular", size: size) }
    static func registerFonts() {
        for name in ["Matter-Regular", "Matter-Medium", "Matter-SemiBold", "MatterMono-Regular", "Kalice-Regular"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "otf") { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
        for name in ["Petrona", "Petrona-Italic"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf") { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
    }
    static let grain: NSImage = {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 128, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 512, bitsPerPixel: 32)!
        var seed: UInt32 = 71
        if let pixels = rep.bitmapData {
            for i in 0..<(128 * 128) {
                seed = 1664525 &* seed &+ 1013904223
                let shade: UInt8 = (seed >> 8) & 1 == 0 ? 0 : 255
                pixels[i * 4] = shade; pixels[i * 4 + 1] = shade; pixels[i * 4 + 2] = shade
                pixels[i * 4 + 3] = UInt8((seed >> 16) % 9)
            }
        }
        let image = NSImage(size: NSSize(width: 128, height: 128)); image.addRepresentation(rep); return image
    }()
    private static let assetBundle = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("KiviAssets.bundle")) }
    static func image(_ name: String) -> NSImage? { assetBundle?.image(forResource: NSImage.Name(name)) ?? Bundle.main.image(forResource: NSImage.Name(name)) }
}

/// Offscreen snapshot rendering composites the grain bitmap incorrectly (as bright static),
/// so snapshots turn it off to show true colours. The live app always draws it.
@MainActor enum KiviGrain { static var isVisible = true }

struct KiviBackground: View {
    var body: some View {
        KiviTheme.background.overlay {
            if KiviGrain.isVisible {
                Image(nsImage: KiviTheme.grain).resizable(resizingMode: .tile).opacity(0.25).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}
struct KiviSidebarBackground: View {
    var body: some View {
        KiviTheme.sidebarBackground.overlay {
            if KiviGrain.isVisible {
                Image(nsImage: KiviTheme.grain).resizable(resizingMode: .tile).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}
private struct KiviReduceMotionKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var kiviReduceMotion: Bool {
        get { self[KiviReduceMotionKey.self] }
        set { self[KiviReduceMotionKey.self] = newValue }
    }
}

/// One motion vocabulary for app-owned surfaces. Curves are the strong
/// ease-out / ease-in-out / drawer curves; exits are always shorter than entries.
enum KiviMotion {
    /// Entering/exiting UI: starts fast so the response is immediate.
    static func out(_ duration: Double = 0.2) -> Animation { .timingCurve(0.23, 1, 0.32, 1, duration: duration) }
    /// Something already on screen moving or morphing.
    static func inOut(_ duration: Double = 0.24) -> Animation { .timingCurve(0.77, 0, 0.175, 1, duration: duration) }
    /// Side panels and drawers (iOS sheet curve).
    static func drawer(_ duration: Double = 0.32) -> Animation { .timingCurve(0.32, 0.72, 0, 1, duration: duration) }
    /// Hover and colour changes.
    static let hover: Animation = .easeOut(duration: 0.12)
    /// Toggles and small physical controls: critically damped, interruptible.
    static let toggle: Animation = .spring(duration: 0.28, bounce: 0)
    /// Reduced motion keeps comprehension (a short fade) but drops movement.
    static let reducedFade: Animation = .easeOut(duration: 0.15)

    /// Popover-style entrance anchored to its trigger. Exit is faster and simpler.
    static func popover(from anchor: UnitPoint, reduce: Bool) -> AnyTransition {
        guard !reduce else { return .opacity.animation(reducedFade) }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: anchor)).animation(out(0.18)),
            removal: .opacity.combined(with: .scale(scale: 0.98, anchor: anchor)).animation(out(0.12))
        )
    }
    /// Centred modal card: rises slightly into place; leaves quicker than it arrives.
    static func modal(reduce: Bool) -> AnyTransition {
        guard !reduce else { return .opacity.animation(reducedFade) }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.97)).combined(with: .offset(y: 8)).animation(out(0.2)),
            removal: .opacity.combined(with: .scale(scale: 0.98)).animation(out(0.15))
        )
    }
    /// A form card growing out of the button that opened it (`anchor`, in the overlay's unit space),
    /// and shrinking back into it, quicker, when it closes.
    static func grow(from anchor: UnitPoint, reduce: Bool) -> AnyTransition {
        guard !reduce else { return .opacity.animation(reducedFade) }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.2, anchor: anchor)).animation(out(0.3)),
            removal: .opacity.combined(with: .scale(scale: 0.2, anchor: anchor)).animation(out(0.2))
        )
    }
    /// One view inside a page replacing another (a sub-page, a settings section): the new one rises in
    /// with the surrounding animation, the old one fades out quickly so the two barely overlap.
    static func pageSwap(reduce: Bool) -> AnyTransition {
        guard !reduce else { return .opacity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(y: 10)),
                           removal: .opacity.animation(.easeOut(duration: 0.1)))
    }
    static func scrim(reduce: Bool) -> AnyTransition {
        .asymmetric(insertion: .opacity.animation(reduce ? reducedFade : out(0.22)),
                    removal: .opacity.animation(reduce ? reducedFade : out(0.15)))
    }
    /// A panel that lives against the trailing edge enters and leaves the same way.
    static func trailingDrawer(reduce: Bool) -> AnyTransition {
        guard !reduce else { return .opacity.animation(reducedFade) }
        return .asymmetric(insertion: .move(edge: .trailing).animation(drawer(0.24)),
                           removal: .move(edge: .trailing).animation(drawer(0.16)))
    }
}

struct KiviSoftBlur: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View { content.blur(radius: radius) }
}

/// Reveals content from its leading edge without distorting it (unlike scaleEffect).
struct KiviLeadingClip: ViewModifier, Animatable {
    var progress: CGFloat
    nonisolated var animatableData: CGFloat { get { progress } set { progress = newValue } }
    func body(content: Content) -> some View {
        content.mask(alignment: .leading) {
            GeometryReader { proxy in Rectangle().frame(width: proxy.size.width * progress) }
        }
    }
}

/// Shared Kivi switch: a critically damped knob that stretches slightly while pressed,
/// the way a physical switch gives under a finger. Reduced motion keeps only the jump.
struct KiviSwitchStyle: ButtonStyle {
    var isOn: Bool
    var reduceMotion: Bool
    var onTrack: Color = KiviTheme.green
    // The page colour, so the knob stands out on the bright track in both modes.
    var onKnob: Color = KiviTheme.background
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return Capsule().fill(isOn ? onTrack : Color.gray.opacity(0.28)).frame(width: 30, height: 18)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? onKnob : Color.gray.opacity(0.78))
                    .frame(width: pressed && !reduceMotion ? 15 : 12, height: 12).padding(3)
            }
            .contentShape(Capsule())
            // Under reduced motion the knob simply jumps; its position is the state.
            .animation(reduceMotion ? nil : KiviMotion.toggle, value: isOn)
            .animation(reduceMotion ? nil : KiviMotion.out(0.14), value: pressed)
    }
}

/// The type scale. Six Matter sizes in two weights, plus serif display sizes.
/// Use these instead of literal sizes; pick by role, not by look.
enum KiviType {
    /// 12 · metadata, timestamps, counters, chart labels.
    static let caption = KiviTheme.body(12)
    static let captionStrong = KiviTheme.medium(12)
    /// 13 · secondary explanations, helper text, compact controls.
    static let footnote = KiviTheme.body(13)
    static let footnoteStrong = KiviTheme.medium(13)
    /// 14 · default UI text, descriptions and empty states.
    static let body = KiviTheme.body(14)
    static let bodyStrong = KiviTheme.medium(14)
    /// 16 · reading text and row titles.
    static let callout = KiviTheme.body(16)
    static let calloutStrong = KiviTheme.medium(16)
    /// 18 · panel and dialog titles, prominent inputs.
    static let title = KiviTheme.medium(18)
    static let titleRegular = KiviTheme.body(18)
    /// 22 · drawer and section headlines.
    static let headline = KiviTheme.medium(22)
    static let headlineRegular = KiviTheme.body(22)
    /// 28 serif · confirmation and empty-state headings.
    static let display = KiviTheme.serif(28)
}

/// Spacing scale on a 4-point grid, with 2 and 6 for hairline adjustments.
/// Use these for stack spacing and padding; frame sizes are not spacing.
enum KiviSpace {
    static let s2: CGFloat = 2
    static let s4: CGFloat = 4
    static let s6: CGFloat = 6
    static let s8: CGFloat = 8
    static let s12: CGFloat = 12
    static let s16: CGFloat = 16
    static let s20: CGFloat = 20
    static let s24: CGFloat = 24
    static let s32: CGFloat = 32
    static let s40: CGFloat = 40
    static let s48: CGFloat = 48
    static let s64: CGFloat = 64
}

/// Three corner radii: small controls, cards, panels. Nested shapes step down a level.
enum KiviRadius {
    static let control: CGFloat = 8
    static let card: CGFloat = 12
    static let panel: CGFloat = 16
}

extension KiviTheme {
    /// The single destructive colour.
    static let danger = adaptive(NSColor(red: 0.95, green: 0.49, blue: 0.44, alpha: 1), NSColor(red: 0.70, green: 0.17, blue: 0.14, alpha: 1))
    /// Neutral tint for fills and hover states: white on dark, black on light.
    static let wash = adaptive(.white, .black)
    /// Label colour on a filled primary button.
    static let onPrimary = Color(red: 0.043, green: 0.055, blue: 0.039)
}

/// Fixed fill strengths for neutral surfaces, so hover and press read the same everywhere.
enum KiviTint {
    static let rest = 0.065
    static let hover = 0.10
    static let pressed = 0.14
    static let subtleHover = 0.055
}

/// The one Kivi button. Hierarchy comes from `kind`, never from ad hoc styling:
/// - `.primary`: the single main action in a view.
/// - `.secondary`: a supporting action; a soft tint, no border.
/// - `.quiet`: low-emphasis actions such as cancel, show more and edit.
/// - `.destructive`: removes something. A `role: .destructive` button gets this automatically.
/// - `.row`: a full-width list item or menu choice.
/// Selected states use `KiviChoiceStyle`, never a primary button.
struct KiviButton: ButtonStyle {
    enum Kind: CaseIterable { case primary, secondary, quiet, destructive, row }
    enum Size: CaseIterable { case small, regular }
    /// Primary fill. `.ink` is the monochrome variant used on the For You conversation.
    enum Tint { case brand, ink }

    var kind: Kind = .secondary
    /// nil follows `kiviButtonSize` from the environment (regular unless a container sets it).
    var size: Size? = nil
    var tint: Tint = .brand
    @Environment(\.kiviButtonSize) private var environmentSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.kiviReduceMotion) private var appReduceMotion
    @State private var isHovering = false

    init(_ kind: Kind = .secondary, size: Size? = nil, tint: Tint = .brand) {
        self.kind = kind; self.size = size; self.tint = tint
    }
    init(primary: Bool) { self.init(primary ? .primary : .secondary) }

    func makeBody(configuration: Configuration) -> some View {
        let resolved: Kind = configuration.role == .destructive && kind != .primary ? .destructive : kind
        let reduce = systemReduceMotion || appReduceMotion
        return KiviButtonChrome(kind: resolved, size: size ?? environmentSize, tint: tint, hovered: isHovering,
                                pressed: configuration.isPressed, enabled: isEnabled, reduceMotion: reduce) {
            configuration.label
        }
        .onHover { isHovering = $0 }
        .onChange(of: isEnabled) { if !isEnabled { isHovering = false } }
    }
}

private struct KiviButtonSizeKey: EnvironmentKey { static let defaultValue: KiviButton.Size = .regular }
extension EnvironmentValues {
    /// Lets a container such as a settings row make its buttons compact without restyling each one.
    var kiviButtonSize: KiviButton.Size {
        get { self[KiviButtonSizeKey.self] }
        set { self[KiviButtonSizeKey.self] = newValue }
    }
}

/// Renders a button in an explicit state. The style and the component gallery share it.
struct KiviButtonChrome<Label: View>: View {
    let kind: KiviButton.Kind
    let size: KiviButton.Size
    var tint: KiviButton.Tint = .brand
    let hovered: Bool
    let pressed: Bool
    let enabled: Bool
    var reduceMotion = false
    @ViewBuilder var label: () -> Label
    @Environment(\.colorScheme) private var scheme

    private var isHovered: Bool { enabled && hovered }
    private var isPressed: Bool { enabled && pressed }
    private var height: CGFloat { size == .small ? 26 : 32 }
    private var horizontalPadding: CGFloat {
        switch (kind, size) {
        case (.quiet, .small), (.row, .small): 8
        case (.quiet, .regular), (.row, .regular), (_, .small): 10
        default: 14
        }
    }
    private var font: Font {
        if kind == .row { return KiviTheme.body(size == .small ? 13 : 14) }
        return KiviTheme.medium(size == .small ? 12 : 13)
    }
    private var foreground: Color {
        switch kind {
        case .primary: tint == .ink ? KiviTheme.background : KiviTheme.onPrimary
        case .secondary, .row: KiviTheme.ink
        case .quiet: isHovered || isPressed ? KiviTheme.ink : KiviTheme.muted
        case .destructive: KiviTheme.danger
        }
    }
    private var fill: Color {
        switch kind {
        case .primary: tint == .ink ? KiviTheme.ink : KiviTheme.green
        case .secondary: KiviTheme.wash.opacity(isPressed ? KiviTint.pressed : isHovered ? KiviTint.hover : KiviTint.rest)
        case .quiet, .row: KiviTheme.wash.opacity(isPressed ? KiviTint.hover : isHovered ? KiviTint.subtleHover : 0)
        case .destructive: KiviTheme.danger.opacity(isPressed ? 0.22 : isHovered ? 0.16 : 0.10)
        }
    }
    /// Primary fills lighten on hover and darken on press; the label never changes.
    private var primaryOverlay: Color {
        guard kind == .primary, enabled else { return .clear }
        if isPressed { return Color.black.opacity(scheme == .dark ? 0.14 : 0.10) }
        if isHovered { return Color.white.opacity(scheme == .dark ? 0.10 : 0.12) }
        return .clear
    }

    var body: some View {
        label()
            .font(font)
            .lineLimit(kind == .row ? nil : 1)
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: height)
            .foregroundStyle(foreground)
            .background {
                RoundedRectangle(cornerRadius: KiviRadius.control, style: .continuous).fill(fill)
                    .overlay { RoundedRectangle(cornerRadius: KiviRadius.control, style: .continuous).fill(primaryOverlay) }
            }
            .contentShape(RoundedRectangle(cornerRadius: KiviRadius.control, style: .continuous))
            .opacity(enabled ? 1 : 0.42)
            .scaleEffect(isPressed && !reduceMotion && kind != .row ? 0.97 : 1)
            .animation(reduceMotion ? nil : KiviMotion.hover, value: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: isPressed ? 0.06 : 0.14), value: isPressed)
    }
}

/// One option in a set of mutually exclusive choices. Put several inside `KiviChoiceGroup`.
/// The selected option is raised like a segmented control; it is a state, not an action.
struct KiviChoiceStyle: ButtonStyle {
    var selected: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false
    func makeBody(configuration: Configuration) -> some View {
        KiviChoiceChrome(selected: selected, hovered: isHovering, pressed: configuration.isPressed, enabled: isEnabled) { configuration.label }
            .onHover { isHovering = $0 }
    }
}

struct KiviChoiceChrome<Label: View>: View {
    let selected: Bool
    let hovered: Bool
    let pressed: Bool
    let enabled: Bool
    @ViewBuilder var label: () -> Label
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        label()
            .font(selected ? KiviTheme.medium(13) : KiviTheme.body(13))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .foregroundStyle(selected ? KiviTheme.ink : (enabled && hovered ? KiviTheme.ink : KiviTheme.muted))
            .background {
                RoundedRectangle(cornerRadius: KiviRadius.control - 2, style: .continuous)
                    .fill(selected ? (scheme == .dark ? KiviTheme.wash.opacity(0.17) : Color.white) : KiviTheme.wash.opacity(enabled && (hovered || pressed) ? 0.05 : 0))
                    .shadow(color: .black.opacity(selected && scheme == .light ? 0.10 : 0), radius: 1.5, y: 1)
            }
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.42)
            .animation(KiviMotion.hover, value: hovered)
            .animation(KiviMotion.out(0.16), value: selected)
    }
}

/// The track that holds a row of `KiviChoiceStyle` options.
struct KiviChoiceGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        HStack(spacing: 2) { content() }
            .padding(2)
            .background(KiviTheme.wash.opacity(0.06), in: RoundedRectangle(cornerRadius: KiviRadius.control, style: .continuous))
    }
}
struct BrushUnderline: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 2, y: r.height * 0.25))
        p.addQuadCurve(to: CGPoint(x: r.width - 1, y: 0), control: CGPoint(x: r.width * 0.55, y: r.height * 0.13))
        p.addLine(to: CGPoint(x: r.width - 2, y: r.height * 0.8))
        p.addQuadCurve(to: CGPoint(x: 1, y: r.height * 0.85), control: CGPoint(x: r.width * 0.35, y: r.height * 1.2))
        p.addQuadCurve(to: CGPoint(x: 2, y: r.height * 0.25), control: CGPoint(x: -6, y: r.height * 0.6))
        return p
    }
}
struct PageTitle: View {
    var title: String
    var body: some View {
        Text(title).font(KiviTheme.heading()).tracking(-0.6).fixedSize(horizontal: false, vertical: true)
            .overlay(alignment: .bottomLeading) {
                BrushUnderline().fill(KiviTheme.green.opacity(0.18)).frame(height: 7).offset(y: 2).padding(.trailing, -4)
            }
    }
}
/// Shared native content column measured against the installed app.
struct PageContent<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        content().frame(maxWidth: 980, alignment: .leading)
            .padding(.horizontal, KiviSpace.s32).padding(.top, KiviSpace.s48).padding(.bottom, KiviSpace.s48)
            .frame(maxWidth: .infinity, alignment: .top)
    }
}
struct AppGlyph: View {
    var name: String
    var size: CGFloat = 20
    @State private var icon: NSImage?
    var body: some View {
        Group {
            if let icon { Image(nsImage: icon).resizable().interpolation(.high) }
            else { Image(systemName: name.lowercased().contains("speech") ? "waveform" : "doc.text").resizable().scaledToFit().padding(2).foregroundStyle(KiviTheme.muted) }
        }.frame(width: size, height: size).accessibilityHidden(true)
            .task(id: name) { icon = KiviAppIconCache.shared.icon(for: name) }
    }
}
/// Icon-only actions: a 28-point target that tints on hover and dips on press.
struct KiviIconButtonStyle: ButtonStyle {
    var hoverColor: Color = KiviTheme.ink
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false
    func makeBody(configuration: Configuration) -> some View {
        KiviIconChrome(hovered: isHovering, pressed: configuration.isPressed, enabled: isEnabled, hoverColor: hoverColor) { configuration.label }
            .onHover { isHovering = $0 }
    }
}
struct KiviIconChrome<Label: View>: View {
    let hovered: Bool
    let pressed: Bool
    let enabled: Bool
    var hoverColor: Color = KiviTheme.ink
    @ViewBuilder var label: () -> Label
    private var active: Bool { enabled && (hovered || pressed) }
    var body: some View {
        label()
            .font(.system(size: 15))
            .frame(minWidth: 28, minHeight: 28)
            .foregroundStyle(active ? hoverColor : KiviTheme.muted)
            .background(KiviTheme.wash.opacity(enabled && pressed ? KiviTint.hover : active ? KiviTint.subtleHover : 0),
                        in: RoundedRectangle(cornerRadius: KiviRadius.control - 2, style: .continuous))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.42)
            .animation(KiviMotion.hover, value: active)
    }
}
struct IconButton: View {
    var icon: String
    var label: String
    var hoverColor = KiviTheme.ink
    var action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: icon) }
            .buttonStyle(KiviIconButtonStyle(hoverColor: hoverColor))
            .help(label).accessibilityLabel(label)
    }
}
struct KiviField: View {
    var title: String
    @Binding var text: String
    var body: some View {
        TextField(title, text: $text).textFieldStyle(.plain).font(KiviType.body).padding(KiviSpace.s12)
            .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: KiviRadius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: KiviRadius.control, style: .continuous).stroke(KiviTheme.line))
    }
}
struct KiviTextEditor: View {
    @Binding var text: String
    var prompt: String = ""
    var fontSize: CGFloat = 16
    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty { Text(prompt).font(KiviTheme.body(fontSize)).foregroundStyle(KiviTheme.muted.opacity(0.6)).padding(.horizontal, 6).padding(.top, 8).allowsHitTesting(false) }
            TextEditor(text: $text).font(KiviTheme.body(fontSize)).scrollContentBackground(.hidden).background(.clear).foregroundStyle(KiviTheme.ink)
        }
    }
}

@MainActor final class KiviAppIconCache {
    static let shared = KiviAppIconCache()
    private struct Entry { let image: NSImage?; let expires: Date }
    private var entries: [String: Entry] = [:]
    private var observer: NSObjectProtocol?
    init() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.entries.removeAll() }
        }
    }
    func icon(for name: String) -> NSImage? {
        let now = Date()
        if let cached = entries[name], cached.expires > now { return cached.image }
        let image = resolve(name)
        if entries.count > 256 { entries.removeAll() }
        entries[name] = Entry(image: image, expires: now.addingTimeInterval(60))
        return image
    }
    private func resolve(_ name: String) -> NSImage? {
        let ids = ["Outlook": "com.microsoft.Outlook", "Slack": "com.tinyspeck.slackmacgap", "WhatsApp": "net.whatsapp.WhatsApp", "Signal": "org.whispersystems.signal-desktop", "Cursor": "com.todesktop.230313mzl4w4u92", "Xcode": "com.apple.dt.Xcode", "ChatGPT": "com.openai.chat", "Mail": "com.apple.mail", "Messages": "com.apple.MobileSMS", "Safari": "com.apple.Safari", "Notes": "com.apple.Notes", "Pages": "com.apple.iWork.Pages", "Microsoft Teams": "com.microsoft.teams2", "Teams": "com.microsoft.teams2", "Zoom": "us.zoom.xos", "Terminal": "com.apple.Terminal", "System Settings": "com.apple.systempreferences", "Finder": "com.apple.finder", "Calendar": "com.apple.iCal", "Maps": "com.apple.Maps", "Google Chrome": "com.google.Chrome"]
        let url = ids[name].flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) } ?? URL(fileURLWithPath: "/Applications/\(name).app")
        if FileManager.default.fileExists(atPath: url.path) { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSImage(named: "KiviApp\(name)")
    }
}

/// One wide composition, with its quiet left side reserved for real summary text.
struct KiviSummaryBanner: View {
    @Environment(\.colorScheme) private var colorScheme
    enum ArtworkPlacement: Equatable { case home, insights }
    var subject: String
    var value: String
    var caption: String
    var detail: String? = nil
    var bannerAspectRatio: CGFloat = 3
    var artworkPlacement: ArtworkPlacement = .home
    private static let artworkSubjects = ["words-today", "all-time", "top-app", "time-saved"]
    private var ink: Color { colorScheme == .dark ? Color(red: 1, green: 0.97, blue: 0.86) : Color(red: 0.12, green: 0.20, blue: 0.11) }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 300)) { timeline in
        GeometryReader { geometry in
            let compact = geometry.size.width < 620
            let slot = Int(timeline.date.timeIntervalSince1970 / (6 * 60 * 60))
            let offset = artworkPlacement == .home ? 0 : 1
            let artworkSubject = Self.artworkSubjects[(slot + offset) % Self.artworkSubjects.count]
            ZStack(alignment: .leading) {
                if let url = Bundle.main.url(forResource: "StatsArt-\(colorScheme == .dark ? "night" : "paper")-\(artworkSubject)", withExtension: "png"),
                   let artwork = NSImage(contentsOf: url) {
                    Image(nsImage: artwork).resizable().interpolation(.high)
                        .scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped()
                        .accessibilityHidden(true)
                } else { KiviTheme.panel }
                VStack(alignment: .leading, spacing: compact ? 6 : 9) {
                    Text(value).font(KiviTheme.greeting(compact ? 52 : 70)).tracking(-1.5)
                        .lineLimit(1).minimumScaleFactor(0.55).monospacedDigit()
                    Text(caption).font(KiviTheme.medium(compact ? 14 : 17))
                    if let detail { Text(detail).font(KiviTheme.body(compact ? 13 : 15)) }
                }
                .foregroundStyle(ink)
                .frame(width: geometry.size.width * 0.55, alignment: .leading)
                .padding(.leading, compact ? 22 : 32)
            }
        }
        }
        .aspectRatio(bannerAspectRatio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(KiviTheme.line))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([value, caption, detail].compactMap { $0 }.joined(separator: ", "))
    }
}

/// A page's sections arriving top-down after it opens: a short fade and a 6 pt rise,
/// each step 40 ms behind the one before. Step 0 arrives with the page itself.
/// Use on a page's first few blocks, never on rows inside a list.
struct KiviPageReveal: ViewModifier {
    var step: Int
    @Environment(\.kiviReduceMotion) private var appReduceMotion
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let visible = shown || appReduceMotion || systemReduceMotion
        content.opacity(visible ? 1 : 0).offset(y: visible ? 0 : 6)
            .onAppear {
                guard !shown, !(appReduceMotion || systemReduceMotion) else { return }
                withAnimation(KiviMotion.out(0.3).delay(Double(step) * 0.04)) { shown = true }
            }
    }
}

extension View {
    func kiviReveal(_ step: Int) -> some View { modifier(KiviPageReveal(step: step)) }
}

extension View {
    /// Reports this view's centre in window coordinates (e.g. the button a form grows from).
    func kiviReportCenter(into point: Binding<CGPoint?>) -> some View {
        onGeometryChange(for: CGPoint.self) { proxy in
            let frame = proxy.frame(in: .global)
            return CGPoint(x: frame.midX, y: frame.midY)
        } action: { point.wrappedValue = $0 }
    }
    /// Reports this view's frame in window coordinates (e.g. the area a form overlay covers).
    func kiviReportFrame(into frame: Binding<CGRect>) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame.wrappedValue = $0 }
    }
}

/// Where `point` sits inside `frame`, as a unit point; nil when either is unknown.
func kiviAnchor(_ point: CGPoint?, in frame: CGRect) -> UnitPoint? {
    guard let point, frame.width > 0, frame.height > 0 else { return nil }
    return UnitPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
}

