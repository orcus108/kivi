import XCTest
import AppKit
import SwiftData
@testable import TypeWhisper

/// Synthetic-data performance harness. Nothing here reads real History.
enum KiviBenchFixture {
    static let words = ["the", "quick", "note", "about", "meeting", "tomorrow", "project", "review", "send", "draft",
                        "update", "client", "design", "ship", "today", "later", "budget", "report", "call", "team"]
    static let apps: [(String?, String?)] = [("Slack", "com.tinyspeck.slackmacgap"), ("Mail", "com.apple.mail"),
                                             ("Notes", "com.apple.Notes"), ("Xcode", "com.apple.dt.Xcode"), (nil, nil)]

    /// `count` records spread across `days` days ending now, plus `today` records today.
    /// One in 100 contains the rare token “zephyr”; every 7th is typed rather than spoken.
    @MainActor static func makeHistory(count: Int, today: Int = 20, days: Int = 400) throws -> URL {
        let directory = try TestSupport.makeTemporaryDirectory()
        let (container, context) = try SwiftDataStoreFactory.create(for: [TranscriptionRecord.self], storeName: "history", in: directory)
        _ = container
        context.autosaveEnabled = false
        let now = Date()
        let start = Calendar.current.startOfDay(for: now)
        for index in 0..<(count + today) {
            var seed = UInt64(index &* 2_654_435_761 &+ 17)
            var text: [String] = []
            for _ in 0..<(12 + index % 30) {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                text.append(words[Int(seed >> 33) % words.count])
            }
            if index % 100 == 42 { text.insert("zephyr", at: text.count / 2) }
            let joined = text.joined(separator: " ")
            let timestamp = index >= count
                ? start.addingTimeInterval(Double(index - count + 1) * 60)
                : start.addingTimeInterval(-Double(1 + index % days) * 86_400 + Double(index % 997) * 60)
            let app = apps[index % apps.count]
            let record = TranscriptionRecord(timestamp: timestamp, rawText: joined, finalText: joined.capitalized + ".",
                                             appName: app.0, appBundleIdentifier: app.1, durationSeconds: Double(4 + index % 20),
                                             engineUsed: index % 7 == 0 ? "typed" : "parakeet")
            record.pipelineSteps = "transcription,dictionary,punctuation"
            context.insert(record)
            if index % 5_000 == 4_999 { try context.save() }
        }
        try context.save()
        return directory
    }

    /// A 256×256 green bird-like disc on a dark tile, standing in for the private logo artwork.
    static func syntheticLogo(size: Int = 256) -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: size * 4, bitsPerPixel: 32)!
        let pixels = rep.bitmapData!
        let center = Double(size) / 2
        for y in 0..<size {
            for x in 0..<size {
                let distance = ((Double(x) - center) * (Double(x) - center) + (Double(y) - center * 0.9) * (Double(y) - center * 0.9)).squareRoot()
                let inside = max(0, min(1, (center * 0.7 - distance) / 2))
                let offset = (y * size + x) * 4
                // Premultiplied RGBA: green bird over a near-black tile, transparent corners.
                let tile: Double = (x < 8 || y < 8 || x > size - 9 || y > size - 9) ? 0 : 1
                let alpha = max(tile, inside)
                let r = 0.06 * (1 - inside) + 0.35 * inside, g = 0.07 * (1 - inside) + 0.60 * inside, b = 0.06 * (1 - inside) + 0.20 * inside
                pixels[offset] = UInt8(r * alpha * 255); pixels[offset + 1] = UInt8(g * alpha * 255)
                pixels[offset + 2] = UInt8(b * alpha * 255); pixels[offset + 3] = UInt8(alpha * 255)
            }
        }
        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(rep)
        return image
    }

    /// The original per-pixel NSColor implementation, kept as the visual reference.
    static func referenceSilhouette(from logo: NSImage, size: CGSize = MenuBarLogoMarkImage.size) -> NSBitmapImageRep? {
        guard let cgImage = logo.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: cgImage.width, pixelsHigh: cgImage.height,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: cgImage.width * 4, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: pixels) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            .draw(in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        NSGraphicsContext.restoreGraphicsState()
        for y in 0..<pixels.pixelsHigh {
            for x in 0..<pixels.pixelsWide {
                guard let color = pixels.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let green = color.greenComponent - max(color.redComponent, color.blueComponent)
                let coverage = min(1, max(0, (green - 0.02) / 0.10)) * color.alphaComponent
                pixels.setColor(NSColor(deviceRed: 0, green: 0, blue: 0, alpha: coverage), atX: x, y: y)
            }
        }
        return pixels
    }

    static func alphaChannel(of image: NSImage) -> [UInt8]? {
        guard let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first else { return nil }
        return alphaChannel(of: rep)
    }

    static func alphaChannel(of rep: NSBitmapImageRep) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(rep.pixelsWide * rep.pixelsHigh)
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide { result.append(UInt8(((rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) * 255).rounded())) } }
        return result
    }
}

enum KiviBenchClock {
    /// Runs `body` `iterations` times after one warm-up; returns the median and minimum in ms.
    @MainActor static func measure(iterations: Int = 5, warmup: Bool = true, _ body: () async throws -> Void) async rethrows -> (median: Double, min: Double) {
        if warmup { try await body() }
        var samples: [Double] = []
        for _ in 0..<iterations {
            let start = ContinuousClock.now
            try await body()
            let elapsed = start.duration(to: .now)
            samples.append(Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
        }
        samples.sort()
        return (samples[samples.count / 2], samples[0])
    }
}

/// Repeatable benchmarks. Not part of the default selected suite: run with
/// `zsh app/scripts/bench.sh`, which prints one `KIVI-BENCH` line per measurement.
@MainActor final class KiviPerformanceBenchmarks: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["KIVI_BENCH_RECORDS"] == nil, "Benchmarks assert nothing. Set KIVI_BENCH_RECORDS to run them.")
    }

    private func report(_ name: String, _ value: (median: Double, min: Double), records: Int = 0) {
        print(String(format: "KIVI-BENCH %@ records=%d median_ms=%.3f min_ms=%.3f", name, records, value.median, value.min))
    }

    func testHistoryBenchmarks() async throws {
        let count = Int(ProcessInfo.processInfo.environment["KIVI_BENCH_RECORDS"] ?? "") ?? 20_000
        let directory = try KiviBenchFixture.makeHistory(count: count)
        defer { TestSupport.remove(directory) }
        let total = count + 20

        report("history.open", try await KiviBenchClock.measure(iterations: 3) { _ = HistoryService(appSupportDirectory: directory) }, records: total)
        // Cold: the one-time background index build (prewarmed when Home or Insights opens).
        report("index.coldBuild", try await KiviBenchClock.measure(iterations: 3) {
            try await HistoryService(appSupportDirectory: directory).kiviIndex.prewarm()
        }, records: total)
        let service = HistoryService(appSupportDirectory: directory)

        report("home.summary", try await KiviBenchClock.measure { _ = try await service.kiviSummary() }, records: total)
        report("insights.days", try await KiviBenchClock.measure { _ = try await service.kiviInsightDays() }, records: total)

        let store = KiviHistoryStore(service: service)
        func page(_ configure: (KiviHistoryStore) -> Void) -> HistoryQuery {
            store.search = ""; store.period = "all time"; store.kind = "all"; store.source = nil
            configure(store)
            return store.query()
        }
        let first = page { _ in }
        report("home.firstPage", await KiviBenchClock.measure { _ = await service.fetchPageInBackground(query: first, offset: 0, limit: 100) }, records: total)
        let rare = page { $0.search = "zephyr" }
        report("home.search.rare", await KiviBenchClock.measure { _ = await service.fetchPageInBackground(query: rare, offset: 0, limit: 100) }, records: total)
        let common = page { $0.search = "budget" }
        report("home.search.common", await KiviBenchClock.measure { _ = await service.fetchPageInBackground(query: common, offset: 0, limit: 100) }, records: total)
        let week = page { $0.period = "this week" }
        report("home.filter.week", await KiviBenchClock.measure { _ = await service.fetchPageInBackground(query: week, offset: 0, limit: 100) }, records: total)
        let speech = page { $0.kind = "speech" }
        report("home.filter.speech", await KiviBenchClock.measure { _ = await service.fetchPageInBackground(query: speech, offset: 0, limit: 100) }, records: total)
        let app = page { $0.source = "Slack" }
        report("home.filter.app", await KiviBenchClock.measure { _ = await service.fetchPageInBackground(query: app, offset: 0, limit: 100) }, records: total)

        report("dictation.addRecord", await KiviBenchClock.measure(iterations: 9) {
            _ = service.addRecord(rawText: "synthetic benchmark take", finalText: "Synthetic benchmark take.", appName: "Notes",
                                  appBundleIdentifier: "com.apple.Notes", durationSeconds: 3, language: "en", engineUsed: "parakeet")
        }, records: total)

        let takes = (0..<5_000).map { index in
            Take(id: UUID(), date: Date().addingTimeInterval(-Double(index) * 600), raw: "a b c", text: "A b c.", source: "Notes", isSpeech: true)
        }
        report("home.groupSections", await KiviBenchClock.measure { _ = KiviTakeSection.group(takes) }, records: takes.count)
    }

    func testLaunchPathBenchmarks() async throws {
        let logo = KiviBenchFixture.syntheticLogo()
        report("launch.menuBarSilhouette", await KiviBenchClock.measure { _ = MenuBarLogoMarkImage.silhouette(from: logo) })
        report("launch.webAuthenticator", await KiviBenchClock.measure { _ = AppleWebAuthenticationSession() })
    }

    func testDictionaryBenchmarks() async throws {
        let directory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(directory) }
        let dictionary = DictionaryService(appSupportDirectory: directory)
        for index in 0..<150 {
            dictionary.addEntry(type: .correction, original: "wrongword\(index)", replacement: "RightWord\(index)")
            dictionary.addEntry(type: .term, original: "Term\(index)Name")
        }
        let text = (0..<400).map { index in index % 37 == 0 ? "wrongword\(index % 150)" : KiviBenchFixture.words[index % KiviBenchFixture.words.count] }
            .joined(separator: " ")
        report("dictation.dictionaryReview", await KiviBenchClock.measure { _ = dictionary.reviewMatches(in: text) }, records: 300)
    }
}

/// Fast, deterministic guards for the performance architecture. Part of the default
/// selected suite (`zsh app/scripts/test.sh`).
@MainActor final class KiviPerformanceRegressionTests: XCTestCase {
    private func makeService(_ directory: URL) -> HistoryService {
        HistoryService(appSupportDirectory: directory, eventEmitter: { _ in })
    }

    private func queries(now: Date = Date()) -> [HistoryQuery] {
        var result: [HistoryQuery] = []
        for search in ["", "zephyr", "ZEPHYR", "budget", "slack", "writing pad", "Meeting Tomorrow", "nothing-matches"] {
            for app in [nil, "Slack", "writing pad", "notes"] as [String?] {
                for speech in [nil, true, false] as [Bool?] {
                    var query = HistoryQuery()
                    query.kiviSearch = true; query.searchText = search; query.kiviAppName = app; query.kiviIsSpeech = speech
                    result.append(query)
                }
            }
        }
        for days in [1, 7, 30] {
            var query = HistoryQuery()
            query.kiviSearch = true; query.searchText = "the"
            query.cutoffDate = Calendar.current.date(byAdding: .day, value: -days, to: now); query.endDate = now.addingTimeInterval(3_600)
            result.append(query)
        }
        return result
    }

    /// The index must select and order exactly what the SwiftData scan selects.
    private func assertIndexMatchesScan(_ service: HistoryService, _ label: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        for query in queries() {
            XCTAssertTrue(HistoryPostFilter.indexCanAnswer(query))
            let reference = service.allRecords(query: query).map(\.id)
            let page = await service.fetchPageInBackground(query: query, offset: 0, limit: 1_000)
            XCTAssertEqual(page?.records.map(\.id), reference, "\(label): \(query.searchText) \(query.kiviAppName ?? "-") \(String(describing: query.kiviIsSpeech))", file: file, line: line)
            XCTAssertEqual(page?.totalCount, reference.count, label, file: file, line: line)
        }
        let insights = try await service.kiviInsightDays()
        XCTAssertEqual(insights, referenceInsightDays(service.allRecords()), label, file: file, line: line)
    }

    /// The previous per-record SwiftData implementation of Insights, kept as the reference.
    private func referenceInsightDays(_ records: [TranscriptionRecord], calendar: Calendar = .current) -> [KiviInsightDay] {
        var days: [Date: KiviInsightDay] = [:]
        for record in records {
            guard record.engineUsed != "typed", record.source == .mac, record.processingState == .ready else { continue }
            let original = record.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            let tokens = (original.isEmpty ? record.finalText : original).split(whereSeparator: \.isWhitespace)
            let words = tokens.count
            guard words > 0 else { continue }
            let date = calendar.startOfDay(for: record.timestamp)
            var day = days[date] ?? KiviInsightDay(id: date)
            day.words += words; day.count += 1
            if record.durationSeconds.isFinite, record.durationSeconds > 0 {
                day.seconds += record.durationSeconds; day.timedCount += 1
                day.timedWords += words
                day.timedCharacters += tokens.joined(separator: " ").count
            }
            let key = UsageStatisticsKeys.appKey(bundleIdentifier: record.appBundleIdentifier, appName: record.appName)
            let name = record.appName?.trimmingCharacters(in: .whitespacesAndNewlines)
            var app = day.apps[key] ?? KiviInsightApp(id: key, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown app")
            app.count += 1; app.words += words; day.apps[key] = app
            days[date] = day
        }
        return days.values.sorted { $0.id < $1.id }
    }

    func testHistoryIndexMatchesSwiftDataScanThroughEveryKindOfChange() async throws {
        let directory = try KiviBenchFixture.makeHistory(count: 600, today: 15, days: 40)
        defer { TestSupport.remove(directory) }
        let service = makeService(directory)
        try await assertIndexMatchesScan(service, "initial")

        // Dictation, a typed take with the same timestamp (UUID tie-break), and a long pause.
        let now = Date()
        XCTAssertTrue(service.addRecord(timestamp: now, rawText: "zephyr spoken", finalText: "Zephyr spoken.", appName: "Slack",
                                        appBundleIdentifier: "com.tinyspeck.slackmacgap", durationSeconds: 2, language: "en", engineUsed: "parakeet"))
        XCTAssertTrue(service.addRecord(timestamp: now, rawText: "typed zephyr", finalText: "Typed zephyr.", appName: nil,
                                        appBundleIdentifier: nil, durationSeconds: 0, language: "en", engineUsed: "typed"))
        try await assertIndexMatchesScan(service, "after adds")

        let edited = try XCTUnwrap(service.allRecords(query: { var q = HistoryQuery(); q.kiviSearch = true; q.searchText = "budget"; return q }()).first)
        service.updateRecord(edited, finalText: "Rewritten with zephyr")
        try await assertIndexMatchesScan(service, "after edit")

        let trashed = try XCTUnwrap(service.recentRecords.first?.id)
        try service.moveKiviTakeToTrash(id: trashed)
        try await assertIndexMatchesScan(service, "after trash")
        try service.restoreKiviTake(id: trashed)
        try await assertIndexMatchesScan(service, "after restore")

        service.deleteRecords(Array(service.allRecords().suffix(25)))
        try await assertIndexMatchesScan(service, "after delete")

        // A second service on the same store (another context) is seen through its saves too.
        let other = makeService(directory)
        XCTAssertTrue(other.addRecord(rawText: "from another context zephyr", finalText: "From another context zephyr.", appName: "Mail",
                                      appBundleIdentifier: "com.apple.mail", durationSeconds: 3, language: "en", engineUsed: "parakeet"))
        let reopened = makeService(directory)
        try await assertIndexMatchesScan(reopened, "fresh index after other context")

        service.clearAll()
        try await assertIndexMatchesScan(service, "after clear")
        let sources = try await service.kiviSources()
        XCTAssertEqual(sources, [])
    }

    /// A dictation must patch the index, not rescan all of History.
    func testDictationPatchesIndexInsteadOfRebuilding() async throws {
        let directory = try KiviBenchFixture.makeHistory(count: 300, today: 5)
        defer { TestSupport.remove(directory) }
        let service = makeService(directory)
        try await service.kiviIndex.prewarm()
        var query = HistoryQuery(); query.kiviSearch = true; query.searchText = "fresh take"
        for index in 0..<5 {
            XCTAssertTrue(service.addRecord(rawText: "fresh take \(index)", finalText: "Fresh take \(index).", appName: "Notes",
                                            appBundleIdentifier: "com.apple.Notes", durationSeconds: 2, language: "en", engineUsed: "parakeet"))
            let page = await service.fetchPageInBackground(query: query, offset: 0, limit: 100)
            XCTAssertEqual(page?.totalCount, index + 1)
            _ = try await service.kiviInsightDays()
        }
        let stats = await service.kiviIndex.stats
        XCTAssertEqual(stats.builds, 1, "each dictation rebuilt the index")
        XCTAssertGreaterThanOrEqual(stats.patchedRecords, 5)
        XCTAssertLessThan(stats.patchedRecords, 50, "patches should touch only the saved records")
    }

    /// Home's today banner reads today's rows only, through a SQLite day range.
    func testSummaryCountsOnlyTodayAndIgnoresTrash() async throws {
        let directory = try KiviBenchFixture.makeHistory(count: 200, today: 3)
        defer { TestSupport.remove(directory) }
        let service = makeService(directory)
        let summary = try await service.kiviSummary()
        XCTAssertEqual(summary.todayCount, 3)
        let expectedWords = service.allRecords().filter { Calendar.current.isDateInToday($0.timestamp) }
            .reduce(0) { $0 + $1.finalText.split(whereSeparator: \.isWhitespace).count }
        XCTAssertEqual(summary.todayWords, expectedWords)
        try service.moveKiviTakeToTrash(id: XCTUnwrap(service.recentRecords.first?.id))
        let afterTrash = try await service.kiviSummary()
        XCTAssertEqual(afterTrash.todayCount, 2)
    }

    func testDateAndSpeechFiltersPageInSQLite() {
        var query = HistoryQuery()
        query.kiviSearch = true; query.cutoffDate = Date(); query.endDate = Date(); query.kiviIsSpeech = true
        XCTAssertFalse(query.requiresPostFiltering, "date/speech filters must not force a full-History scan")
        query.collection = .inbox
        XCTAssertTrue(query.requiresPostFiltering, "speech outside the main collection is still applied in memory")
    }

    func testMenuBarSilhouetteMatchesReferenceAndStaysFast() throws {
        let logo = KiviBenchFixture.syntheticLogo()
        let fast = KiviBenchFixture.alphaChannel(of: MenuBarLogoMarkImage.silhouette(from: logo))
        let reference = KiviBenchFixture.alphaChannel(of: try XCTUnwrap(KiviBenchFixture.referenceSilhouette(from: logo)))
        XCTAssertEqual(fast?.count, reference.count)
        let worst = zip(fast ?? [], reference).map { abs(Int($0) - Int($1)) }.max() ?? 255
        XCTAssertLessThanOrEqual(worst, 1, "silhouette alpha differs from the reference rendering")
        XCTAssertTrue(MenuBarLogoMarkImage.silhouette(from: logo).isTemplate)

        func time(_ body: () -> Void) -> Duration { let start = ContinuousClock.now; body(); return start.duration(to: .now) }
        let fastTime = (0..<3).map { _ in time { _ = MenuBarLogoMarkImage.silhouette(from: logo) } }.min()!
        let referenceTime = (0..<3).map { _ in time { _ = KiviBenchFixture.referenceSilhouette(from: logo) } }.min()!
        XCTAssertLessThan(fastTime * 4, referenceTime, "launch-path silhouette regressed toward per-pixel NSColor cost")
    }

    /// Legacy statistics are computed when a statistics view is shown, not at launch or per dictation.
    func testLegacyStatisticsComputeOnlyWhileObserved() throws {
        let directory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(directory) }
        let usage = UsageStatisticsService(appSupportDirectory: directory, calendar: .current)
        usage.recordTranscription(timestamp: Date(), wordsCount: 50, durationSeconds: 30, appBundleIdentifier: "com.example.editor",
                                  appName: "Editor", engineUsed: "parakeet", modelUsed: "parakeet-fast")
        let statistics = StatisticsViewModel(usageStatisticsService: usage)
        XCTAssertFalse(statistics.hasAnyData, "statistics were computed eagerly at init")
        statistics.invalidate()
        XCTAssertFalse(statistics.hasAnyData, "statistics were computed with no view observing them")
        statistics.beginObserving()
        XCTAssertTrue(statistics.hasAnyData)
        XCTAssertEqual(statistics.totalTranscriptions, 1)
        statistics.endObserving()
    }

    func testWebAuthenticatorDefersItsWindowUntilPresentation() {
        let before = NSApp.windows.count
        let authenticators = (0..<3).map { _ in AppleWebAuthenticationSession() }
        XCTAssertEqual(NSApp.windows.count, before, "creating the authenticator at launch must not create a window")
        withExtendedLifetime(authenticators) {}
    }

    func testProfilesViewModelScansInstalledAppsOffTheLaunchPath() async throws {
        let directory = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(directory) }
        EventBus.shared = EventBus()
        PluginManager.shared = PluginManager(appSupportDirectory: directory)
        let viewModel = ProfilesViewModel(profileService: ProfileService(appSupportDirectory: directory),
                                          historyService: makeService(directory),
                                          settingsViewModel: SettingsViewModel(modelManager: ModelManagerService()),
                                          textInsertionService: TextInsertionService())
        XCTAssertTrue(viewModel.installedApps.isEmpty, "init scanned application bundles synchronously")
        let deadline = Date().addingTimeInterval(10)
        while viewModel.installedApps.isEmpty && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(viewModel.installedApps.isEmpty, "background scan never published")
        XCTAssertEqual(viewModel.installedApps.map(\.name),
                       viewModel.installedApps.map(\.name).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
    }
}

final class KiviPracticeAndRecoveryTests: XCTestCase {
    @MainActor func testRecoveryUsesFriendlyLabelsEvenForMissingAudioAndErrors() {
        XCTAssertEqual(DictationRecoveryViewModel.recordingLabel(date: nil, number: nil), "your recording")
        XCTAssertEqual(DictationRecoveryViewModel.recordingLabel(date: nil, number: 2), "recording 2")
        let label = DictationRecoveryViewModel.recordingLabel(date: Date(), number: 3)
        XCTAssertTrue(label.hasPrefix("recording 3 · "))
        var item = DictationRecoveryViewModel.RecoveryItem(url: URL(fileURLWithPath: "/tmp/private-sample.wav"))
        XCTAssertNil(item.friendlyError)
        item.errorMessage = "Cannot read /tmp/private-sample.wav (OSStatus 1234)"
        XCTAssertFalse(item.friendlyError?.contains("wav") ?? true)
        XCTAssertFalse(item.friendlyError?.contains("1234") ?? true)
        item.errorMessage = localizedAppText("No speech recognized", de: "Keine Sprache erkannt")
        XCTAssertTrue(item.friendlyError?.contains("Listen") == true)
    }

    func testShorteningKeepsSpecificDetailsAndLeavesConciseTextAlone() {
        XCTAssertEqual(KiviPracticePreview.shorter("Basically, I finished v2 in order to share it with Priya by 5."),
                       "I finished v2 to share it with Priya by 5.")
        XCTAssertEqual(KiviPracticePreview.shorter("Meet at 4 on Friday."), "Meet at 4 on Friday.")
        XCTAssertEqual(KiviPracticePreview.shorter("I didn’t finish the report."), "I didn’t finish the report.")
    }

    @MainActor func testOnlyUnfinishedItemsAreSuggestedAndTextComesFirst() {
        var queue = KiviPendingRecovery()
        let recent = DictationRecoveryViewModel.RecoveryItem(url: URL(fileURLWithPath: "/tmp/recent-dictation-1.wav"))
        let failed = DictationRecoveryViewModel.RecoveryItem(url: URL(fileURLWithPath: "/tmp/dictation-recovery-2.wav"))
        var busy = DictationRecoveryViewModel.RecoveryItem(url: URL(fileURLWithPath: "/tmp/dictation-recovery-3.wav"))
        busy.state = .transcribing
        XCTAssertNil(KiviUnfinishedTake.first(in: queue, recordings: []))
        XCTAssertNil(KiviUnfinishedTake.first(in: queue, recordings: [recent]))
        XCTAssertNil(KiviUnfinishedTake.first(in: queue, recordings: [recent, busy]))
        let id = UUID()
        queue.add(id: id, text: "Keep this", destination: "Notes")
        XCTAssertEqual(KiviUnfinishedTake.first(in: queue, recordings: [failed]), .text(queue.items[0]))
        queue.resolve(id)
        XCTAssertNil(KiviUnfinishedTake.first(in: queue, recordings: [recent]))
        XCTAssertEqual(KiviUnfinishedTake.first(in: queue, recordings: [recent, busy, failed]), .recording(failed.id))
    }
}
