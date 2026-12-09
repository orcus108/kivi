import Foundation
import SwiftData

/// A value copy of the History columns Kivi's Home search/filters and Insights read.
///
/// Scanning History through SwiftData builds one model object per record (~25 µs each),
/// so every search keystroke and every Insights refresh used to cost a full-History scan.
/// The index is built once off the main actor and then patched from `ModelContext.didSave`
/// with only the records each save touched. It is in-memory only: nothing new is persisted.
struct KiviHistoryIndexEntry: Sendable, Equatable {
    let id: UUID
    let timestamp: Date
    let rawText: String
    let finalText: String
    let appName: String?
    let appBundleIdentifier: String?
    let engineUsed: String
    let sourceRaw: String
    let processingStateRaw: String
    let durationSeconds: Double
    /// Insights counts recognised speech before snippet expansion / rewriting when available.
    let spokenWords: Int
    let spokenCharacters: Int

    init(_ record: TranscriptionRecord) {
        id = record.id; timestamp = record.timestamp
        rawText = record.rawText; finalText = record.finalText
        appName = record.appName; appBundleIdentifier = record.appBundleIdentifier
        engineUsed = record.engineUsed; sourceRaw = record.sourceRaw
        processingStateRaw = record.processingStateRaw; durationSeconds = record.durationSeconds
        let original = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = (original.isEmpty ? finalText : original).split(whereSeparator: \.isWhitespace)
        spokenWords = tokens.count
        spokenCharacters = tokens.joined(separator: " ").count
    }

    /// History's newest-first order: timestamp descending, then the UUID's stored bytes.
    static func newestFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.timestamp != rhs.timestamp { return lhs.timestamp > rhs.timestamp }
        return withUnsafeBytes(of: lhs.id.uuid) { left in
            withUnsafeBytes(of: rhs.id.uuid) { right in memcmp(left.baseAddress!, right.baseAddress!, 16) < 0 }
        }
    }
}

/// Saves recorded synchronously by the saving thread, so a query issued after a save
/// returns always observes it, whichever thread or actor runs the query.
final class KiviHistoryChangeJournal: @unchecked Sendable {
    struct Change: Sendable {
        var upserts: [PersistentIdentifier] = []
        var deletes: [PersistentIdentifier] = []
        var reset = false
    }
    private let lock = NSLock()
    private var revision = 0
    private var changes: [(revision: Int, change: Change)] = []

    func record(_ change: Change) {
        lock.lock(); defer { lock.unlock() }
        revision += 1
        changes.append((revision, change))
        // An index that never asks again must not retain an unbounded journal.
        if changes.count > 512 { changes = [(revision, Change(reset: true))] }
    }

    var currentRevision: Int { lock.lock(); defer { lock.unlock() }; return revision }

    /// Changes after `revision`, oldest first, and the revision they bring the caller to.
    func changes(after revision: Int) -> (revision: Int, changes: [Change]) {
        lock.lock(); defer { lock.unlock() }
        // A dropped (compacted) range is reported as a reset.
        if let first = changes.first, first.revision > revision + 1, !first.change.reset {
            return (self.revision, [Change(reset: true)])
        }
        return (self.revision, changes.filter { $0.revision > revision }.map(\.change))
    }

    func discard(through revision: Int) {
        lock.lock(); defer { lock.unlock() }
        changes.removeAll { $0.revision <= revision }
    }
}

actor KiviHistoryIndex {
    struct Stats: Sendable, Equatable {
        var builds = 0
        var patchedRecords = 0
    }

    private let container: ModelContainer
    private let journal: KiviHistoryChangeJournal
    private var entries: [PersistentIdentifier: KiviHistoryIndexEntry]?
    private var sorted: [KiviHistoryIndexEntry]?
    private var appliedRevision = 0
    private(set) var stats = Stats()
    private final class ObserverToken: @unchecked Sendable {
        let value: NSObjectProtocol
        init(_ value: NSObjectProtocol) { self.value = value }
        deinit { NotificationCenter.default.removeObserver(value) }
    }
    private let observer: ObserverToken

    init(container: ModelContainer) {
        self.container = container
        let journal = KiviHistoryChangeJournal()
        self.journal = journal
        observer = ObserverToken(NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { notification in
            guard let context = notification.object as? ModelContext, context.container === container else { return }
            journal.record(Self.change(from: notification.userInfo))
        })
    }

    nonisolated static func change(from userInfo: [AnyHashable: Any]?) -> KiviHistoryChangeJournal.Change {
        func identifiers(_ key: ModelContext.NotificationKey) -> [PersistentIdentifier]? {
            guard let value = userInfo?[key.rawValue] else { return [] }
            return value as? [PersistentIdentifier]
        }
        guard userInfo?[ModelContext.NotificationKey.invalidatedAllIdentifiers.rawValue] == nil,
              let inserted = identifiers(.insertedIdentifiers), let updated = identifiers(.updatedIdentifiers),
              let deleted = identifiers(.deletedIdentifiers) else { return .init(reset: true) }
        // A save that names no records cannot be told apart from a missing payload.
        if inserted.isEmpty && updated.isEmpty && deleted.isEmpty && userInfo?.isEmpty != false { return .init(reset: true) }
        return .init(upserts: inserted + updated, deletes: deleted)
    }

    /// Builds the index now if needed, so the first search or Insights visit finds it ready.
    func prewarm() throws { _ = try current() }

    /// Active (not trashed) History, newest first, reflecting every save before the call.
    func current() throws -> [KiviHistoryIndexEntry] {
        try synchronize()
        if let sorted { return sorted }
        let value = entries!.values.sorted(by: KiviHistoryIndexEntry.newestFirst)
        sorted = value
        return value
    }

    private func synchronize() throws {
        while true {
            let pending = journal.changes(after: appliedRevision)
            if entries == nil || pending.changes.contains(where: \.reset) {
                try rebuild()
                continue
            }
            guard !pending.changes.isEmpty else { return }
            var upserts = Set<PersistentIdentifier>(), deletes = Set<PersistentIdentifier>()
            for change in pending.changes {
                for id in change.deletes { deletes.insert(id); upserts.remove(id) }
                for id in change.upserts { upserts.insert(id); deletes.remove(id) }
            }
            for id in deletes where entries!.removeValue(forKey: id) != nil { sorted = nil }
            if !upserts.isEmpty { try patch(Array(upserts)) }
            appliedRevision = pending.revision
            journal.discard(through: pending.revision)
        }
    }

    private func rebuild() throws {
        // Saves during the scan are journalled after this revision and re-applied, so the
        // scan never has to be atomic with respect to writers.
        let revision = journal.currentRevision
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<TranscriptionRecord>(predicate: #Predicate { $0.kiviDeletedAt == nil })
        descriptor.propertiesToFetch = Self.columns
        var built: [PersistentIdentifier: KiviHistoryIndexEntry] = [:]
        try context.enumerate(descriptor, batchSize: 2_000) { record in
            try Task.checkCancellation()
            built[record.persistentModelID] = KiviHistoryIndexEntry(record)
        }
        entries = built
        sorted = nil
        appliedRevision = revision
        journal.discard(through: revision)
        stats.builds += 1
    }

    private func patch(_ ids: [PersistentIdentifier]) throws {
        let context = ModelContext(container)
        var found = Set<PersistentIdentifier>()
        for chunk in stride(from: 0, to: ids.count, by: 500).map({ Array(ids[$0..<min($0 + 500, ids.count)]) }) {
            var descriptor = FetchDescriptor<TranscriptionRecord>(predicate: #Predicate { chunk.contains($0.persistentModelID) })
            descriptor.propertiesToFetch = Self.columns + [\.kiviDeletedAt]
            for record in try context.fetch(descriptor) {
                found.insert(record.persistentModelID)
                if record.kiviDeletedAt == nil { entries![record.persistentModelID] = KiviHistoryIndexEntry(record) }
                else { entries!.removeValue(forKey: record.persistentModelID) }
            }
        }
        // Saved-then-deleted within the journal window: no longer in the store.
        for id in ids where !found.contains(id) { entries!.removeValue(forKey: id) }
        sorted = nil
        stats.patchedRecords += ids.count
    }

    private static var columns: [PartialKeyPath<TranscriptionRecord>] { [
        \.id, \.timestamp, \.rawText, \.finalText, \.appName, \.appBundleIdentifier,
        \.engineUsed, \.sourceRaw, \.processingStateRaw, \.durationSeconds,
    ] }
}
