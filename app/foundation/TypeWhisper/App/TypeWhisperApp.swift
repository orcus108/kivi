import SwiftUI
import AVFoundation
import Combine
import Foundation
import TypeWhisperPluginSDK
@preconcurrency import Sparkle

extension UserDefaults {
    @objc dynamic var showMenuBarIcon: Bool {
        bool(forKey: UserDefaultsKeys.showMenuBarIcon)
    }

    @objc dynamic var dockIconBehaviorWhenMenuBarHidden: String {
        string(forKey: UserDefaultsKeys.dockIconBehaviorWhenMenuBarHidden)
            ?? DockIconBehavior.keepVisible.rawValue
    }
}

extension Notification.Name {
    static let openManagedAppWindow = Notification.Name("openManagedAppWindow")
    static let resetSetupWizardWindow = Notification.Name("resetSetupWizardWindow")
}

enum DockIconBehavior: String, CaseIterable {
    case keepVisible
    case onlyWhileWindowOpen
}

enum DockIconVisibility {
    static func shouldShowDockIcon(
        showMenuBarIcon: Bool,
        dockIconBehavior: DockIconBehavior,
        hasVisibleManagedWindow: Bool,
        hasInteractiveForegroundContent: Bool = false
    ) -> Bool {
        if hasVisibleManagedWindow || hasInteractiveForegroundContent {
            return true
        }

        guard !showMenuBarIcon else { return false }
        return dockIconBehavior == .keepVisible
    }
}

final class ManagedAppReopenSuppression: @unchecked Sendable {
    static let shared = ManagedAppReopenSuppression()

    private let lock = NSLock()
    private let duration: TimeInterval
    private var deadline: Date?

    init(duration: TimeInterval = 1.5) {
        self.duration = duration
    }

    func markBackgroundInteraction(at now: Date = Date()) {
        lock.withLock {
            deadline = now.addingTimeInterval(duration)
        }
    }

    func consumeIfActive(at now: Date = Date()) -> Bool {
        lock.withLock {
            guard let deadline, deadline >= now else {
                self.deadline = nil
                return false
            }
            self.deadline = nil
            return true
        }
    }
}

@MainActor
enum ManagedAppWindowRestoration {
    static func disable(for window: NSWindow) {
        window.isRestorable = false
    }
}

private final class ManagedAppWindowRestorationView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        ManagedAppWindowRestoration.disable(for: window)
    }
}

private struct ManagedAppWindowRestorationAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> ManagedAppWindowRestorationView {
        ManagedAppWindowRestorationView()
    }

    func updateNSView(_ nsView: ManagedAppWindowRestorationView, context: Context) {
        guard let window = nsView.window else { return }
        ManagedAppWindowRestoration.disable(for: window)
    }
}

private extension View {
    func disablesManagedAppWindowRestoration() -> some View {
        background(ManagedAppWindowRestorationAccessor().frame(width: 0, height: 0))
    }
}

struct SettingsManagedAppWindowScene: Scene {
    static let windowTitle = "Kivi Dev"

    let content: AnyView

    var body: some Scene {
        Window(Self.windowTitle, id: "settings") {
            content
                .disablesManagedAppWindowRestoration()
        }
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1503, height: 846)
    }
}

struct SetupManagedAppWindowScene: Scene {
    let content: AnyView

    var body: some Scene {
        Window(String(localized: "TypeWhisper Setup"), id: "setup") {
            content
                .disablesManagedAppWindowRestoration()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 820, height: 560)
    }
}

struct HistoryManagedAppWindowScene: Scene {
    let content: AnyView

    var body: some Scene {
        Window(String(localized: "History"), id: "history") {
            content
                .disablesManagedAppWindowRestoration()
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1180, height: 760)
    }
}

struct ErrorLogManagedAppWindowScene: Scene {
    let content: AnyView

    var body: some Scene {
        Window(String(localized: "Error Log"), id: "errors") {
            content
                .disablesManagedAppWindowRestoration()
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 500, height: 400)
    }
}

@MainActor
protocol ManagedAppWindowSceneConfiguration {
    associatedtype SettingsScene: Scene
    associatedtype SetupScene: Scene
    associatedtype HistoryScene: Scene
    associatedtype ErrorLogScene: Scene

    static func settings(content: AnyView) -> SettingsScene
    static func setup(content: AnyView) -> SetupScene
    static func history(content: AnyView) -> HistoryScene
    static func errorLog(content: AnyView) -> ErrorLogScene
}

enum LegacyManagedAppWindowSceneConfiguration: ManagedAppWindowSceneConfiguration {
    static func settings(content: AnyView) -> some Scene {
        SettingsManagedAppWindowScene(content: content)
    }

    static func setup(content: AnyView) -> some Scene {
        SetupManagedAppWindowScene(content: content)
    }

    static func history(content: AnyView) -> some Scene {
        HistoryManagedAppWindowScene(content: content)
    }

    static func errorLog(content: AnyView) -> some Scene {
        ErrorLogManagedAppWindowScene(content: content)
    }
}

@available(macOS 15.0, *)
struct SuppressedManagedAppWindowScene<Content: Scene>: Scene {
    let content: Content

    var body: some Scene {
        content
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
    }
}

@available(macOS 15.0, *)
enum SuppressedManagedAppWindowSceneConfiguration: ManagedAppWindowSceneConfiguration {
    static func settings(content: AnyView) -> some Scene {
        SettingsManagedAppWindowScene(content: content)
    }

    static func setup(content: AnyView) -> some Scene {
        SuppressedManagedAppWindowScene(content: SetupManagedAppWindowScene(content: content))
    }

    static func history(content: AnyView) -> some Scene {
        SuppressedManagedAppWindowScene(content: HistoryManagedAppWindowScene(content: content))
    }

    static func errorLog(content: AnyView) -> some Scene {
        SuppressedManagedAppWindowScene(content: ErrorLogManagedAppWindowScene(content: content))
    }
}

enum MenuBarIconState {
    static func isRecordingActive(
        dictationState: DictationViewModel.State,
        recorderState: AudioRecorderViewModel.RecorderState
    ) -> Bool {
        dictationState == .recording || recorderState == .recording
    }
}

@MainActor
final class FinderTranscriptionService: NSObject {
    typealias EnqueueFiles = @MainActor ([URL]) -> Void
    typealias PresentFileTranscription = @MainActor () -> Void

    private let enqueueFiles: EnqueueFiles
    private let presentFileTranscription: PresentFileTranscription

    init(
        enqueueFiles: @escaping EnqueueFiles = { FileTranscriptionViewModel.shared.addFiles($0) },
        presentFileTranscription: @escaping PresentFileTranscription = {
            SettingsNavigationCoordinator.shared.navigate(to: .fileTranscription)
            ManagedAppWindowOpener.shared.open(id: "settings")
        }
    ) {
        self.enqueueFiles = enqueueFiles
        self.presentFileTranscription = presentFileTranscription
    }

    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [NSURL]
        return FileTranscriptionViewModel.supportedFileURLs(objects?.map { $0 as URL } ?? [])
    }

    @discardableResult
    func handle(_ pasteboard: NSPasteboard) -> String? {
        let urls = Self.fileURLs(from: pasteboard)
        guard !urls.isEmpty else {
            return "No supported audio or video files were selected."
        }

        enqueueFiles(urls)
        presentFileTranscription()
        return nil
    }

    @objc(transcribeFiles:userData:error:)
    func transcribeFiles(
        _ pasteboard: NSPasteboard,
        userData _: String?,
        error errorPointer: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) {
        if let errorMessage = handle(pasteboard) {
            errorPointer?.pointee = errorMessage as NSString
        }
    }
}

private struct MenuBarExtraLabel: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var dictation = DictationViewModel.shared
    @ObservedObject private var recorder = AudioRecorderViewModel.shared

    private var title: String {
        "Kivi Dev"
    }

    private var isRecordingActive: Bool {
        MenuBarIconState.isRecordingActive(
            dictationState: dictation.state,
            recorderState: recorder.state
        )
    }

    var body: some View {
        Image(nsImage: MenuBarLogoMarkImage.image)
            .resizable()
            .renderingMode(.template)
            .frame(width: 18, height: 18)
            .overlay(alignment: .bottomTrailing) {
                if isRecordingActive {
                    Circle().fill(Color.red).frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(
                isRecordingActive
                    ? Text(String(localized: "Recording..."))
                    : Text(String(localized: "Idle"))
            )
            .onAppear {
                ManagedAppWindowOpener.shared.openWindow = openWindow
            }
            .onReceive(NotificationCenter.default.publisher(for: .openManagedAppWindow)) { notification in
                guard let id = notification.userInfo?["id"] as? String else { return }
                ManagedAppWindowOpener.shared.openWindow = openWindow
                openWindow(id: id)
            }
    }
}

private struct ManagedWindowOpenerRegistrar: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        EmptyView()
            .onAppear {
                ManagedAppWindowOpener.shared.openWindow = openWindow
            }
    }
}

enum MenuBarLogoMarkImage {
    static let size = CGSize(width: 18, height: 18)
    static let image: NSImage = {
        let logo = KiviTheme.image("MenuBarLogo") ?? KiviTheme.image("AppIcon")
        return silhouette(from: logo)
    }()

    /// Extract the green bird from the existing artwork, excluding its dark tile.
    /// Keep the bird's eye transparent and preserve antialiased outline pixels.
    static func silhouette(from logo: NSImage?) -> NSImage {
        let result = NSImage(size: size)
        guard let logo, let cgImage = logo.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: cgImage.width,
                  pixelsHigh: cgImage.height, bitsPerSample: 8, samplesPerPixel: 4,
                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                  bytesPerRow: cgImage.width * 4, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: pixels) else {
            result.isTemplate = true
            return result
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            .draw(in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        NSGraphicsContext.restoreGraphicsState()
        // Work on the premultiplied RGBA bytes directly: per-pixel NSColor reads and writes
        // cost ~40 ms at launch for a 256-pixel logo. Same arithmetic on unpremultiplied values.
        if let data = pixels.bitmapData {
            let bytesPerRow = pixels.bytesPerRow
            for y in 0..<pixels.pixelsHigh {
                let row = data + y * bytesPerRow
                for x in 0..<pixels.pixelsWide {
                    let pixel = row + x * 4
                    let alpha = Double(pixel[3]) / 255
                    var coverage = 0.0
                    if alpha > 0 {
                        let red = Double(pixel[0]) / 255 / alpha, green = Double(pixel[1]) / 255 / alpha
                        let blue = Double(pixel[2]) / 255 / alpha
                        coverage = min(1, max(0, (green - max(red, blue) - 0.02) / 0.10)) * alpha
                    }
                    pixel[0] = 0; pixel[1] = 0; pixel[2] = 0
                    pixel[3] = UInt8((coverage * 255).rounded())
                }
            }
        }
        pixels.size = size
        result.addRepresentation(pixels)
        result.isTemplate = true
        return result
    }

}

struct TypeWhisperApp<WindowConfiguration: ManagedAppWindowSceneConfiguration>: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @AppStorage(UserDefaultsKeys.showMenuBarIcon) private var showMenuBarIcon = true
    var body: some Scene {
        MenuBarExtra(isInserted: $showMenuBarIcon) {
            menuBarContent
        } label: {
            if AppConstants.isRunningTests {
                EmptyView()
            } else {
                MenuBarExtraLabel()
            }
        }
        .menuBarExtraStyle(.menu)
        .commands {
            CommandGroup(after: .appInfo) {
                ManagedWindowOpenerRegistrar()
            }
            PluginAppCommands(pluginManager: ServiceContainer.shared.pluginManager)
            CommandMenu("Kivi") {
                Button("Record / stop") { AppModel.shared.toggleRecording() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Cancel take") { AppModel.shared.cancelRecording() }
                Button("Center pill") {
                    MenuBarActionDispatcher.performAfterMenuDismissal {
                        NotificationCenter.default.post(name: .centerRecordingPill, object: nil)
                    }
                }
                Divider()
                Button("Clean up & save writing pad") { AppModel.shared.processDraft() }.keyboardShortcut(.return, modifiers: [.command])
                Button("Rewrite writing pad…") { AppModel.shared.openEditor() }.keyboardShortcut("e", modifiers: [.command, .shift])
                Menu("Rewrite in style") { ForEach(AppModel.shared.saved.styles) { style in Button(style.name) { AppModel.shared.applyStyle(style) } } }
                Button("Copy writing pad") { AppModel.shared.copy(AppModel.shared.draft) }
                Divider()
                Button("Settings…") { AppModel.shared.page = .settings; ManagedAppWindowOpener.shared.open(id: "settings") }.keyboardShortcut(",")
                Button("Advanced tools…") { AppModel.shared.openAdvanced() }
            }

        }

        WindowConfiguration.settings(content: AnyView(settingsContent))
        WindowConfiguration.setup(content: AnyView(setupContent))
        WindowConfiguration.history(content: AnyView(historyContent))
        WindowConfiguration.errorLog(content: AnyView(errorLogContent))
    }

    @ViewBuilder
    private var menuBarContent: some View {
        if AppConstants.isRunningTests {
            EmptyView()
        } else {
            MenuBarView()
        }
    }

    @ViewBuilder
    private var settingsContent: some View {
        if AppConstants.isRunningTests { EmptyView() } else { KiviRootHost() }
    }

    @ViewBuilder
    private var setupContent: some View {
        if AppConstants.isRunningTests {
            EmptyView()
        } else {
            SetupWizardView()
        }
    }

    @ViewBuilder
    private var historyContent: some View {
        if AppConstants.isRunningTests {
            EmptyView()
        } else {
            HistoryView()
        }
    }

    @ViewBuilder
    private var errorLogContent: some View {
        if AppConstants.isRunningTests {
            EmptyView()
        } else {
            ErrorLogView()
        }
    }

    init() {
        guard !AppConstants.isRunningTests else { return }

        KiviTheme.registerFonts()
        LaunchSignposts.beginLaunch()

        // Trigger ServiceContainer initialization
        let serviceContainer = LaunchSignposts.signposter.withIntervalSignpost("Launch.serviceContainer") {
            ServiceContainer.shared
        }
        SettingsNavigationCoordinator.shared = SettingsNavigationCoordinator()
        WorkflowsNavigationCoordinator.shared = WorkflowsNavigationCoordinator()

        Task { @MainActor in
            await serviceContainer.initialize()
        }
    }

}

@MainActor
final class ActivationSourceTracker {
    static let shared = ActivationSourceTracker()

    private(set) var lastExternalApplication: NSRunningApplication?

    func recordActivation(_ application: NSRunningApplication?) {
        guard let application else { return }
        if application.processIdentifier == NSRunningApplication.current.processIdentifier {
            return
        }
        lastExternalApplication = application
    }
}

@MainActor
final class ManagedAppWindowOpener {
    static let shared = ManagedAppWindowOpener()

    var openWindow: OpenWindowAction?

    func open(id: String) {
        open(id: id, remainingAttempts: 10)
    }

    private func open(id: String, remainingAttempts: Int) {
        let sourceApplication = sourceApplicationForActivation()
        NSApp.setActivationPolicy(.regular)

        if let existingWindow = managedWindow(id: id) {
            reopenExistingWindow(existingWindow, sourceApplication: sourceApplication)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.reopenExistingWindow(existingWindow, sourceApplication: sourceApplication)
            }
            return
        }

        if let openWindow {
            openWindow(id: id)
        } else {
            NotificationCenter.default.post(
                name: .openManagedAppWindow,
                object: nil,
                userInfo: ["id": id]
            )
            if remainingAttempts > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    self.open(id: id, remainingAttempts: remainingAttempts - 1)
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard let window = self.managedWindow(id: id) else { return }
            self.reopenExistingWindow(window, sourceApplication: sourceApplication)
        }
    }

    private func sourceApplicationForActivation() -> NSRunningApplication? {
        ActivationSourceTracker.shared.lastExternalApplication
            ?? NSWorkspace.shared.frontmostApplication
    }

    private func managedWindow(id: String) -> NSWindow? {
        NSApp.windows.first(where: {
            $0.identifier?.rawValue.localizedCaseInsensitiveContains(id) == true
        })
    }

    private func reopenExistingWindow(_ window: NSWindow, sourceApplication: NSRunningApplication?) {
        NSApp.unhide(nil)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        requestActivation(from: sourceApplication)
    }

    private func requestActivation(from sourceApplication: NSRunningApplication?) {
        let currentApplication = NSRunningApplication.current

        guard let sourceApplication,
              sourceApplication.processIdentifier != currentApplication.processIdentifier else {
            forceActivateCurrentApplication(currentApplication)
            return
        }

        let activated = currentApplication.activate(from: sourceApplication)
        if !activated {
            forceActivateCurrentApplication(currentApplication)
        }
    }

    private func forceActivateCurrentApplication(_ application: NSRunningApplication) {
        _ = application.activate()
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - App Delegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
    private var indicatorCoordinator: IndicatorCoordinator?
    private var translationHostWindow: NSWindow?
    private var menuBarIconObserver: NSKeyValueObservation?
    private var dockIconBehaviorObserver: NSKeyValueObservation?
    private var appActivationObserver: NSObjectProtocol?
    private var workspaceWakeObserver: NSObjectProtocol?
    private var hasInteractiveForegroundContent = false
    private let finderTranscriptionService = FinderTranscriptionService()
    private lazy var updaterController = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)

    var updateChecker: UpdateChecker {
        // This private Intent build is updated from our source, never upstream binaries.
        UpdateChecker(canCheckForUpdates: { false }, checkForUpdates: {}, resetUpdateCycleAfterSettingsChange: {})
    }

    private var showMenuBarIconPreference: Bool {
        UserDefaults.standard.object(forKey: UserDefaultsKeys.showMenuBarIcon) as? Bool ?? true
    }

    private var dockIconBehaviorPreference: DockIconBehavior {
        DockIconBehavior(rawValue: UserDefaults.standard.dockIconBehaviorWhenMenuBarHidden) ?? .keepVisible
    }

    private var shouldShowDockIcon: Bool {
        DockIconVisibility.shouldShowDockIcon(
            showMenuBarIcon: showMenuBarIconPreference,
            dockIconBehavior: dockIconBehaviorPreference,
            hasVisibleManagedWindow: hasVisibleManagedWindow,
            hasInteractiveForegroundContent: hasInteractiveForegroundContent
        )
    }

    static func registerDefaultUserDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            UserDefaultsKeys.showMenuBarIcon: true,
            UserDefaultsKeys.dockIconBehaviorWhenMenuBarHidden: DockIconBehavior.keepVisible.rawValue,
            UserDefaultsKeys.updateChannel: AppConstants.defaultReleaseChannel.rawValue,
            UserDefaultsKeys.appFormattingEnabled: true,
            UserDefaultsKeys.stripFinalPeriodFromStandaloneValuesEnabled: true,
            UserDefaultsKeys.transcriptionNumberNormalizationEnabled: true,
            UserDefaultsKeys.transcriptionNumberNormalizationMinimumValue: TranscriptionNormalizationService.defaultNumberNormalizationMinimumValue,
            TargetAppCorrectionLearningService.localEnabledKey: true,
            UserDefaultsKeys.targetAppCorrectionLearningEnabled: false,
            UserDefaultsKeys.calendarMeetingStartMode: CalendarMeetingStartMode.off.rawValue,
            UserDefaultsKeys.calendarMeetingAutoStopEnabled: false,
            UserDefaultsKeys.calendarMeetingSuppressedOccurrenceDigests: [String](),
            UserDefaultsKeys.calendarMeetingReminderRequestDigests: [String](),
            UserDefaultsKeys.calendarMeetingNotificationsConfigured: false,
            UserDefaultsKeys.dictationRecoveryRetentionDays: DictationRecoveryRetentionPolicy.defaultPolicy.rawValue
        ])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.registerDefaultUserDefaults()

        guard !AppConstants.isRunningTests else {
            return
        }

        let signposter = LaunchSignposts.signposter
        let didFinishLaunchingState = signposter.beginInterval("Launch.didFinishLaunching")
        defer { signposter.endInterval("Launch.didFinishLaunching", didFinishLaunchingState) }

        ServiceContainer.shared.calendarMeetingAutomationController
            .installNotificationRouterIfNeeded()

        NSApp.servicesProvider = finderTranscriptionService
        NSUpdateDynamicServices()

        UpdateChecker.shared = updateChecker
        applyActivationPolicy()

        let coordinator = IndicatorCoordinator(
            countdownModel: ServiceContainer.shared.calendarMeetingCountdownModel
        )
        coordinator.startObserving()
        indicatorCoordinator = coordinator

        #if canImport(Translation)
        if #available(macOS 15, *), let ts = ServiceContainer.shared.translationService as? TranslationService {
            translationHostWindow = TranslationHostWindow(translationService: ts)
            ts.setInteractiveHostMode = { [weak self] enabled in
                guard let self else { return }
                (self.translationHostWindow as? TranslationHostWindow)?.setInteractiveMode(enabled)
                self.hasInteractiveForegroundContent = enabled
                self.applyActivationPolicy(activate: enabled)
            }
        }
        #endif

        // Workflow palette hotkey - opens the standalone workflow palette panel
        ServiceContainer.shared.hotkeyService.onPromptPaletteToggle = {
            DictationViewModel.shared.triggerWorkflowPalette()
        }
        ServiceContainer.shared.hotkeyService.onRecentTranscriptionsToggle = {
            DictationViewModel.shared.triggerRecentTranscriptionsPalette()
        }
        ServiceContainer.shared.hotkeyService.onCopyLastTranscription = {
            DictationViewModel.shared.copyLastTranscriptionToClipboard()
        }
        ServiceContainer.shared.hotkeyService.onPasteLastTranscription = {
            DictationViewModel.shared.pasteLastTranscription()
        }
        ServiceContainer.shared.hotkeyService.onUndoLastDictation = {
            DictationViewModel.shared.undoLastDictation()
        }
        ServiceContainer.shared.hotkeyService.onRestoreRawTranscript = {
            DictationViewModel.shared.restoreRawTranscript()
        }
        ServiceContainer.shared.hotkeyService.onRecorderToggle = {
            AudioRecorderViewModel.shared.toggleRecording()
        }

        // Observe appearance preference changes
        menuBarIconObserver = UserDefaults.standard.observe(\.showMenuBarIcon, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.applyActivationPolicy()
            }
        }
        dockIconBehaviorObserver = UserDefaults.standard.observe(\.dockIconBehaviorWhenMenuBarHidden, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.applyActivationPolicy()
            }
        }

        appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { notification in
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in
                ActivationSourceTracker.shared.recordActivation(application)
            }
        }

        workspaceWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            PluginHTTPClient.resetSharedSession(reason: "macOS wake")
            Task { @MainActor in
                ServiceContainer.shared.audioRecordingService.handleSystemWake()
                ServiceContainer.shared.calendarMeetingAutomationController.handleWake()
            }
        }

        // Observe settings window lifecycle
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidBecomeKey(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )

        // The controller starts the launch sync itself; this only fills in if it has not run.
        Task { await ServiceContainer.shared.cloudFolderSyncController.syncIfNeeded() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard !AppConstants.isRunningTests else { return }
        ServiceContainer.shared.calendarMeetingAutomationController.handleApplicationBecameActive()
        Task { await ServiceContainer.shared.cloudFolderSyncController.handleApplicationDidBecomeActive() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        KiviPresentationWriter.flush()
        KiviLocalEditorRuntime.shared.stopOwnedServer()
        guard !AppConstants.isRunningTests else { return }
        DictationViewModel._shared?.flushPendingPostInsertionPersistence()
        ServiceContainer.shared.audioRecordingService.waitForPendingRecoveryPreservation()
        ServiceContainer.shared.textInsertionService.flushPendingClipboardRestore()
        ServiceContainer.shared.snippetService.saveDeferredUsageCounts()
        ServiceContainer.shared.dictionaryService.saveDeferredUsageCounts()
        ServiceContainer.shared.calendarMeetingAutomationController.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if ManagedAppReopenSuppression.shared.consumeIfActive() {
            return true
        }
        if !hasVisibleManagedWindow {
            if HomeViewModel.shared.showSetupWizard {
                openSetupWindow()
            } else {
                openSettingsWindow()
            }
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleIncomingURL(url)
        }
    }

    private func openSettingsWindow() {
        ManagedAppWindowOpener.shared.open(id: "settings")
    }

    private func openSetupWindow() {
        ManagedAppWindowOpener.shared.open(id: "setup")
    }

    private func handleIncomingURL(_ url: URL) {
        guard SupporterDiscordService.canHandleCallbackURL(url) else { return }

        openSettingsWindow()

        Task { @MainActor in
            await SupporterDiscordService.shared?.handleCallbackURL(url)
        }
    }

    private func isManagedWindow(_ window: NSWindow) -> Bool {
        if let identifier = window.identifier?.rawValue.lowercased() {
            if identifier.contains("settings")
                || identifier.contains("setup")
                || identifier.contains("history")
                || identifier.contains("errors") {
                return true
            }
        }

        let title = window.title
        return title == SettingsManagedAppWindowScene.windowTitle
            || title == String(localized: "Settings")
            || title == String(localized: "TypeWhisper Setup")
            || title == String(localized: "History")
            || title == String(localized: "Error Log")
    }

    private var hasVisibleManagedWindow: Bool {
        NSApp.windows.contains { isManagedWindow($0) && $0.isVisible }
    }

    private func applyActivationPolicy(activate: Bool = false) {
        let targetPolicy: NSApplication.ActivationPolicy = shouldShowDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != targetPolicy {
            NSApp.setActivationPolicy(targetPolicy)
        }

        if activate {
            NSApp.activate()
        }
    }

    @objc nonisolated private func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isManagedWindow(window), window.isVisible else { return }
            self.applyActivationPolicy(activate: true)
        }
    }

    @objc nonisolated private func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isManagedWindow(window) else { return }
            self.applyActivationPolicy()
        }
    }

    nonisolated func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        AppConstants.effectiveUpdateChannel.sparkleChannels
    }
}
