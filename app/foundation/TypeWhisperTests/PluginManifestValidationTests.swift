import Combine
import SwiftUI
import XCTest
import TypeWhisperPluginSDK
@testable import TypeWhisper

final class PluginManifestValidationTests: XCTestCase {
    func testAllPluginManifestsDecodeAndDeclareCompatibility() throws {
        let manifestURLs = try FileManager.default.contentsOfDirectory(
            at: TestSupport.repoRoot.appendingPathComponent("TypeWhisperPluginSDK/Plugins"),
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
        .map { $0.appendingPathComponent("manifest.json") }
        .filter { FileManager.default.fileExists(atPath: $0.path) }

        XCTAssertFalse(manifestURLs.isEmpty)

        let versionPattern = try NSRegularExpression(pattern: #"^\d+\.\d+(\.\d+)?$"#)
        let hostVersionPattern = try NSRegularExpression(pattern: #"^\d+\.\d+\.\d+$"#)

        for manifestURL in manifestURLs {
            let data = try Data(contentsOf: manifestURL)
            let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)

            XCTAssertFalse(manifest.id.isEmpty, manifestURL.lastPathComponent)
            XCTAssertFalse(manifest.name.isEmpty, manifestURL.lastPathComponent)
            XCTAssertFalse(manifest.principalClass.isEmpty, manifestURL.lastPathComponent)
            let minHostVersion = try XCTUnwrap(manifest.minHostVersion, manifestURL.lastPathComponent)
            let minHostRange = NSRange(location: 0, length: minHostVersion.utf16.count)
            XCTAssertEqual(
                hostVersionPattern.firstMatch(in: minHostVersion, range: minHostRange)?.range,
                minHostRange,
                "\(manifestURL.lastPathComponent) must declare a stable three-component host version"
            )
            XCTAssertNotEqual(
                PluginRegistryService.compareVersions(minHostVersion, "1.7.0"),
                .orderedAscending,
                "\(manifestURL.lastPathComponent) must require TypeWhisper 1.7.0 or newer"
            )
            XCTAssertTrue(
                PluginSDKCompatibility.isCompatible(manifestVersion: manifest.sdkCompatibilityVersion, isBundled: false),
                manifestURL.lastPathComponent
            )
            let importPlugins = ["com.typewhisper.canary", "com.typewhisper.qwen3", "com.typewhisper.granite", "com.typewhisper.voxtral"]
            if importPlugins.contains(manifest.id) {
                XCTAssertEqual(manifest.sdkCompatibilityVersion, PluginSDKCompatibility.modelImportVersion)
            }

            let range = NSRange(location: 0, length: manifest.version.utf16.count)
            XCTAssertEqual(versionPattern.firstMatch(in: manifest.version, range: range)?.range, range, manifest.version)
        }
    }

    func testOptionalPluginManifestLinksUseAbsoluteHTTPURLs() throws {
        let manifestURLs = try FileManager.default.contentsOfDirectory(
            at: TestSupport.repoRoot.appendingPathComponent("TypeWhisperPluginSDK/Plugins"),
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
        .map { $0.appendingPathComponent("manifest.json") }
        .filter { FileManager.default.fileExists(atPath: $0.path) }

        XCTAssertFalse(manifestURLs.isEmpty)

        for manifestURL in manifestURLs {
            let data = try Data(contentsOf: manifestURL)
            let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)

            for urlString in [manifest.detailsURL, manifest.homepageURL].compactMap({ $0 }) {
                let components = URLComponents(string: urlString)
                let scheme = components?.scheme?.lowercased()
                XCTAssertTrue(
                    scheme == "https" || scheme == "http",
                    "\(manifestURL.lastPathComponent): \(urlString)"
                )
                XCTAssertNotNil(components?.host, "\(manifestURL.lastPathComponent): \(urlString)")
            }

            for urlString in [manifest.iconURL, manifest.iconDarkURL].compactMap({ $0 }) {
                let components = URLComponents(string: urlString)
                XCTAssertEqual(components?.scheme?.lowercased(), "https", "\(manifestURL.lastPathComponent): \(urlString)")
                XCTAssertNotNil(components?.host, "\(manifestURL.lastPathComponent): \(urlString)")
            }
        }
    }

    @MainActor
    func testNotifyPluginStateChangedIncrementsReadinessRevisionAndNotifiesObservers() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(appSupportDirectory) }

        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let initialRevision = manager.readinessRevision
        let notification = expectation(description: "plugin manager publishes readiness change")

        let cancellable = manager.objectWillChange.sink {
            notification.fulfill()
        }

        manager.notifyPluginStateChanged()

        XCTAssertEqual(manager.readinessRevision, initialRevision + 1)
        wait(for: [notification], timeout: 1)
        withExtendedLifetime(cancellable) {}
    }
}

@MainActor
final class PluginUserInterfaceContributionTests: XCTestCase {
    private final class MockPlugin: NSObject, TypeWhisperPlugin, PluginUserInterfaceProviding, @unchecked Sendable {
        static let pluginId = "com.typewhisper.tests.user-interface"
        static let pluginName = "User Interface Test"

        private(set) var performedCommandIds: [String] = []

        required override init() {}

        func activate(host: HostServices) {}
        func deactivate() {}

        var appMenuCommands: [PluginCommandDescriptor] {
            [PluginCommandDescriptor(id: "open", title: "Open Player", systemImageName: "play.circle")]
        }

        var primaryMenuBarCommands: [PluginCommandDescriptor] {
            [PluginCommandDescriptor(id: "pause", title: "Pause Player")]
        }

        var settingsSidebarItems: [PluginSettingsSidebarItemDescriptor] {
            [PluginSettingsSidebarItemDescriptor(id: "player", title: "Player", systemImageName: "play.rectangle")]
        }

        func settingsSidebarView(for itemId: String) -> AnyView? {
            itemId == "player" ? AnyView(Text("Player")) : nil
        }

        func performPluginCommand(_ commandId: String) {
            performedCommandIds.append(commandId)
        }
    }

    func testManagerExposesUserInterfaceContributionsFromEnabledPluginsOnly() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory(prefix: "PluginUserInterface")
        defer { TestSupport.remove(appSupportDirectory) }
        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let enabledPlugin = MockPlugin()
        let disabledPlugin = MockPlugin()
        manager.loadedPlugins = [
            loadedPlugin(enabledPlugin, id: "com.typewhisper.tests.ui.enabled", enabled: true, source: appSupportDirectory),
            loadedPlugin(disabledPlugin, id: "com.typewhisper.tests.ui.disabled", enabled: false, source: appSupportDirectory),
        ]

        XCTAssertEqual(manager.userInterfaceContributions.count, 1)
        let contribution = try XCTUnwrap(manager.userInterfaceContributions.first)

        XCTAssertEqual(contribution.pluginId, "com.typewhisper.tests.ui.enabled")
        XCTAssertEqual(contribution.pluginName, "User Interface Test")
        XCTAssertEqual(contribution.appMenuCommands.map(\.id), ["open"])
        XCTAssertEqual(contribution.primaryMenuBarCommands.map(\.id), ["pause"])
        XCTAssertEqual(contribution.settingsSidebarItems.map(\.id), ["player"])
        XCTAssertNotNil(manager.settingsSidebarView(
            pluginId: "com.typewhisper.tests.ui.enabled",
            itemId: "player"
        ))
        XCTAssertNil(manager.settingsSidebarView(
            pluginId: "com.typewhisper.tests.ui.disabled",
            itemId: "player"
        ))
    }

    func testManagerRoutesCommandsOnlyToEnabledContributingPlugin() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory(prefix: "PluginUserInterfaceActions")
        defer { TestSupport.remove(appSupportDirectory) }
        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let plugin = MockPlugin()
        manager.loadedPlugins = [
            loadedPlugin(plugin, id: "com.typewhisper.tests.ui.actions", enabled: true, source: appSupportDirectory)
        ]

        XCTAssertTrue(manager.performPluginCommand(pluginId: "com.typewhisper.tests.ui.actions", commandId: "open"))
        XCTAssertEqual(plugin.performedCommandIds, ["open"])
        XCTAssertFalse(manager.performPluginCommand(pluginId: "missing", commandId: "open"))
    }

    private func loadedPlugin(
        _ plugin: MockPlugin,
        id: String,
        enabled: Bool,
        source: URL
    ) -> LoadedPlugin {
        LoadedPlugin(
            manifest: PluginManifest(
                id: id,
                name: MockPlugin.pluginName,
                version: "1.0.0",
                principalClass: "MockPlugin"
            ),
            instance: plugin,
            bundle: Bundle.main,
            sourceURL: source,
            isEnabled: enabled
        )
    }
}

@MainActor
final class PluginDownloadedModelManagementTests: XCTestCase {
    private final class MockDownloadedModelPlugin: NSObject, TypeWhisperPlugin, PluginDownloadedModelManaging, PluginSettingsActivityReporting, @unchecked Sendable {
        static let pluginId = "com.typewhisper.tests.downloaded-models"
        static let pluginName = "Downloaded Models Test Plugin"

        var downloadedModels: [PluginModelInfo]
        var currentSettingsActivity: PluginSettingsActivity?
        var shouldFailDeletion = false
        var shouldSuspendDeletion = false
        var deletionDidStart: (() -> Void)?
        private var deletionResume: CheckedContinuation<Void, Never>?
        private(set) var deletedModelIds: [String] = []
        private(set) var didDeactivate = false

        required override init() {
            self.downloadedModels = []
            super.init()
        }

        init(downloadedModels: [PluginModelInfo]) {
            self.downloadedModels = downloadedModels
            super.init()
        }

        func activate(host: HostServices) {}

        func deactivate() {
            didDeactivate = true
        }

        func deleteDownloadedModel(_ modelId: String) async throws {
            if shouldFailDeletion {
                throw NSError(
                    domain: "PluginDownloadedModelManagementTests",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Deletion failed"]
                )
            }

            deletionDidStart?()
            if shouldSuspendDeletion {
                await withCheckedContinuation { continuation in
                    deletionResume = continuation
                }
            }

            deletedModelIds.append(modelId)
            downloadedModels.removeAll { $0.id == modelId }
        }

        func resumeDeletion() {
            deletionResume?.resume()
            deletionResume = nil
        }
    }

    func testDeletingOneOfMultipleDownloadedModelsKeepsPluginEnabled() async throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory(prefix: "PluginDownloadedModels")
        defer { TestSupport.remove(appSupportDirectory) }

        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let plugin = MockDownloadedModelPlugin(downloadedModels: [
            PluginModelInfo(id: "small", displayName: "Small", downloaded: true),
            PluginModelInfo(id: "large", displayName: "Large", downloaded: true),
        ])
        manager.loadedPlugins = [
            try makeLoadedPlugin(
                plugin: plugin,
                pluginId: "com.typewhisper.tests.downloaded.multiple",
                directory: appSupportDirectory
            )
        ]

        let initialRevision = manager.readinessRevision

        try await manager.deleteDownloadedModel(
            pluginId: "com.typewhisper.tests.downloaded.multiple",
            modelId: "small"
        )

        XCTAssertEqual(plugin.deletedModelIds, ["small"])
        XCTAssertEqual(plugin.downloadedModels.map(\.id), ["large"])
        XCTAssertEqual(manager.loadedPlugins.first?.isEnabled, true)
        XCTAssertFalse(plugin.didDeactivate)
        XCTAssertEqual(manager.readinessRevision, initialRevision + 1)
    }

    func testDeletingLastDownloadedModelDisablesPlugin() async throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory(prefix: "PluginDownloadedModels")
        defer { TestSupport.remove(appSupportDirectory) }

        let pluginId = "com.typewhisper.tests.downloaded.single"
        let defaultsKey = "plugin.\(pluginId).enabled"
        let originalValue = UserDefaults.standard.object(forKey: defaultsKey)
        defer { restoreDefault(key: defaultsKey, value: originalValue) }

        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let plugin = MockDownloadedModelPlugin(downloadedModels: [
            PluginModelInfo(id: "only", displayName: "Only", downloaded: true)
        ])
        manager.loadedPlugins = [
            try makeLoadedPlugin(plugin: plugin, pluginId: pluginId, directory: appSupportDirectory)
        ]

        try await manager.deleteDownloadedModel(pluginId: pluginId, modelId: "only")

        XCTAssertEqual(plugin.deletedModelIds, ["only"])
        XCTAssertTrue(plugin.downloadedModels.isEmpty)
        XCTAssertEqual(manager.loadedPlugins.first?.isEnabled, false)
        XCTAssertTrue(plugin.didDeactivate)
        XCTAssertEqual(UserDefaults.standard.bool(forKey: defaultsKey), false)
    }

    func testDeletionFailureDoesNotDisablePluginOrDropModel() async throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory(prefix: "PluginDownloadedModels")
        defer { TestSupport.remove(appSupportDirectory) }

        let pluginId = "com.typewhisper.tests.downloaded.failure"
        let defaultsKey = "plugin.\(pluginId).enabled"
        let originalValue = UserDefaults.standard.object(forKey: defaultsKey)
        defer { restoreDefault(key: defaultsKey, value: originalValue) }

        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let plugin = MockDownloadedModelPlugin(downloadedModels: [
            PluginModelInfo(id: "only", displayName: "Only", downloaded: true)
        ])
        plugin.shouldFailDeletion = true
        manager.loadedPlugins = [
            try makeLoadedPlugin(plugin: plugin, pluginId: pluginId, directory: appSupportDirectory)
        ]

        do {
            try await manager.deleteDownloadedModel(pluginId: pluginId, modelId: "only")
            XCTFail("Expected deletion to fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Deletion failed")
        }

        XCTAssertEqual(plugin.downloadedModels.map(\.id), ["only"])
        XCTAssertEqual(manager.loadedPlugins.first?.isEnabled, true)
        XCTAssertFalse(plugin.didDeactivate)
    }

    func testDeletionDuringPluginModelActivityThrowsBusyAndLeavesModel() async throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory(prefix: "PluginDownloadedModels")
        defer { TestSupport.remove(appSupportDirectory) }

        let pluginId = "com.typewhisper.tests.downloaded.busy"
        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let plugin = MockDownloadedModelPlugin(downloadedModels: [
            PluginModelInfo(id: "only", displayName: "Only", downloaded: true)
        ])
        plugin.currentSettingsActivity = PluginSettingsActivity(message: "Downloading model", progress: 0.5)
        manager.loadedPlugins = [
            try makeLoadedPlugin(plugin: plugin, pluginId: pluginId, directory: appSupportDirectory)
        ]

        do {
            try await manager.deleteDownloadedModel(pluginId: pluginId, modelId: "only")
            XCTFail("Expected deletion to be blocked while the plugin reports activity")
        } catch PluginModelManagementError.pluginBusy(let name) {
            XCTAssertEqual(name, "Downloaded Models Test Plugin")
        } catch {
            XCTFail("Expected pluginBusy, got \(error)")
        }

        XCTAssertEqual(plugin.downloadedModels.map(\.id), ["only"])
        XCTAssertTrue(plugin.deletedModelIds.isEmpty)
        XCTAssertEqual(manager.loadedPlugins.first?.isEnabled, true)
        XCTAssertFalse(plugin.didDeactivate)
    }

    func testConcurrentDeletionForSamePluginThrowsBusy() async throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory(prefix: "PluginDownloadedModels")
        defer { TestSupport.remove(appSupportDirectory) }

        let pluginId = "com.typewhisper.tests.downloaded.concurrent"
        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let plugin = MockDownloadedModelPlugin(downloadedModels: [
            PluginModelInfo(id: "one", displayName: "One", downloaded: true),
            PluginModelInfo(id: "two", displayName: "Two", downloaded: true),
        ])
        plugin.shouldSuspendDeletion = true
        let deletionStarted = expectation(description: "first deletion started")
        plugin.deletionDidStart = {
            deletionStarted.fulfill()
        }
        manager.loadedPlugins = [
            try makeLoadedPlugin(plugin: plugin, pluginId: pluginId, directory: appSupportDirectory)
        ]

        let firstDeletion = Task {
            try await manager.deleteDownloadedModel(pluginId: pluginId, modelId: "one")
        }
        await fulfillment(of: [deletionStarted], timeout: 1)

        do {
            try await manager.deleteDownloadedModel(pluginId: pluginId, modelId: "two")
            XCTFail("Expected concurrent deletion to be blocked")
        } catch PluginModelManagementError.pluginBusy(let name) {
            XCTAssertEqual(name, "Downloaded Models Test Plugin")
        } catch {
            XCTFail("Expected pluginBusy, got \(error)")
        }

        plugin.resumeDeletion()
        try await firstDeletion.value

        XCTAssertEqual(plugin.deletedModelIds, ["one"])
        XCTAssertEqual(plugin.downloadedModels.map(\.id), ["two"])
        XCTAssertEqual(manager.loadedPlugins.first?.isEnabled, true)
        XCTAssertFalse(plugin.didDeactivate)
    }

    private func makeLoadedPlugin(
        plugin: MockDownloadedModelPlugin,
        pluginId: String,
        directory: URL
    ) throws -> LoadedPlugin {
        let bundleURL = directory.appendingPathComponent("\(pluginId).bundle", isDirectory: true)
        let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
        let infoPlist: [String: Any] = [
            "CFBundleIdentifier": pluginId,
            "CFBundleName": "Downloaded Models Test Plugin",
            "CFBundlePackageType": "BNDL",
            "CFBundleVersion": "1",
        ]
        let infoData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
        try infoData.write(to: contentsURL.appendingPathComponent("Info.plist"))
        let bundle = try XCTUnwrap(Bundle(url: bundleURL))
        let manifest = PluginManifest(
            id: pluginId,
            name: "Downloaded Models Test Plugin",
            version: "1.0.0",
            principalClass: "MockDownloadedModelPlugin"
        )
        return LoadedPlugin(
            manifest: manifest,
            instance: plugin,
            bundle: bundle,
            sourceURL: bundleURL,
            isEnabled: true
        )
    }

    private func restoreDefault(key: String, value: Any?) {
        if let value {
            UserDefaults.standard.set(value, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

@MainActor
final class LocalLLMPluginModelPolicyTests: XCTestCase {
    private struct LocalizedOnlyError: LocalizedError, CustomStringConvertible {
        let message: String

        var errorDescription: String? { message }
        var description: String { "LocalizedOnlyError" }
    }

    private actor RequestRecorder {
        private var request: URLRequest?

        func set(_ request: URLRequest) {
            self.request = request
        }

        func get() -> URLRequest? {
            request
        }
    }

    private final class MockEventBus: EventBusProtocol {
        @discardableResult
        func subscribe(handler: @escaping @Sendable (TypeWhisperEvent) async -> Void) -> UUID { UUID() }
        func unsubscribe(id: UUID) {}
    }

    private final class MockHostServices: HostServices, HostModelLifecyclePolicyProviding, @unchecked Sendable {
        private var defaults: [String: Any]
        private var secrets: [String: String]

        let pluginDataDirectory: URL
        let eventBus: EventBusProtocol = MockEventBus()
        var activeAppBundleId: String?
        var activeAppName: String?
        var availableRuleNames: [String] = []
        var shouldRestoreLoadedModelsPassively: Bool
        private(set) var capabilitiesChangedCount = 0
        private(set) var streamingDisplayActiveValues: [Bool] = []

        init(
            pluginDataDirectory: URL,
            defaults: [String: Any] = [:],
            secrets: [String: String] = [:],
            shouldRestoreLoadedModelsPassively: Bool = true
        ) {
            self.pluginDataDirectory = pluginDataDirectory
            self.defaults = defaults
            self.secrets = secrets
            self.shouldRestoreLoadedModelsPassively = shouldRestoreLoadedModelsPassively
        }

        func storeSecret(key: String, value: String) throws { secrets[key] = value }
        func loadSecret(key: String) -> String? { secrets[key] }
        func userDefault(forKey key: String) -> Any? { defaults[key] }
        func setUserDefault(_ value: Any?, forKey key: String) { defaults[key] = value }
        func notifyCapabilitiesChanged() { capabilitiesChangedCount += 1 }
        func setStreamingDisplayActive(_ active: Bool) { streamingDisplayActiveValues.append(active) }
    }

    private struct WaitUntilTimeout: Error {}

    private func waitUntil(
        _ description: String,
        timeout: Duration = .seconds(1),
        pollInterval: Duration = .milliseconds(5),
        condition: @escaping () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)

        while !condition() {
            guard clock.now < deadline else {
                XCTFail("Timed out waiting for \(description)")
                throw WaitUntilTimeout()
            }
            try await Task.sleep(for: pollInterval)
        }
    }

    private func writePartialGemmaCache(at modelDirectory: URL) throws {
        try FileManager.default.createDirectory(at: modelDirectory, withIntermediateDirectories: true)
        try Data("partial".utf8).write(to: modelDirectory.appendingPathComponent("model.safetensors"))
    }

    private func writeUsableGemmaCache(at modelDirectory: URL) throws {
        try FileManager.default.createDirectory(at: modelDirectory, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: modelDirectory.appendingPathComponent("config.json"))
        try Data("{}".utf8).write(to: modelDirectory.appendingPathComponent("tokenizer.json"))
        try Data("weights".utf8).write(to: modelDirectory.appendingPathComponent("model.safetensors"))
    }

    private func writeHubGemmaCache(at cacheDirectory: URL) throws {
        let snapshotDirectory = cacheDirectory
            .appendingPathComponent("snapshots", isDirectory: true)
            .appendingPathComponent("revision", isDirectory: true)
        try FileManager.default.createDirectory(at: snapshotDirectory, withIntermediateDirectories: true)
        try Data("hub weights".utf8).write(to: snapshotDirectory.appendingPathComponent("model.safetensors"))
    }

}

final class PluginDictionaryGuardTests: XCTestCase {

    @available(macOS 26, *)
    func testSpeechAnalyzerAnalysisContextLimitsDictionaryTermsTo100() {
        let prompt = PluginDictionaryTerms.prompt(from: makeLongTerms(count: 150, length: 10), maxLength: 10_000)
        let context = SpeechAnalyzerPlugin.analysisContext(from: prompt)
        let terms = context.contextualStrings[.general] ?? []

        XCTAssertEqual(terms.count, 100)
        XCTAssertEqual(terms.first, "Term1-xxxx")
        XCTAssertEqual(terms.last, "Term100-xx")
    }

    private func makeLongTerms(count: Int, length: Int) -> [String] {
        (1...count).map { index in
            let prefix = "Term\(index)-"
            let paddingLength = max(0, length - prefix.count)
            return prefix + String(repeating: "x", count: paddingLength)
        }
    }
}

final class ModelManagerActiveModelNameTests: XCTestCase {
    @MainActor
    func testActiveModelNameUsesCatalogDisplayNameForPersistedSelection() {
        let plugin = CatalogBackedTranscriptionPlugin(
            providerDisplayName: "Apple Speech",
            isConfigured: false,
            transcriptionModels: [],
            availableModels: [
                PluginModelInfo(id: "speechanalyzer-de_DE", displayName: "German (Germany)")
            ],
            selectedModelId: "speechanalyzer-de_DE"
        )

        XCTAssertEqual(ModelManagerService.activeModelName(for: plugin), "German (Germany)")
    }

    @MainActor
    func testActiveModelNameFallsBackToProviderNameForConfiguredModelessEngine() {
        let plugin = CatalogBackedTranscriptionPlugin(
            providerDisplayName: "Modeless Engine",
            isConfigured: true,
            transcriptionModels: [],
            availableModels: [],
            selectedModelId: nil
        )

        XCTAssertEqual(ModelManagerService.activeModelName(for: plugin), "Modeless Engine")
    }

    @MainActor
    func testActiveModelNameFallsBackToProviderNameForSelectedModelWithoutCatalog() {
        let plugin = CatalogBackedTranscriptionPlugin(
            providerDisplayName: "Apple Speech",
            isConfigured: false,
            transcriptionModels: [],
            availableModels: [],
            selectedModelId: "speechanalyzer-de_DE"
        )

        XCTAssertEqual(ModelManagerService.activeModelName(for: plugin), "Apple Speech")
    }

    @MainActor
    func testActiveModelNameIsNilForUnconfiguredEngineWithoutSelection() {
        let plugin = CatalogBackedTranscriptionPlugin(
            providerDisplayName: "Unconfigured Engine",
            isConfigured: false,
            transcriptionModels: [],
            availableModels: [],
            selectedModelId: nil
        )

        XCTAssertNil(ModelManagerService.activeModelName(for: plugin))
    }
}

@available(macOS 26, *)
final class SpeechAnalyzerSelectionPersistenceTests: XCTestCase {
    func testSelectedModelIdUsesPersistedLoadedModelWhenRuntimeModelIsUnloaded() {
        let host = TestHostServices(userDefaults: ["loadedModel": "speechanalyzer-de_DE"])

        XCTAssertEqual(
            SpeechAnalyzerPlugin.selectedModelId(loadedModelId: nil, host: host),
            "speechanalyzer-de_DE"
        )
    }

    func testSelectedModelIdPrefersRuntimeModelOverPersistedLoadedModel() {
        let host = TestHostServices(userDefaults: ["loadedModel": "speechanalyzer-de_DE"])

        XCTAssertEqual(
            SpeechAnalyzerPlugin.selectedModelId(loadedModelId: "speechanalyzer-en_US", host: host),
            "speechanalyzer-en_US"
        )
    }
}

private final class CatalogBackedTranscriptionPlugin: NSObject, TranscriptionModelCatalogProviding, @unchecked Sendable {
    static let pluginId = "test.catalog-backed-transcription-plugin"
    static let pluginName = "Catalog Backed Transcription Plugin"

    let providerId: String
    let providerDisplayName: String
    let isConfigured: Bool
    let transcriptionModels: [PluginModelInfo]
    let availableModels: [PluginModelInfo]
    let selectedModelId: String?
    let supportsTranslation = false
    let supportsStreaming = false
    let supportedLanguages: [String] = []

    required override init() {
        self.providerId = Self.pluginId
        self.providerDisplayName = Self.pluginName
        self.isConfigured = false
        self.transcriptionModels = []
        self.availableModels = []
        self.selectedModelId = nil
        super.init()
    }

    init(
        providerId: String = "catalogBacked",
        providerDisplayName: String,
        isConfigured: Bool,
        transcriptionModels: [PluginModelInfo],
        availableModels: [PluginModelInfo],
        selectedModelId: String?
    ) {
        self.providerId = providerId
        self.providerDisplayName = providerDisplayName
        self.isConfigured = isConfigured
        self.transcriptionModels = transcriptionModels
        self.availableModels = availableModels
        self.selectedModelId = selectedModelId
        super.init()
    }

    func activate(host: HostServices) {}
    func deactivate() {}
    func selectModel(_ modelId: String) {}

    func transcribe(
        audio: AudioData,
        language: String?,
        translate: Bool,
        prompt: String?
    ) async throws -> PluginTranscriptionResult {
        throw PluginTranscriptionError.notConfigured
    }

    func transcribe(
        audio: AudioData,
        language: String?,
        translate: Bool,
        prompt: String?,
        onProgress: @Sendable @escaping (String) -> Bool
    ) async throws -> PluginTranscriptionResult {
        throw PluginTranscriptionError.notConfigured
    }
}

private final class TestHostServices: HostServices, @unchecked Sendable {
    private var userDefaults: [String: Any]

    let pluginDataDirectory: URL
    let eventBus: EventBusProtocol = TestEventBus()
    let activeAppBundleId: String? = nil
    let activeAppName: String? = nil
    let availableRuleNames: [String] = []
    let availableWorkflows: [PluginWorkflowInfo] = []

    init(userDefaults: [String: Any] = [:]) {
        self.userDefaults = userDefaults
        self.pluginDataDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TypeWhisperTests-\(UUID().uuidString)", isDirectory: true)
    }

    func storeSecret(key: String, value: String) throws {}
    func loadSecret(key: String) -> String? { nil }
    func userDefault(forKey key: String) -> Any? { userDefaults[key] }

    func setUserDefault(_ value: Any?, forKey key: String) {
        userDefaults[key] = value
    }

    private(set) var capabilityChangeCount = 0

    func notifyCapabilitiesChanged() {
        capabilityChangeCount += 1
    }
    func setStreamingDisplayActive(_ active: Bool) {}
}

private final class TestEventBus: EventBusProtocol, @unchecked Sendable {
    func subscribe(handler: @escaping @Sendable (TypeWhisperEvent) async -> Void) -> UUID {
        UUID()
    }

    func unsubscribe(id: UUID) {}
}

final class WhisperKitSettingsStateTests: XCTestCase {

}

@MainActor
final class PluginManagerLoadOrderTests: XCTestCase {
    func testSortedPluginBundleURLsPrioritizeEnabledBundlesBeforeDisabledOnes() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(appSupportDirectory) }

        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let pluginsDirectory = manager.pluginsDirectory
        try FileManager.default.createDirectory(at: pluginsDirectory, withIntermediateDirectories: true)

        let disabledVoxtral = try makePluginBundle(
            at: pluginsDirectory,
            bundleName: "VoxtralPlugin.bundle",
            pluginId: "com.typewhisper.voxtral",
            pluginName: "Voxtral"
        )
        let enabledLocalLLM = try makePluginBundle(
            at: pluginsDirectory,
            bundleName: "LocalLLMPlugin.bundle",
            pluginId: "com.typewhisper.local-llm-mlx",
            pluginName: "Local LLM (MLX)"
        )
        let enabledParakeet = try makePluginBundle(
            at: pluginsDirectory,
            bundleName: "ParakeetPlugin.bundle",
            pluginId: "com.typewhisper.parakeet",
            pluginName: "Parakeet"
        )

        let voxtralKey = "plugin.com.typewhisper.voxtral.enabled"
        let localLLMKey = "plugin.com.typewhisper.local-llm-mlx.enabled"
        let parakeetKey = "plugin.com.typewhisper.parakeet.enabled"

        let defaults = UserDefaults.standard
        let originalVoxtral = defaults.object(forKey: voxtralKey)
        let originalLocalLLM = defaults.object(forKey: localLLMKey)
        let originalParakeet = defaults.object(forKey: parakeetKey)
        defer {
            restore(defaults, key: voxtralKey, value: originalVoxtral)
            restore(defaults, key: localLLMKey, value: originalLocalLLM)
            restore(defaults, key: parakeetKey, value: originalParakeet)
        }

        defaults.set(false, forKey: voxtralKey)
        defaults.set(true, forKey: localLLMKey)
        defaults.set(true, forKey: parakeetKey)

        let sorted = manager.sortedPluginBundleURLs(
            [disabledVoxtral, enabledParakeet, enabledLocalLLM],
            isBundledSource: false
        )

        XCTAssertEqual(
            sorted.map(\.lastPathComponent),
            ["LocalLLMPlugin.bundle", "ParakeetPlugin.bundle", "VoxtralPlugin.bundle"]
        )

        // Metadata is a per-sort snapshot, not a persistent cache of enablement.
        defaults.set(true, forKey: voxtralKey)
        defaults.set(false, forKey: localLLMKey)
        defaults.set(false, forKey: parakeetKey)
        XCTAssertEqual(
            manager.sortedPluginBundleURLs([enabledLocalLLM, disabledVoxtral, enabledParakeet], isBundledSource: false)
                .map(\.lastPathComponent),
            ["VoxtralPlugin.bundle", "LocalLLMPlugin.bundle", "ParakeetPlugin.bundle"]
        )
    }

    func testScanAndLoadPluginsRegistersDisabledBundleWithoutLoadingRuntime() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(appSupportDirectory) }

        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let pluginsDirectory = manager.pluginsDirectory
        try FileManager.default.createDirectory(at: pluginsDirectory, withIntermediateDirectories: true)

        _ = try makePluginBundle(
            at: pluginsDirectory,
            bundleName: "DisabledLLMPlugin.bundle",
            pluginId: "com.typewhisper.disabled-llm",
            pluginName: "Disabled LLM",
            principalClass: "MissingPluginClass",
            category: "llm"
        )

        let enabledKey = "plugin.com.typewhisper.disabled-llm.enabled"
        let defaults = UserDefaults.standard
        let originalValue = defaults.object(forKey: enabledKey)
        defer { restore(defaults, key: enabledKey, value: originalValue) }
        defaults.set(false, forKey: enabledKey)

        manager.scanAndLoadPlugins()

        let plugin = try XCTUnwrap(manager.loadedPlugins.first { $0.manifest.id == "com.typewhisper.disabled-llm" })
        XCTAssertFalse(plugin.isEnabled)
        XCTAssertFalse(plugin.bundle.isLoaded)
        XCTAssertEqual(plugin.manifest.category, "llm")
    }

    private func makePluginBundle(
        at directory: URL,
        bundleName: String,
        pluginId: String,
        pluginName: String,
        sdkCompatibilityVersion: String? = PluginSDKCompatibility.currentVersion,
        principalClass: String = "NSObject",
        category: String? = nil
    ) throws -> URL {
        let bundleURL = directory.appendingPathComponent(bundleName, isDirectory: true)
        let resourcesURL = bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resourcesURL, withIntermediateDirectories: true)

        let manifest = PluginManifest(
            id: pluginId,
            name: pluginName,
            version: "1.0.0",
            sdkCompatibilityVersion: sdkCompatibilityVersion,
            principalClass: principalClass,
            category: category
        )
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: resourcesURL.appendingPathComponent("manifest.json"))
        return bundleURL
    }

    private func restore(_ defaults: UserDefaults, key: String, value: Any?) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

final class Qwen3PluginContextFormattingTests: XCTestCase {

}

@MainActor
final class PluginArchitectureCompatibilityTests: XCTestCase {
    private final class MockTranscriptionPlugin: NSObject, TranscriptionEnginePlugin, @unchecked Sendable {
        static var pluginId: String { "com.typewhisper.mock.compatible" }
        static var pluginName: String { "Mock Compatible" }

        func activate(host: HostServices) {}
        func deactivate() {}
        var providerId: String { "mock-compatible" }
        var providerDisplayName: String { "Mock Compatible" }
        var isConfigured: Bool { true }
        var supportsTranslation: Bool { false }
        var supportedLanguages: [String] { ["en"] }
        var transcriptionModels: [PluginModelInfo] { [] }
        var selectedModelId: String? { nil }
        func selectModel(_ modelId: String) {}
        func transcribe(audio: AudioData, language: String?, translate: Bool, prompt: String?) async throws -> PluginTranscriptionResult {
            PluginTranscriptionResult(text: "ok", detectedLanguage: language)
        }
    }

    private final class MockRoleGatedTranscriptionPlugin: NSObject, TranscriptionEnginePlugin, PluginAuthRoleStatusProviding, @unchecked Sendable {
        static var pluginId: String { "com.typewhisper.mock.role-gated" }
        static var pluginName: String { "Mock Role Gated" }

        func activate(host: HostServices) {}
        func deactivate() {}
        var providerId: String { "mock-role-gated" }
        var providerDisplayName: String { "Mock Role Gated" }
        var isConfigured: Bool { true }
        var supportsTranslation: Bool { false }
        var supportedLanguages: [String] { ["en"] }
        var transcriptionModels: [PluginModelInfo] { [] }
        var selectedModelId: String? { nil }
        func selectModel(_ modelId: String) {}

        func authStatus(for role: PluginAuthRole) -> PluginAuthRoleStatus {
            role == .transcription
                ? PluginAuthRoleStatus(
                    isAvailable: false,
                    unavailableReason: "Transcription needs a separate credential.",
                    requiredCredentialLabel: "API key"
                )
                : .available
        }

        func transcribe(audio: AudioData, language: String?, translate: Bool, prompt: String?) async throws -> PluginTranscriptionResult {
            PluginTranscriptionResult(text: "ok", detectedLanguage: language)
        }
    }

    private final class MockLifecyclePolicyAwarePlugin: NSObject, TypeWhisperPlugin, HostModelLifecyclePolicyAwarePlugin, @unchecked Sendable {
        static var pluginId: String { "com.typewhisper.mock.lifecycle-aware" }
        static var pluginName: String { "Mock Lifecycle Aware" }

        func activate(host: HostServices) {}
        func deactivate() {}
    }

    override func tearDown() {
        RuntimeArchitecture.overrideCurrent = nil
        super.tearDown()
    }

    func testPluginManagerRejectsArm64OnlyManifestOnIntel() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(appSupportDirectory) }

        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let manifest = PluginManifest(
            id: "com.typewhisper.mock.arm64-only",
            name: "ARM64 Only",
            version: "1.0.0",
            supportedArchitectures: ["arm64"],
            principalClass: "MockPlugin"
        )

        RuntimeArchitecture.overrideCurrent = "x86_64"
        XCTAssertFalse(manager.isManifestCompatible(manifest))

        RuntimeArchitecture.overrideCurrent = "arm64"
        XCTAssertTrue(manager.isManifestCompatible(manifest))
    }

    func testExternalPluginsRequireExactSDKCompatibilityVersionWhileBundledPluginsAreExempt() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(appSupportDirectory) }

        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let matchingManifest = PluginManifest(
            id: "com.typewhisper.mock.sdk-match",
            name: "SDK Match",
            version: "1.0.0",
            sdkCompatibilityVersion: PluginSDKCompatibility.currentVersion,
            principalClass: "MockPlugin"
        )
        let missingManifest = PluginManifest(
            id: "com.typewhisper.mock.sdk-missing",
            name: "SDK Missing",
            version: "1.0.0",
            principalClass: "MockPlugin"
        )
        let mismatchedManifest = PluginManifest(
            id: "com.typewhisper.mock.sdk-mismatch",
            name: "SDK Mismatch",
            version: "1.0.0",
            sdkCompatibilityVersion: "v999",
            principalClass: "MockPlugin"
        )

        XCTAssertTrue(manager.isManifestSDKCompatible(matchingManifest, isBundled: false))
        XCTAssertFalse(manager.isManifestSDKCompatible(missingManifest, isBundled: false))
        XCTAssertFalse(manager.isManifestSDKCompatible(mismatchedManifest, isBundled: false))
        XCTAssertTrue(manager.isManifestSDKCompatible(missingManifest, isBundled: true))
    }

    func testPassiveRestoreCompatibilityMaskOnlyAppliesToLegacyExternalPlugins() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(appSupportDirectory) }

        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        let externalURL = appSupportDirectory
            .appendingPathComponent("Plugins", isDirectory: true)
            .appendingPathComponent("External.bundle", isDirectory: true)
        let bundledURL = (Bundle.main.builtInPlugInsURL ?? URL(fileURLWithPath: "/Applications/TypeWhisper.app/Contents/PlugIns"))
            .appendingPathComponent("Bundled.bundle", isDirectory: true)

        let legacyExternalPlugin = LoadedPlugin(
            manifest: PluginManifest(
                id: "com.typewhisper.mock.legacy-external",
                name: "Legacy External",
                version: "1.0.0",
                sdkCompatibilityVersion: PluginSDKCompatibility.currentVersion,
                principalClass: "MockTranscriptionPlugin"
            ),
            instance: MockTranscriptionPlugin(),
            bundle: Bundle.main,
            sourceURL: externalURL,
            isEnabled: true
        )
        let lifecycleAwareExternalPlugin = LoadedPlugin(
            manifest: PluginManifest(
                id: "com.typewhisper.mock.lifecycle-aware",
                name: "Lifecycle Aware",
                version: "1.0.0",
                sdkCompatibilityVersion: PluginSDKCompatibility.currentVersion,
                principalClass: "MockLifecyclePolicyAwarePlugin"
            ),
            instance: MockLifecyclePolicyAwarePlugin(),
            bundle: Bundle.main,
            sourceURL: externalURL,
            isEnabled: true
        )
        let bundledPlugin = LoadedPlugin(
            manifest: PluginManifest(
                id: "com.typewhisper.mock.bundled",
                name: "Bundled",
                version: "1.0.0",
                principalClass: "MockTranscriptionPlugin"
            ),
            instance: MockTranscriptionPlugin(),
            bundle: Bundle.main,
            sourceURL: bundledURL,
            isEnabled: true
        )

        XCTAssertTrue(manager.shouldSuppressPassiveLoadedModelRestore(for: legacyExternalPlugin))
        XCTAssertFalse(manager.shouldSuppressPassiveLoadedModelRestore(for: lifecycleAwareExternalPlugin))
        XCTAssertFalse(manager.shouldSuppressPassiveLoadedModelRestore(for: bundledPlugin))
    }

    func testExternalBundleNoticeShowsBundledFallbackWhenLegacyBundleIsSkipped() throws {
        let builtInURL = (Bundle.main.builtInPlugInsURL ?? URL(fileURLWithPath: "/Applications/TypeWhisper.app/Contents/PlugIns"))
            .appendingPathComponent("Mock.bundle")
        let bundledPlugin = LoadedPlugin(
            manifest: PluginManifest(
                id: "com.typewhisper.mock.sdk-missing",
                name: "Bundled Replacement",
                version: "1.3.0",
                principalClass: "MockTranscriptionPlugin"
            ),
            instance: MockTranscriptionPlugin(),
            bundle: Bundle.main,
            sourceURL: builtInURL,
            isEnabled: true
        )

        let notice = PluginManager.externalBundleNotice(
            loadedPlugin: bundledPlugin,
            registryPlugin: nil,
            incompatibleExternalBundle: IncompatibleExternalBundle(
                pluginId: "com.typewhisper.mock.sdk-missing",
                pluginName: "Legacy External",
                version: "1.2.2",
                bundleURL: URL(fileURLWithPath: "/tmp/TypeWhisper/Plugins/Legacy.bundle"),
                reason: .sdkCompatibility(
                    expected: PluginSDKCompatibility.currentVersion,
                    actual: nil
                )
            )
        )

        XCTAssertEqual(notice, .bundledFallbackActive(version: "1.2.2"))
    }

    func testExternalBundleNoticeEscalatesToBoundaryUpgradeWhenMarketplaceReplacementExists() {
        let notice = PluginManager.externalBundleNotice(
            loadedPlugin: nil,
            registryPlugin: RegistryPlugin(
                id: "com.typewhisper.mock.sdk-missing",
                source: .official,
                name: "Marketplace Replacement",
                version: "1.3.1",
                minHostVersion: "1.6.0",
                sdkCompatibilityVersion: PluginSDKCompatibility.currentVersion,
                minOSVersion: nil,
                supportedArchitectures: nil,
                author: "TypeWhisper",
                description: "Replacement",
                category: "utility",
                categories: ["utility"],
                size: 1,
                downloadURL: "https://example.com/replacement.zip",
                iconSystemName: nil,
                requiresAPIKey: nil,
                hosting: nil,
                descriptions: nil,
                downloadCount: nil
            ),
            incompatibleExternalBundle: IncompatibleExternalBundle(
                pluginId: "com.typewhisper.mock.sdk-missing",
                pluginName: "Legacy External",
                version: "1.2.2",
                bundleURL: URL(fileURLWithPath: "/tmp/TypeWhisper/Plugins/Legacy.bundle"),
                reason: .sdkCompatibility(
                    expected: PluginSDKCompatibility.currentVersion,
                    actual: nil
                )
            )
        )

        XCTAssertEqual(
            notice,
            .boundaryUpgradeRequired(installedVersion: "1.2.2", availableVersion: "1.3.1")
        )
    }

    func testRegistryPluginRejectsArm64OnlyEntryOnIntel() {
        let plugin = RegistryPlugin(
            id: "com.typewhisper.mock.arm64-only",
            source: .official,
            name: "ARM64 Only",
            version: "1.0.0",
            minHostVersion: "1.6.0",
            sdkCompatibilityVersion: PluginSDKCompatibility.currentVersion,
            minOSVersion: "14.0",
            supportedArchitectures: ["arm64"],
            author: "TypeWhisper",
            description: "Test plugin",
            category: "transcription",
            categories: ["transcription"],
            size: 1,
            downloadURL: "https://example.com/plugin.zip",
            iconSystemName: nil,
            requiresAPIKey: nil,
            hosting: nil,
            descriptions: nil,
            downloadCount: nil
        )

        RuntimeArchitecture.overrideCurrent = "x86_64"
        XCTAssertFalse(plugin.isCompatibleWithCurrentEnvironment)

        RuntimeArchitecture.overrideCurrent = "arm64"
        XCTAssertTrue(plugin.isCompatibleWithCurrentEnvironment)
    }

    func testModelManagerFallsBackWhenStoredProviderIsUnavailable() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(appSupportDirectory) }

        let selectedEngineKey = UserDefaultsKeys.selectedEngine
        let originalSelection = UserDefaults.standard.object(forKey: selectedEngineKey)
        UserDefaults.standard.set("whisper", forKey: selectedEngineKey)
        defer {
            if let originalSelection {
                UserDefaults.standard.set(originalSelection, forKey: selectedEngineKey)
            } else {
                UserDefaults.standard.removeObject(forKey: selectedEngineKey)
            }
        }

        PluginManager.shared = PluginManager(appSupportDirectory: appSupportDirectory)
        PluginManager.shared.loadedPlugins = [
            LoadedPlugin(
                manifest: PluginManifest(
                    id: "com.typewhisper.mock.compatible",
                    name: "Mock Compatible",
                    version: "1.0.0",
                    principalClass: "MockTranscriptionPlugin"
                ),
                instance: MockTranscriptionPlugin(),
                bundle: Bundle.main,
                sourceURL: appSupportDirectory,
                isEnabled: true
            )
        ]

        let modelManager = ModelManagerService()
        modelManager.restoreProviderSelection()

        XCTAssertEqual(modelManager.selectedProviderId, "mock-compatible")
    }

    func testModelManagerFallsBackWhenStoredProviderCannotUseTranscriptionRole() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(appSupportDirectory) }

        let selectedEngineKey = UserDefaultsKeys.selectedEngine
        let originalSelection = UserDefaults.standard.object(forKey: selectedEngineKey)
        UserDefaults.standard.set("mock-role-gated", forKey: selectedEngineKey)
        defer {
            if let originalSelection {
                UserDefaults.standard.set(originalSelection, forKey: selectedEngineKey)
            } else {
                UserDefaults.standard.removeObject(forKey: selectedEngineKey)
            }
        }

        PluginManager.shared = PluginManager(appSupportDirectory: appSupportDirectory)
        PluginManager.shared.loadedPlugins = [
            LoadedPlugin(
                manifest: PluginManifest(
                    id: "com.typewhisper.mock.role-gated",
                    name: "Mock Role Gated",
                    version: "1.0.0",
                    principalClass: "MockRoleGatedTranscriptionPlugin"
                ),
                instance: MockRoleGatedTranscriptionPlugin(),
                bundle: Bundle.main,
                sourceURL: appSupportDirectory,
                isEnabled: true
            ),
            LoadedPlugin(
                manifest: PluginManifest(
                    id: "com.typewhisper.mock.compatible",
                    name: "Mock Compatible",
                    version: "1.0.0",
                    principalClass: "MockTranscriptionPlugin"
                ),
                instance: MockTranscriptionPlugin(),
                bundle: Bundle.main,
                sourceURL: appSupportDirectory,
                isEnabled: true
            )
        ]

        let modelManager = ModelManagerService()
        modelManager.restoreProviderSelection()

        XCTAssertEqual(modelManager.selectedProviderId, "mock-compatible")
    }

    func testWatchFolderSelectionClearsMissingSavedEngine() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(appSupportDirectory) }

        let selectedEngineKey = UserDefaultsKeys.watchFolderEngine
        let selectedModelKey = UserDefaultsKeys.watchFolderModel
        let originalEngine = UserDefaults.standard.object(forKey: selectedEngineKey)
        let originalModel = UserDefaults.standard.object(forKey: selectedModelKey)
        UserDefaults.standard.set("whisper", forKey: selectedEngineKey)
        UserDefaults.standard.set("openai_whisper-large-v3_turbo", forKey: selectedModelKey)
        defer {
            if let originalEngine {
                UserDefaults.standard.set(originalEngine, forKey: selectedEngineKey)
            } else {
                UserDefaults.standard.removeObject(forKey: selectedEngineKey)
            }
            if let originalModel {
                UserDefaults.standard.set(originalModel, forKey: selectedModelKey)
            } else {
                UserDefaults.standard.removeObject(forKey: selectedModelKey)
            }
        }

        PluginManager.shared = PluginManager(appSupportDirectory: appSupportDirectory)
        PluginManager.shared.loadedPlugins = [
            LoadedPlugin(
                manifest: PluginManifest(
                    id: "com.typewhisper.mock.compatible",
                    name: "Mock Compatible",
                    version: "1.0.0",
                    principalClass: "MockTranscriptionPlugin"
                ),
                instance: MockTranscriptionPlugin(),
                bundle: Bundle.main,
                sourceURL: appSupportDirectory,
                isEnabled: true
            )
        ]

        let watchFolderService = WatchFolderService(
            audioFileService: AudioFileService(),
            modelManagerService: ModelManagerService()
        )
        let viewModel = WatchFolderViewModel(
            watchFolderService: watchFolderService,
            modelManager: ModelManagerService()
        )
        viewModel.reconcileSelectionWithAvailablePlugins()

        XCTAssertNil(viewModel.selectedEngine)
        XCTAssertNil(viewModel.selectedModel)
    }
}

@MainActor
final class PluginRegistryDestinationTests: XCTestCase {
    func testFreshInstallTargetsPluginsDirectory() {
        let pluginsDirectory = URL(fileURLWithPath: "/tmp/TypeWhisper-Dev/Plugins", isDirectory: true)

        let destination = PluginRegistryService.resolveInstallDestinationURL(
            currentURL: nil,
            builtInPluginsURL: nil,
            pluginsDirectory: pluginsDirectory,
            incomingBundleName: "ParakeetPlugin.bundle"
        )

        XCTAssertEqual(destination, pluginsDirectory.appendingPathComponent("ParakeetPlugin.bundle"))
    }

    func testExistingBundleInsidePluginsDirectoryKeepsItsPath() {
        let pluginsDirectory = URL(fileURLWithPath: "/tmp/TypeWhisper-Dev/Plugins", isDirectory: true)
        let existingURL = pluginsDirectory.appendingPathComponent("CustomParakeet.bundle")

        let destination = PluginRegistryService.resolveInstallDestinationURL(
            currentURL: existingURL,
            builtInPluginsURL: nil,
            pluginsDirectory: pluginsDirectory,
            incomingBundleName: "ParakeetPlugin.bundle"
        )

        XCTAssertEqual(destination, existingURL)
    }

    func testTemporaryLoadedBundleIsRehomedIntoPluginsDirectory() {
        let pluginsDirectory = URL(fileURLWithPath: "/tmp/TypeWhisper-Dev/Plugins", isDirectory: true)
        let temporaryURL = URL(fileURLWithPath: "/tmp/typewhisper-install/extracted/ParakeetPlugin.bundle", isDirectory: true)

        let destination = PluginRegistryService.resolveInstallDestinationURL(
            currentURL: temporaryURL,
            builtInPluginsURL: nil,
            pluginsDirectory: pluginsDirectory,
            incomingBundleName: "ParakeetPlugin.bundle"
        )

        XCTAssertEqual(destination, pluginsDirectory.appendingPathComponent("ParakeetPlugin.bundle"))
    }

    func testBuiltInBundleIsRehomedIntoPluginsDirectory() {
        let pluginsDirectory = URL(fileURLWithPath: "/tmp/TypeWhisper-Dev/Plugins", isDirectory: true)
        let builtInPluginsURL = URL(fileURLWithPath: "/Applications/TypeWhisper.app/Contents/PlugIns", isDirectory: true)
        let builtInURL = builtInPluginsURL.appendingPathComponent("ParakeetPlugin.bundle")

        let destination = PluginRegistryService.resolveInstallDestinationURL(
            currentURL: builtInURL,
            builtInPluginsURL: builtInPluginsURL,
            pluginsDirectory: pluginsDirectory,
            incomingBundleName: "ParakeetPlugin.bundle"
        )

        XCTAssertEqual(destination, pluginsDirectory.appendingPathComponent("ParakeetPlugin.bundle"))
    }

    func testReplacementEligibilitySupportsBundledAndInstalledPluginsWithActionableNotice() {
        let registryPlugin = makeRegistryPlugin(id: "com.typewhisper.qwen3")
        let boundaryNotice = ExternalBundleNotice.boundaryUpgradeRequired(
            installedVersion: "1.1.0",
            availableVersion: "1.1.1"
        )

        XCTAssertTrue(
            PluginRegistryService.canReplaceIncompatibleExternalBundle(
                registryPlugin: registryPlugin,
                installInfo: .installed(version: "1.1.1"),
                installState: nil,
                externalNotice: boundaryNotice
            )
        )
        XCTAssertTrue(
            PluginRegistryService.canReplaceIncompatibleExternalBundle(
                registryPlugin: registryPlugin,
                installInfo: .bundled,
                installState: nil,
                externalNotice: boundaryNotice
            )
        )
        XCTAssertFalse(
            PluginRegistryService.canReplaceIncompatibleExternalBundle(
                registryPlugin: registryPlugin,
                installInfo: .installed(version: "1.1.1"),
                installState: nil,
                externalNotice: nil
            )
        )
        XCTAssertFalse(
            PluginRegistryService.canReplaceIncompatibleExternalBundle(
                registryPlugin: registryPlugin,
                installInfo: .installed(version: "1.1.1"),
                installState: nil,
                externalNotice: .legacyBundlePresent(version: "1.1.0")
            )
        )
        XCTAssertFalse(
            PluginRegistryService.canReplaceIncompatibleExternalBundle(
                registryPlugin: nil,
                installInfo: .installed(version: "1.1.1"),
                installState: nil,
                externalNotice: boundaryNotice
            )
        )
        XCTAssertFalse(
            PluginRegistryService.canReplaceIncompatibleExternalBundle(
                registryPlugin: registryPlugin,
                installInfo: .updateAvailable(installed: "1.1.0", available: "1.1.1"),
                installState: nil,
                externalNotice: boundaryNotice
            )
        )
        XCTAssertFalse(
            PluginRegistryService.canReplaceIncompatibleExternalBundle(
                registryPlugin: registryPlugin,
                installInfo: .installed(version: "1.1.1"),
                installState: .extracting,
                externalNotice: boundaryNotice
            )
        )
    }

    func testRepairInstallKeepsManagedBundlePathAndPluginDataDirectory() throws {
        let appSupportDirectory = try TestSupport.makeTemporaryDirectory(prefix: "PluginRepairDestination")
        defer { TestSupport.remove(appSupportDirectory) }

        let pluginsDirectory = appSupportDirectory.appendingPathComponent("Plugins", isDirectory: true)
        let pluginDataDirectory = appSupportDirectory
            .appendingPathComponent("PluginData", isDirectory: true)
            .appendingPathComponent("com.typewhisper.qwen3", isDirectory: true)
        try FileManager.default.createDirectory(at: pluginsDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pluginDataDirectory, withIntermediateDirectories: true)
        let sentinelURL = pluginDataDirectory.appendingPathComponent("model-cache-sentinel")
        try Data("keep model cache".utf8).write(to: sentinelURL)

        let existingURL = pluginsDirectory.appendingPathComponent("Qwen3Plugin.bundle", isDirectory: true)
        let destination = PluginRegistryService.resolveInstallDestinationURL(
            currentURL: existingURL,
            builtInPluginsURL: nil,
            pluginsDirectory: pluginsDirectory,
            incomingBundleName: "Qwen3Plugin.bundle"
        )

        XCTAssertEqual(destination, existingURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sentinelURL.path))
    }

    private func makeRegistryPlugin(id: String) -> RegistryPlugin {
        RegistryPlugin(
            id: id,
            source: .official,
            name: "Qwen3 ASR",
            version: "1.1.1",
            minHostVersion: "1.6.0",
            sdkCompatibilityVersion: PluginSDKCompatibility.currentVersion,
            minOSVersion: "14.0",
            supportedArchitectures: ["arm64"],
            author: "TypeWhisper",
            description: "Local model plugin",
            category: "transcription",
            categories: ["transcription"],
            size: 1,
            downloadURL: "https://example.com/Qwen3Plugin.zip",
            iconSystemName: "cpu",
            requiresAPIKey: false,
            hosting: .local,
            descriptions: nil,
            downloadCount: nil
        )
    }
}

final class PluginDiagnosticsSupportTests: XCTestCase {
    func testPluginSourceClassifiesBundledManagedAndExternalPaths() async throws {
        let root = try TestSupport.makeTemporaryDirectory(prefix: "PluginDiagnostics")
        defer { TestSupport.remove(root) }

        let builtInPluginsURL = root.appendingPathComponent("TypeWhisper.app/Contents/PlugIns", isDirectory: true)
        let pluginsDirectory = root.appendingPathComponent("Application Support/TypeWhisper/Plugins", isDirectory: true)
        let externalDirectory = root.appendingPathComponent("External", isDirectory: true)

        let bundledURL = try makeMockBundle(in: builtInPluginsURL, name: "BundledPlugin")
        let managedURL = try makeMockBundle(in: pluginsDirectory, name: "ManagedPlugin")
        let externalURL = try makeMockBundle(in: externalDirectory, name: "ExternalPlugin")

        let bundled = await PluginDiagnosticsSupport.sourceInfo(
            bundle: try XCTUnwrap(Bundle(url: bundledURL)),
            sourceURL: bundledURL,
            builtInPluginsURL: builtInPluginsURL,
            pluginsDirectory: pluginsDirectory,
            homeDirectory: root
        )
        let managed = await PluginDiagnosticsSupport.sourceInfo(
            bundle: try XCTUnwrap(Bundle(url: managedURL)),
            sourceURL: managedURL,
            builtInPluginsURL: builtInPluginsURL,
            pluginsDirectory: pluginsDirectory,
            homeDirectory: root
        )
        let external = await PluginDiagnosticsSupport.sourceInfo(
            bundle: try XCTUnwrap(Bundle(url: externalURL)),
            sourceURL: externalURL,
            builtInPluginsURL: builtInPluginsURL,
            pluginsDirectory: pluginsDirectory,
            homeDirectory: root
        )

        XCTAssertEqual(bundled.sourceKind, .bundled)
        XCTAssertEqual(managed.sourceKind, .managedExternal)
        XCTAssertEqual(external.sourceKind, .externalOther)
        XCTAssertTrue(managed.pathHint.hasPrefix("~/"))
        XCTAssertFalse(managed.pathHint.contains(root.path))
    }

    func testPluginSourcePathHintCanonicalizesSymlinkedBundles() async throws {
        let root = try TestSupport.makeTemporaryDirectory(prefix: "PluginDiagnosticsSymlink")
        defer { TestSupport.remove(root) }

        let realHome = root.appendingPathComponent("real-home", isDirectory: true)
        let symlinkHome = root.appendingPathComponent("symlink-home", isDirectory: true)
        try FileManager.default.createDirectory(at: realHome, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkHome, withDestinationURL: realHome)

        let pluginsDirectory = realHome.appendingPathComponent("Application Support/TypeWhisper/Plugins", isDirectory: true)
        let bundleURL = try makeMockBundle(in: pluginsDirectory, name: "SymlinkPlugin")
        let symlinkedBundleURL = symlinkHome
            .appendingPathComponent("Application Support/TypeWhisper/Plugins", isDirectory: true)
            .appendingPathComponent(bundleURL.lastPathComponent, isDirectory: true)

        let source = await PluginDiagnosticsSupport.sourceInfo(
            bundle: try XCTUnwrap(Bundle(url: symlinkedBundleURL)),
            sourceURL: symlinkedBundleURL,
            builtInPluginsURL: nil,
            pluginsDirectory: pluginsDirectory,
            homeDirectory: realHome
        )

        XCTAssertEqual(source.sourceKind, .managedExternal)
        XCTAssertTrue(source.pathHint.hasPrefix("~/"))
        XCTAssertFalse(source.pathHint.contains(symlinkHome.path))
    }

    func testPluginSourceReportsExecutableSizeAndHash() async throws {
        let root = try TestSupport.makeTemporaryDirectory(prefix: "PluginDiagnosticsHash")
        defer { TestSupport.remove(root) }

        let pluginsDirectory = root.appendingPathComponent("Plugins", isDirectory: true)
        let bundleURL = try makeMockBundle(
            in: pluginsDirectory,
            name: "HashPlugin",
            executableData: Data("hash me".utf8)
        )

        let source = await PluginDiagnosticsSupport.sourceInfo(
            bundle: try XCTUnwrap(Bundle(url: bundleURL)),
            sourceURL: bundleURL,
            builtInPluginsURL: nil,
            pluginsDirectory: pluginsDirectory,
            homeDirectory: root
        )

        XCTAssertEqual(source.executableSizeBytes, 7)
        XCTAssertEqual(source.executableSHA256?.count, 64)
        XCTAssertEqual(source.bundleIdentifier, "com.typewhisper.tests.HashPlugin")
        XCTAssertEqual(source.bundleShortVersion, "1.0.0")
        XCTAssertEqual(source.bundleVersion, "1")
    }

    private func makeMockBundle(
        in parentDirectory: URL,
        name: String,
        executableData: Data = Data("mock executable".utf8)
    ) throws -> URL {
        let bundleURL = parentDirectory.appendingPathComponent("\(name).bundle", isDirectory: true)
        let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSURL, withIntermediateDirectories: true)

        let infoPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleExecutable</key>
            <string>\(name)</string>
            <key>CFBundleIdentifier</key>
            <string>com.typewhisper.tests.\(name)</string>
            <key>CFBundleName</key>
            <string>\(name)</string>
            <key>CFBundlePackageType</key>
            <string>BNDL</string>
            <key>CFBundleShortVersionString</key>
            <string>1.0.0</string>
            <key>CFBundleVersion</key>
            <string>1</string>
        </dict>
        </plist>
        """
        try Data(infoPlist.utf8).write(to: contentsURL.appendingPathComponent("Info.plist"))
        try executableData.write(to: macOSURL.appendingPathComponent(name))
        return bundleURL
    }
}

final class OpenAIPluginTokenParameterTests: XCTestCase {

}

private actor DeepgramOutboundTestGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func open() {
        guard !isOpen else { return }
        isOpen = true
        let pendingWaiters = waiters
        waiters.removeAll()
        for waiter in pendingWaiters {
            waiter.resume()
        }
    }
}

private actor DeepgramOutboundTestEvents {
    private var events: [String] = []

    func append(_ event: String) {
        events.append(event)
    }

    func snapshot() -> [String] {
        events
    }
}

// MARK: - Launch scan: registry change publication

/// Records what the launch-scan fakes observed. The fakes are created through
/// `TypeWhisperPlugin.init()`, so they report through static state.
@MainActor
private enum LaunchScanJournal {
    static var activations: [String] = []
    static var registryAtActivation: [String: [String]] = [:]
    static var passiveRestoreRequests: [String] = []
    static var registrySnapshot: @MainActor () -> [String] = { [] }

    static func reset() {
        activations = []
        registryAtActivation = [:]
        passiveRestoreRequests = []
        registrySnapshot = { [] }
    }

    static func recordActivation(_ id: String) {
        activations.append(id)
        registryAtActivation[id] = registrySnapshot()
    }
}

/// A local-model engine reduced to the launch behaviour under test: it requests a
/// passive restore from activation exactly like the shipped local-model plugins.
private class LaunchScanEngine: TranscriptionEnginePlugin, PassiveModelRestoreProviding, @unchecked Sendable {
    class var pluginId: String { "test.launch-scan.engine" }
    class var pluginName: String { "Launch Scan Engine" }
    class var engineId: String { "launch-scan-engine" }

    private var host: (any HostServices)?

    required init() {}

    func activate(host: any HostServices) {
        self.host = host
        let id = providerId
        MainActor.assumeIsolated { LaunchScanJournal.recordActivation(id) }
        if host.shouldRestoreLoadedModelsPassively {
            requestPassiveModelRestore()
        }
    }

    func deactivate() { host = nil }

    func requestPassiveModelRestore() {
        guard host?.shouldRestoreLoadedModelsPassively == true else { return }
        let id = providerId
        MainActor.assumeIsolated { LaunchScanJournal.passiveRestoreRequests.append(id) }
    }

    var providerId: String { type(of: self).engineId }
    var providerDisplayName: String { providerId }
    var isConfigured: Bool { false }
    var transcriptionModels: [PluginModelInfo] { [] }
    var selectedModelId: String? { nil }
    func selectModel(_ modelId: String) {}
    var supportsTranslation: Bool { false }

    func transcribe(audio: AudioData, language: String?, translate: Bool, prompt: String?) async throws -> PluginTranscriptionResult {
        PluginTranscriptionResult(text: "")
    }
}

private final class LaunchScanAlphaEngine: LaunchScanEngine, @unchecked Sendable {
    override class var pluginId: String { "test.launch-scan.alpha" }
    override class var engineId: String { "launch-scan-alpha" }
}

private final class LaunchScanBetaEngine: LaunchScanEngine, @unchecked Sendable {
    override class var pluginId: String { "test.launch-scan.beta" }
    override class var engineId: String { "launch-scan-beta" }
}

private final class LaunchScanUtilityPlugin: TypeWhisperPlugin, @unchecked Sendable {
    static let pluginId = "test.launch-scan.utility"
    static let pluginName = "Launch Scan Utility"

    init() {}

    func activate(host: any HostServices) {
        MainActor.assumeIsolated { LaunchScanJournal.recordActivation("utility") }
    }

    func deactivate() {}
}

@MainActor
final class PluginManagerLaunchScanTests: XCTestCase {
    private enum FakeLoadError: Error {
        case unknownPrincipalClass(String)
    }

    private static let pluginIds = [
        "test.launch-scan.alpha",
        "test.launch-scan.beta",
        "test.launch-scan.utility",
        "test.launch-scan.disabled",
        "test.launch-scan.legacy",
    ]

    private var appSupportDirectory: URL!
    private var savedDefaults: [String: Any?] = [:]
    private var savedAppSupportOverride: URL?
    private var savedManager: PluginManager?
    private var savedBus: EventBus?
    private var cancellables = Set<AnyCancellable>()

    override func setUp() async throws {
        try await super.setUp()
        appSupportDirectory = try TestSupport.makeTemporaryDirectory()
        savedAppSupportOverride = AppConstants.testAppSupportDirectoryOverride
        // Activation creates plugin data directories; keep them out of real app data.
        AppConstants.testAppSupportDirectoryOverride = appSupportDirectory
        savedManager = PluginManager.shared
        savedBus = EventBus.shared
        EventBus.shared = EventBus()

        let keys = [UserDefaultsKeys.selectedEngine, UserDefaultsKeys.modelAutoUnloadSeconds]
            + Self.pluginIds.map { "plugin.\($0).enabled" }
        for key in keys {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
        }
        LaunchScanJournal.reset()
    }

    override func tearDown() async throws {
        cancellables.removeAll()
        LaunchScanJournal.reset()
        for (key, value) in savedDefaults {
            if let value {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        PluginManager.shared = savedManager
        EventBus.shared = savedBus
        AppConstants.testAppSupportDirectoryOverride = savedAppSupportOverride
        TestSupport.remove(appSupportDirectory)
        try await super.tearDown()
    }

    func testLaunchScanPublishesOneRegistryChangeAfterTheRegistryIsComplete() throws {
        let manager = try makeManagerWithLaunchBundles(selectedEngine: nil)
        var registryAtEachNotification: [[String]] = []
        manager.objectWillChange
            .sink { [unowned manager] _ in
                registryAtEachNotification.append(Self.scanIds(in: manager))
            }
            .store(in: &cancellables)
        let revisionBeforeScan = manager.registryRevision

        manager.scanAndLoadPlugins()

        // One registry mutation per bundle used to publish separately, each queueing a
        // reconcile pass in every observing service. The scan now publishes once,
        // after every bundle is registered.
        XCTAssertEqual(registryAtEachNotification.count, 1)
        XCTAssertEqual(manager.registryRevision, revisionBeforeScan + 1)
        XCTAssertEqual(registryAtEachNotification.first, [
            "test.launch-scan.alpha",
            "test.launch-scan.beta",
            "test.launch-scan.utility",
            "test.launch-scan.disabled",
        ])
        XCTAssertNotNil(manager.incompatibleExternalBundle(for: "test.launch-scan.legacy"))
    }

    func testLaunchScanKeepsLoadOrderAndUpdatesRegistryInPlaceDuringActivation() throws {
        let manager = try makeManagerWithLaunchBundles(selectedEngine: nil)
        LaunchScanJournal.registrySnapshot = { [unowned manager] in Self.scanIds(in: manager) }

        manager.scanAndLoadPlugins()

        XCTAssertEqual(LaunchScanJournal.activations, ["launch-scan-alpha", "launch-scan-beta", "utility"])
        // Coalescing defers only the notification. Each plugin is already registered
        // when it activates, exactly as before.
        XCTAssertEqual(LaunchScanJournal.registryAtActivation["launch-scan-alpha"], ["test.launch-scan.alpha"])
        XCTAssertEqual(
            LaunchScanJournal.registryAtActivation["launch-scan-beta"],
            ["test.launch-scan.alpha", "test.launch-scan.beta"]
        )
        XCTAssertEqual(
            LaunchScanJournal.registryAtActivation["utility"],
            ["test.launch-scan.alpha", "test.launch-scan.beta", "test.launch-scan.utility"]
        )

        let disabled = try XCTUnwrap(manager.loadedPlugins.first { $0.id == "test.launch-scan.disabled" })
        XCTAssertFalse(disabled.isEnabled)
        XCTAssertFalse(disabled.isRuntimeLoaded)
        XCTAssertEqual(
            manager.transcriptionEngines.map(\.providerId).filter { $0.hasPrefix("launch-scan-") },
            ["launch-scan-alpha", "launch-scan-beta"]
        )
    }

    func testCoalescedLaunchScanOnlyRestoresTheSelectedEngineAndKeepsTheSelection() async throws {
        let manager = try makeManagerWithLaunchBundles(selectedEngine: "launch-scan-beta")
        PluginManager.shared = manager
        let modelManager = ModelManagerService()
        modelManager.observePluginManager()

        // Shaped like the production observers: one main-queue pass per notification.
        var observerPasses = 0
        manager.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { _ in observerPasses += 1 }
            .store(in: &cancellables)

        manager.scanAndLoadPlugins()
        modelManager.restoreProviderSelection()
        await drainMainQueue()
        await drainMainQueue()

        XCTAssertEqual(observerPasses, 1)
        XCTAssertEqual(modelManager.selectedProviderId, "launch-scan-beta")
        // Activation and the post-scan reconciliation may each ask the selected
        // engine for a passive restore (plugins coalesce these); the coalesced
        // notification must not add another. The unselected engine never restores,
        // so no model is loaded or downloaded on its behalf.
        XCTAssertEqual(LaunchScanJournal.passiveRestoreRequests, ["launch-scan-beta", "launch-scan-beta"])
        XCTAssertEqual(UserDefaults.standard.string(forKey: UserDefaultsKeys.selectedEngine), "launch-scan-beta")
    }

    func testRegistryChangesOutsideABatchStillPublishImmediately() throws {
        let manager = PluginManager(appSupportDirectory: appSupportDirectory)
        var notifications = 0
        manager.objectWillChange
            .sink { _ in notifications += 1 }
            .store(in: &cancellables)

        manager.loadedPlugins = []
        XCTAssertEqual(notifications, 1)

        manager.coalescingRegistryChangeNotifications {
            manager.loadedPlugins = []
            manager.coalescingRegistryChangeNotifications {
                manager.loadedPlugins = []
            }
            XCTAssertEqual(notifications, 1, "nested batches publish only when the outermost ends")
        }
        XCTAssertEqual(notifications, 2)

        XCTAssertThrowsError(try manager.coalescingRegistryChangeNotifications {
            manager.loadedPlugins = []
            throw FakeLoadError.unknownPrincipalClass("thrown")
        })
        XCTAssertEqual(notifications, 3, "a throwing batch still publishes its changes")

        manager.coalescingRegistryChangeNotifications {}
        XCTAssertEqual(notifications, 3, "a batch without changes publishes nothing")

        manager.loadedPlugins = []
        XCTAssertEqual(notifications, 4, "publication resumes after a batch")
    }

    // MARK: - Helpers

    private static func scanIds(in manager: PluginManager) -> [String] {
        manager.loadedPlugins.map(\.id).filter { $0.hasPrefix("test.launch-scan.") }
    }

    private func makeManagerWithLaunchBundles(selectedEngine: String?) throws -> PluginManager {
        let defaults = UserDefaults.standard
        defaults.set(selectedEngine, forKey: UserDefaultsKeys.selectedEngine)
        // "Never" is the only auto-unload policy under which passive restore runs.
        defaults.set(0, forKey: UserDefaultsKeys.modelAutoUnloadSeconds)

        let classes: [String: TypeWhisperPlugin.Type] = [
            "LaunchScanAlphaEngine": LaunchScanAlphaEngine.self,
            "LaunchScanBetaEngine": LaunchScanBetaEngine.self,
            "LaunchScanUtilityPlugin": LaunchScanUtilityPlugin.self,
        ]
        let manager = PluginManager(
            appSupportDirectory: appSupportDirectory,
            runtimeLoader: PluginRuntimeLoader { _, manifest in
                guard let pluginClass = classes[manifest.principalClass] else {
                    // Keeps built-in bundles of the test host out of the scan.
                    throw FakeLoadError.unknownPrincipalClass(manifest.principalClass)
                }
                return pluginClass
            }
        )

        let bundles: [(bundle: String, id: String, principalClass: String, enabled: Bool, sdk: String?)] = [
            ("UtilityPlugin.bundle", "test.launch-scan.utility", "LaunchScanUtilityPlugin", true, PluginSDKCompatibility.currentVersion),
            ("DisabledPlugin.bundle", "test.launch-scan.disabled", "MissingPluginClass", false, PluginSDKCompatibility.currentVersion),
            ("BetaEngine.bundle", "test.launch-scan.beta", "LaunchScanBetaEngine", true, PluginSDKCompatibility.currentVersion),
            ("LegacyPlugin.bundle", "test.launch-scan.legacy", "LaunchScanAlphaEngine", true, nil),
            ("AlphaEngine.bundle", "test.launch-scan.alpha", "LaunchScanAlphaEngine", true, PluginSDKCompatibility.currentVersion),
        ]
        for entry in bundles {
            let resourcesURL = manager.pluginsDirectory
                .appendingPathComponent(entry.bundle, isDirectory: true)
                .appendingPathComponent("Contents/Resources", isDirectory: true)
            try FileManager.default.createDirectory(at: resourcesURL, withIntermediateDirectories: true)
            let manifest = PluginManifest(
                id: entry.id,
                name: entry.id,
                version: "1.0.0",
                sdkCompatibilityVersion: entry.sdk,
                principalClass: entry.principalClass
            )
            try JSONEncoder().encode(manifest).write(to: resourcesURL.appendingPathComponent("manifest.json"))
            defaults.set(entry.enabled, forKey: "plugin.\(entry.id).enabled")
        }
        return manager
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
